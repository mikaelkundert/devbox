#!/bin/bash
# Test password-only backup/restore behavior with local Borg/SSH fixtures.
# Usage: test/run-backup.sh [image] (default ubuntu:26.04, needs Docker).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

IMAGE="${1:-ubuntu:26.04}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "== devbox backup authentication test: ${IMAGE} ($(uname -m) host)"
docker run --rm -i -v "${ROOT}:/src:ro" "$IMAGE" bash -s <<'EOF'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -y >/dev/null
apt-get install -y --no-install-recommends util-linux openssh-client >/dev/null
cp -r /src /work
useradd -m -U -s /bin/bash developer

TEST_ROOT=/home/developer/backup-test
MOCK_BIN=/home/developer/test-bin
mkdir -p "$TEST_ROOT" "$MOCK_BIN"

cat > "$MOCK_BIN/borg" <<'MOCK'
#!/bin/bash
set -euo pipefail
: "${TEST_STATE:?}"
printf '%s\n' "$*" >> "$TEST_STATE/borg-args"
{
  printf 'BORG_RSH=%s\n' "${BORG_RSH-}"
  printf 'BORG_PASSPHRASE=%s\n' "${BORG_PASSPHRASE-}"
  printf 'BORG_NEW_PASSPHRASE=%s\n' "${BORG_NEW_PASSPHRASE-}"
  printf 'BORG_PASSCOMMAND=%s\n' "${BORG_PASSCOMMAND-}"
  printf 'BORG_PASSPHRASE_FD=%s\n' "${BORG_PASSPHRASE_FD-}"
  printf 'SSHPASS=%s\n' "${SSHPASS-}"
  printf 'SSH_ASKPASS=%s\n' "${SSH_ASKPASS-}"
  printf 'SSH_ASKPASS_REQUIRE=%s\n' "${SSH_ASKPASS_REQUIRE-}"
} > "$TEST_STATE/borg-env"
case "${1:-}" in
  info)
    if [ -e "$TEST_STATE/borg_info_missing" ]; then
      printf 'Repository does not exist\n' >&2
      exit 1
    fi
    printf 'mock repository\n'
    ;;
  list)
    cat "$TEST_STATE/archive_name"
    if [ -e "$TEST_STATE/borg_list_fail" ]; then
      printf 'partial list failure\n' >&2
      exit 1
    fi
    ;;
  init) cp "$TEST_STATE/borg-env" "$TEST_STATE/borg-init-env" ;;
  create|prune|extract) : ;;
  *) printf 'unexpected borg command: %s\n' "${1:-}" >&2; exit 98 ;;
esac
MOCK

cat > "$MOCK_BIN/sshpass" <<'MOCK'
#!/bin/bash
set -euo pipefail
: "${TEST_STATE:?}"
printf '%s\n' "$*" >> "$TEST_STATE/sshpass-args"
printf '%s\n' "${SSHPASS-}" > "$TEST_STATE/sshpass-secret"
{
  printf 'SSHPASS=%s\n' "${SSHPASS-}"
  printf 'BORG_PASSPHRASE=%s\n' "${BORG_PASSPHRASE-}"
  printf 'SSH_ASKPASS=%s\n' "${SSH_ASKPASS-}"
  printf 'SSH_ASKPASS_REQUIRE=%s\n' "${SSH_ASKPASS_REQUIRE-}"
} > "$TEST_STATE/sshpass-env"
[ "${1:-}" != '-e' ] || shift
exec "$@"
MOCK

cat > "$MOCK_BIN/ssh" <<'MOCK'
#!/bin/bash
set -euo pipefail
: "${TEST_STATE:?}"
printf '%s\n' "$*" >> "$TEST_STATE/ssh-args"
port=23
khfile=''
probing=0
target=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    -i|install-ssh-key)
      printf 'forbidden SSH argument: %s\n' "$1" >&2
      exit 97
      ;;
    -p)
      port="${2-23}"
      shift 2
      ;;
    -o)
      case "${2-}" in
        UserKnownHostsFile=*) khfile="${2#UserKnownHostsFile=}" ;;
        StrictHostKeyChecking=accept-new) probing=1 ;;
      esac
      shift 2
      ;;
    -F)
      shift 2
      ;;
    -*)
      shift
      ;;
    *)
      if [ -z "$target" ]; then target="$1"; fi
      shift
      ;;
  esac
done
if [ "$probing" -eq 1 ] && [ -n "$khfile" ]; then
  # Host-key probe: record the fixture key, then fail where the real probe
  # fails too — the auth phase, with no usable method. An unreachable
  # endpoint records nothing, which is what the wizard's retries and its
  # distinct failure hints key off.
  if [ -e "$TEST_STATE/ssh_probe_refused" ] \
     || { [ -e "$TEST_STATE/ssh_probe_flaky" ] && [ ! -e "$TEST_STATE/ssh_probe_flaky_done" ]; }; then
    touch "$TEST_STATE/ssh_probe_flaky_done"
    printf 'ssh: connect to host %s port %s: Network is unreachable\n' "${target#*@}" "$port" >&2
    exit 255
  fi
  printf '[%s]:%s ssh-ed25519 AAAAFIXTURE\n' "${target#*@}" "$port" > "$khfile"
  printf '%s: Permission denied (publickey,password).\n' "$target" >&2
  exit 255
fi
printf 'borg 1.4 mock\n'
MOCK

# ssh-keyscan must never be invoked by these tools — this is the exact blind
# spot that hid the openssh-client 10.2p1 terminal bug: openssh-client 10.2p1
# (Ubuntu 26.04) dies silently or discards its own output whenever stdin is a
# terminal, which is why the tools fetch the host key with a no-auth ssh
# probe instead. Keep a tripwire, not a functioning mock.
cat > "$MOCK_BIN/ssh-keyscan" <<'MOCK'
#!/bin/bash
set -euo pipefail
: "${TEST_STATE:?}"
touch "$TEST_STATE/forbidden-keyscan"
printf 'ssh-keyscan must not be used by the devbox backup tools\n' >&2
exit 99
MOCK

cat > "$MOCK_BIN/ssh-keygen" <<'MOCK'
#!/bin/bash
set -euo pipefail
: "${TEST_STATE:?}"
printf '%s\n' "$*" >> "$TEST_STATE/keygen-args"
for arg in "$@"; do
  if [ "$arg" = '-q' ]; then
    echo 'forbidden client key generation' >&2
    exit 97
  fi
done
[ "${1:-}" = '-lf' ] || exit 98
# The ssh_keygen_hetzner trigger reports the real ED25519 value from
# Hetzner's docs page — the same literal the tools embed as
# HETZNER_ED25519_SHA256. Keep the two in sync, or the auto-pinning
# wizard cases below cannot hit their code path.
if [ -e "$TEST_STATE/ssh_keygen_hetzner" ]; then
  printf '256 SHA256:XqONwb1S0zuj5A1CDxpOSuD2hnAArV1A3wKY7Z3sdgM ssh-host-key (ED25519)\n'
else
  printf '256 SHA256:fixture-host mock (ED25519)\n'
fi
MOCK

cat > "$MOCK_BIN/ssh-copy-id" <<'MOCK'
#!/bin/bash
: "${TEST_STATE:?}"
touch "$TEST_STATE/forbidden-copy-id"
exit 97
MOCK

cat > "$MOCK_BIN/npm" <<'MOCK'
#!/bin/bash
set -euo pipefail
: "${TEST_STATE:?}"
printf 'SSHPASS=%s BORG_PASSPHRASE=%s\n' "${SSHPASS-}" "${BORG_PASSPHRASE-}" > "$TEST_STATE/npm-env"
printf 'RUNTIME_BOX_PASSWORD=%s RUNTIME_BORG_PASSPHRASE=%s RUNTIME_BORG_RSH=%s\n' "${RUNTIME_BOX_PASSWORD-}" "${RUNTIME_BORG_PASSPHRASE-}" "${RUNTIME_BORG_RSH-}" >> "$TEST_STATE/npm-env"
printf '[]\n'
MOCK

cat > "$MOCK_BIN/cargo" <<'MOCK'
#!/bin/bash
set -euo pipefail
: "${TEST_STATE:?}"
printf 'SSHPASS=%s BORG_PASSPHRASE=%s\n' "${SSHPASS-}" "${BORG_PASSPHRASE-}" > "$TEST_STATE/cargo-env"
printf 'RUNTIME_BOX_PASSWORD=%s RUNTIME_BORG_PASSPHRASE=%s RUNTIME_BORG_RSH=%s\n' "${RUNTIME_BOX_PASSWORD-}" "${RUNTIME_BORG_PASSPHRASE-}" "${RUNTIME_BORG_RSH-}" >> "$TEST_STATE/cargo-env"
MOCK

chmod 0755 "$MOCK_BIN"/*
chown -R developer:developer /home/developer

new_case() {
  local name="$1" archive="$2"
  CASE_HOME="$TEST_ROOT/$name"
  CASE_STATE="$TEST_ROOT/$name-state"
  rm -rf "$CASE_HOME" "$CASE_STATE"
  mkdir -p "$CASE_HOME/.config/devbox-backup" "$CASE_STATE"
  printf '%s\n' "$archive" > "$CASE_STATE/archive_name"
  chown -R developer:developer "$CASE_HOME" "$CASE_STATE"
}

write_legacy_config() {
  local home="$1" profile="$2" comment="$3"
  local dir="$home/.config/devbox-backup"
  cat > "$dir/config" <<CONFIG
DEVBOX_BACKUP_HOST=u123456.your-storagebox.de
DEVBOX_BACKUP_USER=u123456
DEVBOX_BACKUP_PORT=23
DEVBOX_BACKUP_REPO_DIR=devbox
DEVBOX_BACKUP_PROFILE=$profile
DEVBOX_BACKUP_REPOSITORY=ssh://u123456@u123456.your-storagebox.de:23/./devbox/$profile
DEVBOX_BACKUP_REMOTE_PATH=borg-1.4
DEVBOX_BACKUP_AUTH='key'
DEVBOX_BACKUP_KEY=$dir/id_ed25519
DEVBOX_BACKUP_PASSWORD='old-box-password'
BORG_RSH='ssh -i $dir/id_ed25519 -o BatchMode=yes'
BORG_PASSPHRASE='old-borg-passphrase'
SECRETS_READY=1
CONFIG
  printf 'fixture private key\n' > "$dir/id_ed25519"
  printf 'ssh-ed25519 AAAAFIXTURE %s\n' "$comment" > "$dir/id_ed25519.pub"
  printf '[u123456.your-storagebox.de]:23 ssh-ed25519 AAAAFIXTURE\n' > "$dir/known_hosts"
  printf 'old-box-password\n' > "$dir/config.abc123"
  printf 'old-borg-passphrase\n' > "$dir/hostkey-scan.abc123"
  printf 'stale pin\n' > "$dir/known_hosts.abc123"
  chmod 700 "$dir"
  chmod 600 "$dir/config" "$dir/id_ed25519" "$dir/id_ed25519.pub" "$dir/known_hosts" \
    "$dir/config.abc123" "$dir/hostkey-scan.abc123" "$dir/known_hosts.abc123"
  chown -R developer:developer "$home"
}

run_interactive() {
  local home="$1" state="$2" input="$3" log="$4" command="$5"
  local qhome qstate qpath
  mkdir -p "$state"
  chown -R developer:developer "$home" "$state"
  printf -v qhome '%q' "$home"
  printf -v qstate '%q' "$state"
  printf -v qpath '%q' "$MOCK_BIN:/usr/bin:/bin"
  printf '%s' "$input" | script -q -e -E never -c \
    "stty -echo; runuser -u developer -- env HOME=$qhome PATH=$qpath TEST_STATE=$qstate SSHPASS=environment-box BORG_PASSPHRASE=environment-borg DEVBOX_BACKUP_PASSWORD=environment-devbox BORG_NEW_PASSPHRASE=environment-new BORG_PASSCOMMAND=environment-command BORG_PASSPHRASE_FD=9 SSH_ASKPASS=/bin/false SSH_ASKPASS_REQUIRE=force RUNTIME_BOX_PASSWORD=environment-runtime-box RUNTIME_BORG_PASSPHRASE=environment-runtime-borg RUNTIME_BORG_RSH=environment-runtime-rsh $command" \
    /dev/null > "$log" 2>&1
}

run_noninteractive() {
  local home="$1" state="$2" log="$3" command="$4"
  mkdir -p "$state"
  chown -R developer:developer "$home" "$state"
  if runuser -u developer -- env \
       HOME="$home" PATH="$MOCK_BIN:/usr/bin:/bin" TEST_STATE="$state" \
       SSHPASS=environment-box BORG_PASSPHRASE=environment-borg \
       DEVBOX_BACKUP_PASSWORD=environment-devbox \
       BORG_NEW_PASSPHRASE=environment-new BORG_PASSCOMMAND=environment-command \
       BORG_PASSPHRASE_FD=9 SSH_ASKPASS=/bin/false SSH_ASKPASS_REQUIRE=force \
       RUNTIME_BOX_PASSWORD=environment-runtime-box \
       RUNTIME_BORG_PASSPHRASE=environment-runtime-borg \
       RUNTIME_BORG_RSH=environment-runtime-rsh \
       bash -c "$command" </dev/null > "$log" 2>&1; then
    echo "FAIL: non-interactive command unexpectedly succeeded: $command" >&2
    exit 1
  fi
}

clear_mock_logs() {
  rm -f "$CASE_STATE"/borg-args "$CASE_STATE"/borg-env \
    "$CASE_STATE"/ssh-args "$CASE_STATE"/sshpass-args \
    "$CASE_STATE"/sshpass-secret "$CASE_STATE"/sshpass-env "$CASE_STATE"/keygen-args \
    "$CASE_STATE"/forbidden-copy-id "$CASE_STATE"/npm-env "$CASE_STATE"/cargo-env \
    "$CASE_STATE"/borg-init-env "$CASE_STATE"/forbidden-keyscan \
    "$CASE_STATE"/ssh_probe_flaky_done
}

assert_sanitized_config() {
  local home="$1" cfg="$1/.config/devbox-backup/config"
  grep -q '^DEVBOX_BACKUP_HOST=' "$cfg"
  grep -q '^DEVBOX_BACKUP_REPOSITORY=' "$cfg"
  if grep -Eq '^(DEVBOX_BACKUP_AUTH|DEVBOX_BACKUP_KEY|DEVBOX_BACKUP_PASSWORD|BORG_RSH|BORG_PASSPHRASE|SECRETS_READY)=' "$cfg"; then
    echo "FAIL: legacy authentication field survived in $cfg" >&2
    exit 1
  fi
  if grep -Eq 'old-box-password|old-borg-passphrase|new-box-password|new-borg-passphrase|wizard-box|wizard-borg|restore-box|restore-borg|second-box|second-borg|third-box|third-borg|environment-box|environment-borg' "$cfg"; then
    echo "FAIL: a plaintext secret survived in $cfg" >&2
    exit 1
  fi
  [ "$(stat -c '%a' "$cfg")" = 600 ]
}

assert_runtime_secrets() {
  local state="$1" boxpass="$2" borgpass="$3"
  grep -Fxq "SSHPASS=$boxpass" "$state/borg-env"
  grep -Fxq "BORG_PASSPHRASE=$borgpass" "$state/borg-env"
  grep -Fxq 'BORG_NEW_PASSPHRASE=' "$state/borg-env"
  grep -Fxq 'BORG_PASSCOMMAND=' "$state/borg-env"
  grep -Fxq 'BORG_PASSPHRASE_FD=' "$state/borg-env"
  grep -Fxq 'SSH_ASKPASS=' "$state/borg-env"
  grep -Fxq 'SSH_ASKPASS_REQUIRE=never' "$state/borg-env"
  if grep -Eq 'old-box-password|old-borg-passphrase|environment-box|environment-borg|environment-devbox|environment-new|environment-command' "$state/borg-env"; then
    echo 'FAIL: legacy or inherited credentials reached borg' >&2
    exit 1
  fi
}

assert_password_only_rsh() {
  local state="$1" rsh
  rsh="$(sed -n 's/^BORG_RSH=//p' "$state/borg-env")"
  for required in \
    'sshpass -e ssh' '-F /dev/null' 'BatchMode=no' 'PubkeyAuthentication=no' \
    'PasswordAuthentication=yes' 'KbdInteractiveAuthentication=no' \
    'PreferredAuthentications=password' 'NumberOfPasswordPrompts=1' \
    'IdentityAgent=none' 'StrictHostKeyChecking=yes'; do
    grep -Fq -- "$required" <<< "$rsh" || {
      echo "FAIL: BORG_RSH lacks $required: $rsh" >&2
      exit 1
    }
  done
  if grep -Eq '(^| )-i( |$)|BatchMode=yes|DEVBOX_BACKUP_KEY' <<< "$rsh"; then
    echo "FAIL: key-based SSH option survived in BORG_RSH: $rsh" >&2
    exit 1
  fi
}

assert_no_secret_output() {
  local log="$1"
  shift
  local secret
  for secret in "$@"; do
    if grep -Fq "$secret" "$log"; then
      echo "FAIL: secret appeared in terminal output: $log" >&2
      exit 1
    fi
  done
}

assert_legacy_temp_files_removed() {
  local home="$1" file
  for file in config.abc123 hostkey-scan.abc123 known_hosts.abc123; do
    [ ! -e "$home/.config/devbox-backup/$file" ]
  done
}

assert_no_key_bootstrap() {
  local state="$1" home="$2"
  [ ! -e "$home/.config/devbox-backup/id_ed25519" ]
  [ ! -e "$home/.config/devbox-backup/id_ed25519.pub" ]
  [ ! -e "$state/forbidden-copy-id" ]
  if [ -f "$state/ssh-args" ] && grep -Fq 'install-ssh-key' "$state/ssh-args"; then
    echo 'FAIL: wizard attempted to install an SSH key' >&2
    exit 1
  fi
  if [ -f "$state/keygen-args" ] && grep -Eq '(^| )-q( |$)' "$state/keygen-args"; then
    echo 'FAIL: wizard generated a client key' >&2
    exit 1
  fi
}

# The wizard must pin exactly the fixture host key, in the [host]:port
# known_hosts format the password connections verify against.
assert_host_key_pin() {
  local pin="$1/.config/devbox-backup/known_hosts"
  grep -Fxq '[u123456.your-storagebox.de]:23 ssh-ed25519 AAAAFIXTURE' "$pin" || {
    echo "FAIL: host key pin missing or wrong in $pin" >&2
    exit 1
  }
}

assert_no_forbidden_keyscan() {
  if [ -e "$1/forbidden-keyscan" ]; then
    echo 'FAIL: the tools invoked ssh-keyscan (tripwire fired)' >&2
    exit 1
  fi
}

# The host-key probe must offer no authentication method at all and carry no
# secret on any ssh command line.
assert_probe_options() {
  local state="$1"
  grep -q 'BatchMode=yes' "$state/ssh-args"
  grep -q 'PasswordAuthentication=no' "$state/ssh-args"
  grep -q 'PubkeyAuthentication=no' "$state/ssh-args"
  grep -q 'KbdInteractiveAuthentication=no' "$state/ssh-args"
  grep -q 'HostKeyAlgorithms=ssh-ed25519' "$state/ssh-args"
  grep -q 'StrictHostKeyChecking=accept-new' "$state/ssh-args"
  if grep -Fq 'wizard-box' "$state/ssh-args"; then
    echo 'FAIL: a storage-box password reached an ssh command line' >&2
    exit 1
  fi
}

# Fresh backup wizard: verify host key, prompt twice, confirm a new repository
# passphrase, and back up without generating/installing a client key or saving
# either secret. An orphaned recognized key is cleaned before the first run.
new_case fresh-backup 'newbox-20260101T000000Z'
printf 'orphan private key\n' > "$CASE_HOME/.config/devbox-backup/id_ed25519"
printf 'ssh-ed25519 AAAAFIXTURE devbox-backup-orphan\n' > "$CASE_HOME/.config/devbox-backup/id_ed25519.pub"
touch "$CASE_STATE/borg_info_missing"
chown -R developer:developer "$CASE_HOME" "$CASE_STATE"
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\nSHA256:fixture-host\nnewbox\nwizard-box\nwizard-borg\ny\nwizard-borg\n' \
  "$TEST_ROOT/fresh-backup.log" 'bash /work/bin/devbox-backup'
assert_sanitized_config "$CASE_HOME"
assert_runtime_secrets "$CASE_STATE" wizard-box wizard-borg
assert_password_only_rsh "$CASE_STATE"
grep -Fxq 'BORG_NEW_PASSPHRASE=' "$CASE_STATE/borg-init-env"
grep -Fxq 'BORG_PASSCOMMAND=' "$CASE_STATE/borg-init-env"
grep -Fxq 'BORG_PASSPHRASE=wizard-borg' "$CASE_STATE/borg-init-env"
grep -Fxq 'SSHPASS= BORG_PASSPHRASE=' "$CASE_STATE/npm-env"
grep -Fxq 'SSHPASS= BORG_PASSPHRASE=' "$CASE_STATE/cargo-env"
grep -Fxq 'RUNTIME_BOX_PASSWORD= RUNTIME_BORG_PASSPHRASE= RUNTIME_BORG_RSH=' "$CASE_STATE/npm-env"
grep -Fxq 'RUNTIME_BOX_PASSWORD= RUNTIME_BORG_PASSPHRASE= RUNTIME_BORG_RSH=' "$CASE_STATE/cargo-env"
if grep -Eq 'environment-runtime|wizard-box|wizard-borg' "$CASE_STATE/npm-env" "$CASE_STATE/cargo-env"; then
  echo 'FAIL: runtime secrets leaked to an unrelated child' >&2
  exit 1
fi
grep -Fxq 'SSHPASS=wizard-box' "$CASE_STATE/sshpass-env"
grep -Fxq 'BORG_PASSPHRASE=' "$CASE_STATE/sshpass-env"
grep -Fxq 'SSH_ASKPASS=' "$CASE_STATE/sshpass-env"
grep -Fxq 'SSH_ASKPASS_REQUIRE=never' "$CASE_STATE/sshpass-env"
grep -Fq 'confirm borg repository passphrase' "$TEST_ROOT/fresh-backup.log"
assert_no_key_bootstrap "$CASE_STATE" "$CASE_HOME"
assert_host_key_pin "$CASE_HOME"
assert_no_forbidden_keyscan "$CASE_STATE"
assert_probe_options "$CASE_STATE"
assert_no_secret_output "$TEST_ROOT/fresh-backup.log" wizard-box wizard-borg
echo '== PASS: fresh backup wizard is password-only and stores no secrets =='

# SDK payloads are reproducible through devbox-setup-sfdk. They must be excluded
# even when an existing box has replaced the default excludes file with its own.
new_case sdk-excludes 'newbox-20260101T000000Z'
cp "$TEST_ROOT/fresh-backup/.config/devbox-backup/config" \
  "$CASE_HOME/.config/devbox-backup/config"
cp "$TEST_ROOT/fresh-backup/.config/devbox-backup/known_hosts" \
  "$CASE_HOME/.config/devbox-backup/known_hosts"
printf '# customized excludes: no SDK patterns here\n' > "$CASE_HOME/.config/devbox-backup/excludes"
grep -Fxq './SailfishOS' "$TEST_ROOT/fresh-backup/.config/devbox-backup/excludes"
grep -Fxq './.config/SailfishSDK' "$TEST_ROOT/fresh-backup/.config/devbox-backup/excludes"
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'sdk-box\nsdk-borg\n' \
  "$TEST_ROOT/sdk-excludes.log" 'bash /work/bin/devbox-backup'
for pattern in 'sh:SailfishOS' 'sh:.config/SailfishSDK'; do
  grep -Fq "$pattern" "$CASE_STATE/borg-args"
done
if grep -Fq 'Sailfish' "$CASE_HOME/.config/devbox-backup/excludes"; then
  echo 'FAIL: SDK exclusion test did not use a customized excludes file' >&2
  exit 1
fi
assert_no_secret_output "$TEST_ROOT/sdk-excludes.log" sdk-box sdk-borg
echo '== PASS: SDK payloads are excluded with customized backup excludes =='

# Fresh restore wizard: attach-only setup followed by extraction must use the
# same password-only path and unconditionally exclude local auth material.
new_case fresh-restore 'newbox-20260101T000000Z'
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\nSHA256:fixture-host\nnewbox\nwizard-box\nwizard-borg\n' \
  "$TEST_ROOT/fresh-restore.log" \
  "bash /work/bin/devbox-restore --archive newbox-20260101T000000Z --dest $CASE_HOME/out --yes"
assert_sanitized_config "$CASE_HOME"
assert_runtime_secrets "$CASE_STATE" wizard-box wizard-borg
assert_password_only_rsh "$CASE_STATE"
assert_no_key_bootstrap "$CASE_STATE" "$CASE_HOME"
assert_host_key_pin "$CASE_HOME"
assert_no_forbidden_keyscan "$CASE_STATE"
assert_probe_options "$CASE_STATE"
for pattern in \
  'sh:SailfishOS' \
  'sh:.config/SailfishSDK' \
  'sh:.local/bin/sfdk' \
  'sh:.config/devbox-backup/config' \
  'sh:.config/devbox-backup/config.*' \
  'sh:.config/devbox-backup/status' \
  'sh:.config/devbox-backup/status.*' \
  'sh:.config/devbox-backup/known_hosts' \
  'sh:.config/devbox-backup/known_hosts.*' \
  'sh:.config/devbox-backup/hostkey-scan.*' \
  'sh:.config/devbox-backup/id_ed25519*'; do
  grep -Fq "$pattern" "$CASE_STATE/borg-args"
done
assert_no_secret_output "$TEST_ROOT/fresh-restore.log" wizard-box wizard-borg
echo '== PASS: fresh restore wizard is password-only and excludes auth material =='

# First-run dry-run may create local setup state, but must not create the
# destination or claim that no files were written at all.
new_case fresh-restore-dry-run 'newbox-20260101T000000Z'
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\nSHA256:fixture-host\nnewbox\nwizard-box\nwizard-borg\n' \
  "$TEST_ROOT/fresh-restore-dry-run.log" \
  "bash /work/bin/devbox-restore --dry-run --archive newbox-20260101T000000Z --dest $CASE_HOME/out --yes"
assert_sanitized_config "$CASE_HOME"
assert_runtime_secrets "$CASE_STATE" wizard-box wizard-borg
assert_host_key_pin "$CASE_HOME"
assert_no_forbidden_keyscan "$CASE_STATE"
[ ! -e "$CASE_HOME/out" ]
grep -Eq '^extract .*--dry-run' "$CASE_STATE/borg-args"
grep -Fq 'dry run complete — no archive files were extracted' "$TEST_ROOT/fresh-restore-dry-run.log"
if grep -Fq 'nothing was written' "$TEST_ROOT/fresh-restore-dry-run.log"; then
  echo 'FAIL: dry-run output falsely claims no writes' >&2
  exit 1
fi
assert_no_secret_output "$TEST_ROOT/fresh-restore-dry-run.log" wizard-box wizard-borg
echo '== PASS: first-run dry-run reports extraction accurately =='

# A transient first contact (fresh-box network blips) must not kill the
# wizard: the host-key probe retries and completes on the second attempt.
new_case hostkey-probe-transient 'newbox-20260101T000000Z'
touch "$CASE_STATE/ssh_probe_flaky"
chown developer:developer "$CASE_STATE/ssh_probe_flaky"
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\nSHA256:fixture-host\nnewbox\nwizard-box\nwizard-borg\n' \
  "$TEST_ROOT/hostkey-probe-transient.log" \
  "bash /work/bin/devbox-restore --archive newbox-20260101T000000Z --dest $CASE_HOME/out --yes"
assert_sanitized_config "$CASE_HOME"
assert_runtime_secrets "$CASE_STATE" wizard-box wizard-borg
assert_host_key_pin "$CASE_HOME"
assert_no_forbidden_keyscan "$CASE_STATE"
assert_probe_options "$CASE_STATE"
grep -Fq 'host key probe failed (attempt 1/3), retrying' "$TEST_ROOT/hostkey-probe-transient.log"
grep -Fq 'Network is unreachable' "$TEST_ROOT/hostkey-probe-transient.log"
assert_no_secret_output "$TEST_ROOT/hostkey-probe-transient.log" wizard-box wizard-borg
echo '== PASS: host-key probe retries absorb a transient first contact =='

# An unreachable Storage Box kills the wizard before any secret is asked,
# with the raw ssh error and the Hetzner 'SSH support' hint.
new_case hostkey-probe-refused 'newbox-20260101T000000Z'
touch "$CASE_STATE/ssh_probe_refused"
chown developer:developer "$CASE_STATE/ssh_probe_refused"
if run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\n' \
  "$TEST_ROOT/hostkey-probe-refused.log" \
  "bash /work/bin/devbox-restore --archive newbox-20260101T000000Z --dest $CASE_HOME/out --yes"; then
  echo 'FAIL: the wizard completed against an unreachable Storage Box' >&2
  exit 1
fi
grep -Fq 'Network is unreachable' "$TEST_ROOT/hostkey-probe-refused.log"
grep -Fq "enable 'SSH support'" "$TEST_ROOT/hostkey-probe-refused.log"
grep -Fq 'could not reach u123456.your-storagebox.de:23' "$TEST_ROOT/hostkey-probe-refused.log"
[ ! -e "$CASE_HOME/.config/devbox-backup/known_hosts" ]
[ ! -e "$CASE_STATE/borg-args" ]
[ ! -e "$CASE_STATE/sshpass-args" ]
if grep -Fq 'Storage Box password' "$TEST_ROOT/hostkey-probe-refused.log"; then
  echo 'FAIL: a password prompt appeared before the host key was pinned' >&2
  exit 1
fi
echo '== PASS: unreachable Storage Box fails before any secret is prompted =='

# When the probe reports the ED25519 key Hetzner publishes — the copy
# embedded in the tools, which reaches the box via the verified repo
# rather than the connection — the restore wizard pins it with no typed
# question. The prompt itself, the link, and the word of the wizard must
# not be part of that decision.
new_case hostkey-published-restore 'newbox-20260101T000000Z'
touch "$CASE_STATE/ssh_keygen_hetzner"
chown developer:developer "$CASE_STATE/ssh_keygen_hetzner"
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\nnewbox\nwizard-box\nwizard-borg\n' \
  "$TEST_ROOT/hostkey-published-restore.log" \
  "bash /work/bin/devbox-restore --archive newbox-20260101T000000Z --dest $CASE_HOME/out --yes"
assert_host_key_pin "$CASE_HOME"
assert_probe_options "$CASE_STATE"
grep -Fq 'matches the fingerprint published by Hetzner' "$TEST_ROOT/hostkey-published-restore.log"
grep -Fq 'https://docs.hetzner.com/storage/storage-box/general/#ssh-host-keys' "$TEST_ROOT/hostkey-published-restore.log"
if grep -Fq 'Verified ED25519 SHA256 fingerprint' "$TEST_ROOT/hostkey-published-restore.log"; then
  echo 'FAIL: the published fingerprint still required typed confirmation' >&2
  exit 1
fi
assert_no_secret_output "$TEST_ROOT/hostkey-published-restore.log" wizard-box wizard-borg
echo '== PASS: restore pins the published host key without typed confirmation =='

# Same auto-pinning path through the backup wizard.
new_case hostkey-published-backup 'newbox-20260101T000000Z'
touch "$CASE_STATE/ssh_keygen_hetzner"
chown developer:developer "$CASE_STATE/ssh_keygen_hetzner"
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\nnewbox\nwizard-box\nwizard-borg\n' \
  "$TEST_ROOT/hostkey-published-backup.log" 'bash /work/bin/devbox-backup'
assert_host_key_pin "$CASE_HOME"
assert_probe_options "$CASE_STATE"
grep -Fq 'matches the fingerprint published by Hetzner' "$TEST_ROOT/hostkey-published-backup.log"
if grep -Fq 'Verified ED25519 SHA256 fingerprint' "$TEST_ROOT/hostkey-published-backup.log"; then
  echo 'FAIL: the published fingerprint still required typed confirmation' >&2
  exit 1
fi
assert_no_secret_output "$TEST_ROOT/hostkey-published-backup.log" wizard-box wizard-borg
echo '== PASS: backup pins the published host key without typed confirmation =='

# A probed fingerprint that is not the published one — here the fixture's
# key — is pinned only through the typed fallback. A whole copied page
# line ('SHA256:… (ED25519)') must count, because that is what the page
# shows, and the fallback output must carry the link and the embedded list.
new_case hostkey-labeled-entry 'newbox-20260101T000000Z'
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'u123456\n\n\nSHA256:fixture-host (ED25519)\nnewbox\nwizard-box\nwizard-borg\n' \
  "$TEST_ROOT/hostkey-labeled-entry.log" \
  "bash /work/bin/devbox-restore --archive newbox-20260101T000000Z --dest $CASE_HOME/out --yes"
assert_host_key_pin "$CASE_HOME"
grep -Fq 'Do not trust a fingerprint obtained only from this connection' "$TEST_ROOT/hostkey-labeled-entry.log"
grep -Fq 'https://docs.hetzner.com/storage/storage-box/general/#ssh-host-keys' "$TEST_ROOT/hostkey-labeled-entry.log"
grep -Fq 'SHA256:XqONwb1S0zuj5A1CDxpOSuD2hnAArV1A3wKY7Z3sdgM (ED25519)' "$TEST_ROOT/hostkey-labeled-entry.log"
assert_no_secret_output "$TEST_ROOT/hostkey-labeled-entry.log" wizard-box wizard-borg
echo '== PASS: typed fallback accepts a whole copied fingerprint line =='

# Legacy key config is migrated before Borg runs. The config itself tries to
# suppress prompts with SECRETS_READY=1; that must not work.
new_case legacy-backup 'oldbox-20260101T000000Z'
write_legacy_config "$CASE_HOME" oldbox devbox-backup-oldbox
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'new-box-password\nnew-borg-passphrase\n' \
  "$TEST_ROOT/legacy-backup.log" 'bash /work/bin/devbox-backup list'
assert_sanitized_config "$CASE_HOME"
assert_runtime_secrets "$CASE_STATE" new-box-password new-borg-passphrase
assert_password_only_rsh "$CASE_STATE"
[ ! -e "$CASE_HOME/.config/devbox-backup/id_ed25519" ]
[ ! -e "$CASE_HOME/.config/devbox-backup/id_ed25519.pub" ]
grep -Fq 'local deletion does NOT revoke' "$TEST_ROOT/legacy-backup.log"
assert_legacy_temp_files_removed "$CASE_HOME"
assert_no_secret_output "$TEST_ROOT/legacy-backup.log" new-box-password new-borg-passphrase
echo '== PASS: legacy backup config and recognized key pair are migrated =='

# A second invocation must prompt again with different answers and must not
# rewrite the already-sanitized config.
config_sum="$(sha256sum "$CASE_HOME/.config/devbox-backup/config")"
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'second-box\nsecond-borg\n' \
  "$TEST_ROOT/legacy-backup-second.log" 'bash /work/bin/devbox-backup list'
assert_runtime_secrets "$CASE_STATE" second-box second-borg
[ "$config_sum" = "$(sha256sum "$CASE_HOME/.config/devbox-backup/config")" ]
assert_no_secret_output "$TEST_ROOT/legacy-backup-second.log" second-box second-borg
echo '== PASS: every invocation prompts again and sanitized config is stable =='

# Unrecognized key files are not deleted, but remain unusable by the tool.
printf 'personal private key\n' > "$CASE_HOME/.config/devbox-backup/id_ed25519"
printf 'ssh-ed25519 AAAAFIXTURE personal-key\n' > "$CASE_HOME/.config/devbox-backup/id_ed25519.pub"
chown developer:developer "$CASE_HOME/.config/devbox-backup/id_ed25519"*
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'third-box\nthird-borg\n' \
  "$TEST_ROOT/legacy-backup-personal.log" 'bash /work/bin/devbox-backup list'
[ -f "$CASE_HOME/.config/devbox-backup/id_ed25519" ]
[ -f "$CASE_HOME/.config/devbox-backup/id_ed25519.pub" ]
grep -Fq 'leaving them in place but never using them' "$TEST_ROOT/legacy-backup-personal.log"
assert_password_only_rsh "$CASE_STATE"
echo '== PASS: unrecognized keys are preserved but never selected =='

# Inherited secrets and --yes are not non-interactive bypasses.
clear_mock_logs
run_noninteractive "$CASE_HOME" "$CASE_STATE" "$TEST_ROOT/noninteractive-backup.log" \
  'bash /work/bin/devbox-backup list'
grep -Fq 'interactive terminal is required' "$TEST_ROOT/noninteractive-backup.log"
[ ! -e "$CASE_STATE/borg-args" ]
echo '== PASS: backup rejects non-interactive environment-supplied secrets =='

# Non-interactive rejection must happen before destructive legacy migration.
new_case noninteractive-legacy 'oldbox-20260101T000000Z'
write_legacy_config "$CASE_HOME" oldbox devbox-backup-oldbox
legacy_files=(
  "$CASE_HOME/.config/devbox-backup/config"
  "$CASE_HOME/.config/devbox-backup/id_ed25519"
  "$CASE_HOME/.config/devbox-backup/id_ed25519.pub"
  "$CASE_HOME/.config/devbox-backup/known_hosts"
  "$CASE_HOME/.config/devbox-backup/config.abc123"
  "$CASE_HOME/.config/devbox-backup/hostkey-scan.abc123"
  "$CASE_HOME/.config/devbox-backup/known_hosts.abc123"
)
legacy_sum="$(sha256sum "${legacy_files[@]}")"
run_noninteractive "$CASE_HOME" "$CASE_STATE" "$TEST_ROOT/noninteractive-legacy-backup.log" \
  'bash /work/bin/devbox-backup list'
grep -Fq 'interactive terminal is required' "$TEST_ROOT/noninteractive-legacy-backup.log"
[ "$legacy_sum" = "$(sha256sum "${legacy_files[@]}")" ]
run_noninteractive "$CASE_HOME" "$CASE_STATE" "$TEST_ROOT/noninteractive-legacy-restore.log" \
  "bash /work/bin/devbox-restore --archive oldbox-20260101T000000Z --dest $CASE_HOME/out --yes"
grep -Fq 'interactive terminal is required' "$TEST_ROOT/noninteractive-legacy-restore.log"
[ "$legacy_sum" = "$(sha256sum "${legacy_files[@]}")" ]
[ ! -e "$CASE_HOME/out" ]
[ ! -e "$CASE_STATE/borg-args" ]
echo '== PASS: non-interactive runs preserve legacy config, keys, and temp files =='

# Restore migrates the same legacy format and always excludes config/status/
# keys, even when --yes skips the destination confirmation.
new_case legacy-restore 'oldbox-20260101T000000Z'
write_legacy_config "$CASE_HOME" oldbox devbox-restore-oldbox
# The legacy config identifies this dedicated path, so even a private-only
# keyfile is recognized and removed without deleting unrelated personal keys.
rm -f "$CASE_HOME/.config/devbox-backup/id_ed25519.pub"
run_interactive "$CASE_HOME" "$CASE_STATE" \
  $'restore-box\nrestore-borg\n' \
  "$TEST_ROOT/legacy-restore.log" \
  "bash /work/bin/devbox-restore --archive oldbox-20260101T000000Z --dest $CASE_HOME/out --yes"
assert_sanitized_config "$CASE_HOME"
assert_runtime_secrets "$CASE_STATE" restore-box restore-borg
assert_password_only_rsh "$CASE_STATE"
[ ! -e "$CASE_HOME/.config/devbox-backup/id_ed25519" ]
[ ! -e "$CASE_HOME/.config/devbox-backup/id_ed25519.pub" ]
assert_legacy_temp_files_removed "$CASE_HOME"
for pattern in \
  'sh:SailfishOS' \
  'sh:.config/SailfishSDK' \
  'sh:.local/bin/sfdk' \
  'sh:.config/devbox-backup/config' \
  'sh:.config/devbox-backup/config.*' \
  'sh:.config/devbox-backup/status' \
  'sh:.config/devbox-backup/status.*' \
  'sh:.config/devbox-backup/known_hosts' \
  'sh:.config/devbox-backup/known_hosts.*' \
  'sh:.config/devbox-backup/hostkey-scan.*' \
  'sh:.config/devbox-backup/id_ed25519*'; do
  grep -Fq "$pattern" "$CASE_STATE/borg-args"
done
assert_no_secret_output "$TEST_ROOT/legacy-restore.log" restore-box restore-borg
echo '== PASS: legacy restore migrates auth and unconditionally excludes secrets =='

clear_mock_logs
run_noninteractive "$CASE_HOME" "$CASE_STATE" "$TEST_ROOT/noninteractive-restore.log" \
  "bash /work/bin/devbox-restore --archive oldbox-20260101T000000Z --dest $CASE_HOME/out2 --yes"
grep -Fq 'interactive terminal is required' "$TEST_ROOT/noninteractive-restore.log"
[ ! -e "$CASE_STATE/borg-args" ]
run_noninteractive "$CASE_HOME" "$CASE_STATE" "$TEST_ROOT/include-config.log" \
  'bash /work/bin/devbox-restore --include-config'
grep -Fq -- '--include-config is disabled' "$TEST_ROOT/include-config.log"
[ ! -e "$CASE_STATE/borg-args" ]
echo '== PASS: restore has no non-interactive or legacy-config restoration bypass =='

# Config is data, not shell code: an active statement must never execute.
new_case malicious-config 'oldbox-20260101T000000Z'
write_legacy_config "$CASE_HOME" oldbox devbox-backup-oldbox
printf 'touch /home/developer/backup-test/config-pwned\n' >> "$CASE_HOME/.config/devbox-backup/config"
chown developer:developer "$CASE_HOME/.config/devbox-backup/config"
if run_interactive "$CASE_HOME" "$CASE_STATE" '' "$TEST_ROOT/malicious-config.log" \
  'bash /work/bin/devbox-backup list'; then
  echo 'FAIL: active config statement was accepted' >&2
  exit 1
fi
grep -Fq 'unsupported config statement' "$TEST_ROOT/malicious-config.log"
grep -Fq 'correct the config or move it aside' "$TEST_ROOT/malicious-config.log"
[ ! -e /home/developer/backup-test/config-pwned ]
[ ! -e "$CASE_STATE/borg-args" ]
echo '== PASS: legacy config statements are rejected without execution =='

# A Borg list that emits an archive and then fails must not lead to extraction.
new_case partial-list 'oldbox-20260101T000000Z'
write_legacy_config "$CASE_HOME" oldbox devbox-backup-oldbox
# Migrate once, then use the sanitized config for the failure fixture.
run_interactive "$CASE_HOME" "$CASE_STATE" $'new-box-password\nnew-borg-passphrase\n' \
  "$TEST_ROOT/partial-list-setup.log" 'bash /work/bin/devbox-backup list'
touch "$CASE_STATE/borg_list_fail"
chown developer:developer "$CASE_STATE/borg_list_fail"
clear_mock_logs
if run_interactive "$CASE_HOME" "$CASE_STATE" $'failure-box\nfailure-borg\n' \
  "$TEST_ROOT/partial-list.log" \
  "bash /work/bin/devbox-restore --archive oldbox-20260101T000000Z --dest $CASE_HOME/out --yes"; then
  echo 'FAIL: partial borg list unexpectedly allowed restore' >&2
  exit 1
fi
grep -Fq 'listing archives failed' "$TEST_ROOT/partial-list.log"
if [ -f "$CASE_STATE/borg-args" ] && grep -Eq '^extract( |$)' "$CASE_STATE/borg-args"; then
  echo 'FAIL: restore extracted after a partial list failure' >&2
  exit 1
fi
echo '== PASS: partial borg list failures stop restore before extraction =='

# Argument fixtures above prove wiring; this real local repository proves the
# shell patterns themselves omit SDK payloads without excluding project files.
apt-get install -y --no-install-recommends borgbackup >/dev/null
export BORG_PASSPHRASE='local-pattern-fixture-only'
borg init --encryption=repokey /tmp/devbox-backup-pattern-repo >/dev/null 2>&1
mkdir -p /tmp/devbox-backup-pattern-home/SailfishOS \
  /tmp/devbox-backup-pattern-home/.config/SailfishSDK
printf 'excluded\n' > /tmp/devbox-backup-pattern-home/SailfishOS/payload
printf 'excluded\n' > /tmp/devbox-backup-pattern-home/.config/SailfishSDK/config
printf 'included\n' > /tmp/devbox-backup-pattern-home/project-file
cd /tmp/devbox-backup-pattern-home
borg create \
  --exclude 'sh:SailfishOS' \
  --exclude 'sh:.config/SailfishSDK' \
  /tmp/devbox-backup-pattern-repo::fixture .
borg list /tmp/devbox-backup-pattern-repo::fixture > /tmp/devbox-backup-pattern-list
grep -Eq ' project-file$' /tmp/devbox-backup-pattern-list
if grep -Eq 'SailfishOS|SailfishSDK' /tmp/devbox-backup-pattern-list; then
  echo 'FAIL: real Borg archive contains SDK payload paths' >&2
  exit 1
fi
echo '== PASS: real Borg patterns exclude SDK payloads and keep projects =='

# Simulate an archive created before SDK guards existed. Restore must filter its
# SDK payloads and generated wrapper while retaining ordinary project files.
mkdir -p /tmp/devbox-backup-pattern-home/.local/bin
printf 'old wrapper\n' > /tmp/devbox-backup-pattern-home/.local/bin/sfdk
cd /tmp/devbox-backup-pattern-home
borg create /tmp/devbox-backup-pattern-repo::old .
mkdir -p /tmp/devbox-backup-pattern-restore
cd /tmp/devbox-backup-pattern-restore
borg extract \
  --exclude 'sh:SailfishOS' \
  --exclude 'sh:.config/SailfishSDK' \
  --exclude 'sh:.local/bin/sfdk' \
  /tmp/devbox-backup-pattern-repo::old
[ -f project-file ]
[ ! -e SailfishOS ]
[ ! -e .config/SailfishSDK ]
[ ! -e .local/bin/sfdk ]
echo '== PASS: old archives cannot restore SDK payloads or wrappers =='
EOF
