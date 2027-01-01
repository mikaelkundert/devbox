#!/bin/bash
# Test optional Sailfish SDK setup with local fixtures — no upstream downloads.
# Usage: test/run-sfdk.sh [image] (default ubuntu:26.04, needs Docker).
set -euo pipefail

IMAGE="${1:-ubuntu:26.04}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "== devbox Sailfish SDK setup test: ${IMAGE} ($(uname -m) host) =="
docker run --rm -i -v "${ROOT}:/src:ro" "$IMAGE" bash -s <<'EOF'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -y >/dev/null
apt-get install -y --no-install-recommends util-linux binutils >/dev/null
cp -r /src /work
useradd -m -U -s /bin/bash developer
useradd -o -u 0 -M -d /tmp/toor -s /bin/bash toor

STATE=/tmp/sfdk-test-state
FIXTURES=/fixtures
mkdir -p "$STATE" "$FIXTURES/bin"
chmod 0777 "$STATE"
cp /home/developer/.profile "$FIXTURES/profile.orig"
cp /home/developer/.bashrc "$FIXTURES/bashrc.orig"

cat > "$FIXTURES/fake-apt" <<'MOCK'
#!/bin/bash
set -euo pipefail
printf '%s\n' "$*" >> /tmp/sfdk-test-state/apt-args
MOCK

cat > "$FIXTURES/fake-curl" <<'MOCK'
#!/bin/bash
set -euo pipefail
out=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output) out="$2"; shift 2 ;;
    *) url="$1"; shift ;;
  esac
done
: "${out:?}" "${url:?}"
printf '%s\n' "$url" >> /tmp/sfdk-test-state/curl-args
if [ -e /tmp/sfdk-test-state/curl-symlink ]; then
  ln -s /etc/shadow "$out"
  exit 0
fi
if [ -e /tmp/sfdk-test-state/curl-no-license ] && [[ "$url" = */installers/* ]]; then
  cp /fixtures/installer-no-license.run "$out"
  exit 0
fi
case "$url" in
  */installers/*) src=/fixtures/installer.run ;;
  *Sailfish_SDK_Target-aarch64.tar.7z) src=/fixtures/target.7z ;;
  *Sailfish_SDK_Tooling-i486.tar.7z) src=/fixtures/tooling.7z ;;
  *) exit 22 ;;
esac
cp "$src" "$out"
MOCK

cat > "$FIXTURES/installer.run" <<'MOCK'
#!/bin/bash
# Jolla Developer Software Agreement for the Sailfish SDK
# Fixture license text for acceptance-path testing.
# ;<a href="http://www.virtualbox.org/">stop extraction</a>
set -euo pipefail
printf 'call\n' >> /tmp/sfdk-test-state/installer-calls
printf '%s\n' "${QT_QPA_PLATFORM:-}" > /tmp/sfdk-test-state/installer-env
printf '%s\n' "$*" > /tmp/sfdk-test-state/installer-args
mkdir -p "$HOME/SailfishOS/bin"
cp /fixtures/fake-sfdk "$HOME/SailfishOS/bin/sfdk"
chmod 0755 "$HOME/SailfishOS/bin/sfdk"
cat > /tmp/sfdk-test-state/tools-list <<'TOOLS'
SailfishOS-5.1.0.11 sdk-provided,latest
├─SailfishOS-5.1.0.11-aarch64 sdk-provided,latest
TOOLS
MOCK

cat > "$FIXTURES/fake-sfdk" <<'MOCK'
#!/bin/bash
set -euo pipefail
printf '%s\n' "$*" >> /tmp/sfdk-test-state/sfdk-args
case "${1:-}" in
  --version)
    printf 'sfdk 3.13.5\n'
    ;;
  tools)
    [ "${2:-}" = list ] || exit 90
    cat /tmp/sfdk-test-state/tools-list
    ;;
  config)
    [ "${2:-}" = --push ] && [ "${3:-}" = target ] || exit 91
    printf '%s\n' "$4" > /tmp/sfdk-test-state/selected-target
    ;;
  engine)
    case "${2:-}" in
      start) : ;;
      exec)
        if [ "${3:-}" = true ]; then exit 0; fi
        [ "${3:-}" = -- ] && [ "${4:-}" = sdk-assistant ] \
          && [ "${5:-}" = --non-interactive ] || exit 92
        type="$6"
        [ "${7:-}" = create ] || exit 93
        name="$8"
        archive="$9"
        [ -f "$archive" ] || exit 94
        case "$archive" in
          "$HOME"/.cache/devbox-setup-sfdk/*) ;;
          *) exit 95 ;;
        esac
        case "$type" in
          tooling)
            printf '%s user-defined\n' "$name" >> /tmp/sfdk-test-state/tools-list
            ;;
          target)
            [ "${10:-}" = --tooling ] && [ -n "${11:-}" ] \
              && [ "${12:-}" = --no-snapshot ] || exit 96
            printf '├─%s user-defined\n' "$name" >> /tmp/sfdk-test-state/tools-list
            ;;
          *) exit 97 ;;
        esac
        ;;
      *) exit 98 ;;
    esac
    ;;
  *) exit 99 ;;
esac
MOCK

cat > "$FIXTURES/bin/uname" <<'MOCK'
#!/bin/bash
if [ -e /tmp/sfdk-test-state/mock-arm ]; then
  printf 'aarch64\n'
else
  exec /usr/bin/uname "$@"
fi
MOCK

cat > /usr/local/bin/docker <<'MOCK'
#!/bin/bash
set -euo pipefail
[ "${1:-}" = info ] || exit 90
case " $* " in
  *' --format '*) printf '/tmp\n' ;;
esac
MOCK

sed '/Jolla Developer Software Agreement/,+2d' \
  "$FIXTURES/installer.run" > "$FIXTURES/installer-no-license.run"
printf 'fixture target archive\n' > "$FIXTURES/target.7z"
printf 'fixture tooling archive\n' > "$FIXTURES/tooling.7z"
chmod 0755 "$FIXTURES/fake-apt" "$FIXTURES/fake-curl" \
  "$FIXTURES/installer.run" "$FIXTURES/fake-sfdk" "$FIXTURES/bin/uname" \
  /usr/local/bin/docker

hash_file() {
  local value
  value="$(sha256sum < "$1")"
  printf '%s\n' "${value%% *}"
}
INSTALLER_HASH="$(hash_file "$FIXTURES/installer.run")"
TARGET_HASH="$(hash_file "$FIXTURES/target.7z")"
TOOLING_HASH="$(hash_file "$FIXTURES/tooling.7z")"
export SFDK_CURL="$FIXTURES/fake-curl"
export SFDK_APT_GET="$FIXTURES/fake-apt"
export SFDK_INSTALLER_SHA256="$INSTALLER_HASH"
export SFDK_TARGET_SHA256="$TARGET_HASH"
export SFDK_TOOLING_SHA256="$TOOLING_HASH"

reset_case() {
  # Remove the whole generated wrapper directory, including every .sfdk.*
  # temporary pattern, and recreate it with known developer ownership/mode.
  rm -rf /home/developer/SailfishOS /home/developer/.cache \
    /home/developer/.local /tmp/sfdk-decoy /tmp/sfdk-cache-target "$STATE"
  su - developer -c 'mkdir -p /home/developer/.local/bin'
  mkdir -p "$STATE"
  chmod 0777 "$STATE"
  cp "$FIXTURES/profile.orig" /home/developer/.profile
  cp "$FIXTURES/bashrc.orig" /home/developer/.bashrc
  chown developer:developer /home/developer/.profile /home/developer/.bashrc
  export SFDK_INSTALLER_SHA256="$INSTALLER_HASH"
  export SFDK_TARGET_SHA256="$TARGET_HASH"
  export SFDK_TOOLING_SHA256="$TOOLING_HASH"
}

run_pty() {
  local input="$1" log="$2"
  printf '%s' "$input" | script -q -e -E never \
    -c 'bash /work/bin/devbox-setup-sfdk' /dev/null > "$log" 2>&1
}

expect_pty_failure() {
  local input="$1" log="$2"
  if run_pty "$input" "$log"; then
    echo "FAIL: setup unexpectedly succeeded; see $log" >&2
    exit 1
  fi
}

reset_case
runuser -u developer -- bash /work/bin/devbox-setup-sfdk --help > "$STATE/help"
grep -Fq 'SailfishOS-5.2.0.23-aarch64' "$STATE/help"
if runuser -u developer -- bash /work/bin/devbox-setup-sfdk >"$STATE/nonroot.log" 2>&1; then
  echo 'FAIL: non-root setup unexpectedly succeeded' >&2
  exit 1
fi
grep -Fq 'run as root' "$STATE/nonroot.log"
if DEVBOX_USER=root bash /work/bin/devbox-setup-sfdk >"$STATE/root-user.log" 2>&1; then
  echo 'FAIL: root was accepted as the SDK work account' >&2
  exit 1
fi
grep -Fq 'must be a non-root work account' "$STATE/root-user.log"
if DEVBOX_USER=toor bash /work/bin/devbox-setup-sfdk >"$STATE/uid-alias.log" 2>&1; then
  echo 'FAIL: a UID 0 alias was accepted as the SDK work account' >&2
  exit 1
fi
grep -Fq 'must resolve to a non-root UID' "$STATE/uid-alias.log"
if env -u SFDK_INSTALLER_SHA256 SFDK_SDK_VERSION=9.9.9 \
  bash /work/bin/devbox-setup-sfdk >"$STATE/version-override.log" 2>&1; then
  echo 'FAIL: unreviewed SDK version override was accepted' >&2
  exit 1
fi
grep -Fq 'set SFDK_INSTALLER_SHA256' "$STATE/version-override.log"
if env -u SFDK_TARGET_SHA256 SFDK_TARGET_ARCH=armv7hl \
  bash /work/bin/devbox-setup-sfdk >"$STATE/arch-override.log" 2>&1; then
  echo 'FAIL: unreviewed target architecture override was accepted' >&2
  exit 1
fi
grep -Fq 'set SFDK_TARGET_SHA256' "$STATE/arch-override.log"
echo '== PASS: help, root check, and reviewed override requirements =='

reset_case
if bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/noninteractive.log" 2>&1; then
  echo 'FAIL: fresh noninteractive setup unexpectedly succeeded' >&2
  exit 1
fi
grep -Fq 'interactive terminal is required' "$STATE/noninteractive.log"
[ ! -e "$STATE/curl-args" ]
[ ! -e "$STATE/apt-args" ]

reset_case
expect_pty_failure $'NO\n' "$STATE/declined.log"
grep -Fq 'license not accepted' "$STATE/declined.log"
[ ! -e "$STATE/installer-calls" ]

reset_case
export SFDK_INSTALLER_SHA256="$(printf '%064d' 0)"
expect_pty_failure $'ACCEPT\n' "$STATE/bad-installer-hash.log"
grep -Fq 'SHA-256 mismatch' "$STATE/bad-installer-hash.log"
[ ! -e "$STATE/installer-calls" ]

reset_case
touch "$STATE/curl-symlink"
expect_pty_failure $'ACCEPT\n' "$STATE/symlink-installer.log"
grep -Fq 'SHA-256 mismatch' "$STATE/symlink-installer.log"
[ ! -e "$STATE/installer-calls" ]

reset_case
touch "$STATE/curl-no-license"
export SFDK_INSTALLER_SHA256="$(hash_file "$FIXTURES/installer-no-license.run")"
expect_pty_failure $'ACCEPT\n' "$STATE/no-license.log"
grep -Fq 'could not extract the embedded Jolla license' "$STATE/no-license.log"
[ ! -e "$STATE/installer-calls" ]
echo '== PASS: terminal/license gates and installer tamper rejection =='

reset_case
run_pty $'ACCEPT\n' "$STATE/success.log"
[ "$(wc -l < "$STATE/installer-calls")" -eq 1 ]
grep -Fxq 'minimal' "$STATE/installer-env"
for argument in \
  'non-interactive=1' \
  'accept-licenses=1' \
  'build-engine-type=docker' \
  'remove-packages=org.merproject.emulators.emulator_latest'; do
  grep -Fq -- "$argument" "$STATE/installer-args"
done
grep -Fq 'libxcb-xinerama0' "$STATE/apt-args"
grep -Fq 'SailfishSDK-3.13.5-linux64-online.run' "$STATE/curl-args"
grep -Fq 'Sailfish_OS-5.2.0.23-Sailfish_SDK_Tooling-i486.tar.7z' "$STATE/curl-args"
grep -Fq 'Sailfish_OS-5.2.0.23-Sailfish_SDK_Target-aarch64.tar.7z' "$STATE/curl-args"
grep -Eq 'engine exec -- sdk-assistant --non-interactive tooling create SailfishOS-5.2.0.23 /home/developer/.cache/devbox-setup-sfdk/run\.[[:alnum:]]+/Sailfish_OS-5.2.0.23-Sailfish_SDK_Tooling-i486.tar.7z' "$STATE/sfdk-args"
grep -Eq 'engine exec -- sdk-assistant --non-interactive target create SailfishOS-5.2.0.23-aarch64 /home/developer/.cache/devbox-setup-sfdk/run\.[[:alnum:]]+/Sailfish_OS-5.2.0.23-Sailfish_SDK_Target-aarch64.tar.7z --tooling SailfishOS-5.2.0.23 --no-snapshot' "$STATE/sfdk-args"
grep -Fxq 'SailfishOS-5.2.0.23-aarch64' "$STATE/selected-target"
[ "$(stat -c '%U' /home/developer/.local/bin/sfdk)" = developer ]
[ "$(stat -c '%a' /home/developer/.local/bin)" = 755 ]
if compgen -G '/home/developer/.local/bin/.sfdk.*' >/dev/null; then
  echo 'FAIL: wrapper temporary file survived successful setup' >&2
  exit 1
fi
[ "$(su - developer -c 'command -v sfdk')" = /home/developer/.local/bin/sfdk ]
[ "$(su - developer -c 'sfdk --version')" = 'sfdk 3.13.5' ]
[ ! -e /home/developer/.cache/devbox-setup-sfdk ]
if compgen -G '/tmp/devbox-setup-sfdk.*' >/dev/null; then
  echo 'FAIL: root artifact staging directory was not cleaned' >&2
  exit 1
fi
echo '== PASS: verified headless install, shared staging, target, and wrapper =='

curl_calls="$(wc -l < "$STATE/curl-args")"
installer_calls="$(wc -l < "$STATE/installer-calls")"
bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/second-run.log" 2>&1
[ "$(wc -l < "$STATE/curl-args")" -eq "$curl_calls" ]
[ "$(wc -l < "$STATE/installer-calls")" -eq "$installer_calls" ]
grep -Fq 'no downloads needed' "$STATE/second-run.log"
echo '== PASS: healthy second run is noninteractive and does not download/reinstall =='

# Replacing a symlinked wrapper must not truncate or chmod its target.
printf 'do not clobber\n' > /home/developer/wrapper-victim
chown developer:developer /home/developer/wrapper-victim
su - developer -c 'rm -f /home/developer/.local/bin/sfdk && ln -s /home/developer/wrapper-victim /home/developer/.local/bin/sfdk'
bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/wrapper-symlink.log" 2>&1
[ ! -L /home/developer/.local/bin/sfdk ]
grep -Fxq 'do not clobber' /home/developer/wrapper-victim
[ "$(su - developer -c 'sfdk --version')" = 'sfdk 3.13.5' ]
rm -f /home/developer/wrapper-victim
echo '== PASS: wrapper replacement does not follow symlinks =='

# Safe convergence applies to existing wrapper directories too.
su - developer -c 'chmod 0777 /home/developer/.local/bin'
bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/wrapper-mode.log" 2>&1
[ "$(stat -c '%a' /home/developer/.local/bin)" = 755 ]

# Fail after wrapper mktemp (the destination is a directory): temporary files
# must still be cleaned rather than leaking into later runs.
su - developer -c 'rm -f /home/developer/.local/bin/sfdk && mkdir /home/developer/.local/bin/sfdk'
if bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/wrapper-failure.log" 2>&1; then
  echo 'FAIL: wrapper directory unexpectedly accepted as a file' >&2
  exit 1
fi
grep -Fq 'could not install the sfdk wrapper' "$STATE/wrapper-failure.log"
if compgen -G '/home/developer/.local/bin/.sfdk.*' >/dev/null; then
  echo 'FAIL: wrapper temporary file survived a post-mktemp failure' >&2
  exit 1
fi
echo '== PASS: wrapper modes converge and temporary files never leak =='

# A target without its tooling is inconsistent, not a ready installation.
reset_case
su - developer -c /fixtures/installer.run
printf '├─SailfishOS-5.2.0.23-aarch64 user-defined\n' > "$STATE/tools-list"
rm -f "$STATE/installer-calls" "$STATE/installer-args" "$STATE/installer-env" \
  "$STATE/sfdk-args" "$STATE/curl-args" "$STATE/apt-args"
chown -R developer:developer "$STATE"
chmod 0777 "$STATE"
run_pty $'ACCEPT\n' "$STATE/missing-tooling.log"
grep -Fq 'tooling create SailfishOS-5.2.0.23' "$STATE/sfdk-args"
if grep -Fq 'target create' "$STATE/sfdk-args"; then
  echo 'FAIL: an already listed target was unnecessarily reinstalled' >&2
  exit 1
fi
if grep -Fq 'Sailfish_SDK_Target-aarch64.tar.7z' "$STATE/curl-args"; then
  echo 'FAIL: target archive was downloaded for an already listed target' >&2
  exit 1
fi
grep -Fxq 'SailfishOS-5.2.0.23-aarch64' "$STATE/selected-target"

# A near-match target name must not satisfy exact target detection.
reset_case
su - developer -c /fixtures/installer.run
cat > "$STATE/tools-list" <<'TOOLS'
SailfishOS-5.2.0.23 user-defined
├─SailfishOS-5.2.0.23-aarch64-old user-defined
TOOLS
rm -f "$STATE/installer-calls" "$STATE/installer-args" "$STATE/installer-env" \
  "$STATE/sfdk-args" "$STATE/curl-args" "$STATE/apt-args"
chown -R developer:developer "$STATE"
chmod 0777 "$STATE"
run_pty $'ACCEPT\n' "$STATE/near-match.log"
grep -Eq 'target create SailfishOS-5.2.0.23-aarch64 /home/developer/.cache/devbox-setup-sfdk/run\.[[:alnum:]]+/Sailfish_OS-5.2.0.23-Sailfish_SDK_Target-aarch64.tar.7z' "$STATE/sfdk-args"
if grep -Fq 'tooling create' "$STATE/sfdk-args"; then
  echo 'FAIL: exact existing tooling was reinstalled for a near-match target' >&2
  exit 1
fi
grep -Fxq 'SailfishOS-5.2.0.23-aarch64' "$STATE/selected-target"
echo '== PASS: exact state parsing repairs missing tooling and near matches =='

# A decoy earlier in PATH must not be mistaken for the generated wrapper.
reset_case
su - developer -c /fixtures/installer.run
cat > "$STATE/tools-list" <<'TOOLS'
SailfishOS-5.2.0.23 user-defined
├─SailfishOS-5.2.0.23-aarch64 user-defined
TOOLS
# Install the managed hook first, then append a decoy after it in .profile.
bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/decoy-setup.log" 2>&1
mkdir -p /tmp/sfdk-decoy
cat > /tmp/sfdk-decoy/sfdk <<'DECOY'
#!/bin/sh
printf 'decoy sfdk\n'
DECOY
chmod 0755 /tmp/sfdk-decoy/sfdk
su - developer -c 'printf "export PATH=\"/tmp/sfdk-decoy:\$PATH\"\n" >> /home/developer/.profile'
if bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/decoy-path.log" 2>&1; then
  echo 'FAIL: decoy sfdk produced a false readiness result' >&2
  exit 1
fi
grep -Fq 'sfdk resolves to /tmp/sfdk-decoy/sfdk' "$STATE/decoy-path.log"
echo '== PASS: readiness requires the exact generated wrapper =='

# Tooling tamper case: stop before tooling creation and before any target download.
reset_case
su - developer -c /fixtures/installer.run
rm -f "$STATE/installer-calls" "$STATE/installer-args" "$STATE/installer-env" \
  "$STATE/sfdk-args" "$STATE/curl-args" "$STATE/apt-args"
chown -R developer:developer "$STATE"
chmod 0777 "$STATE"
export SFDK_TOOLING_SHA256="$(printf '%064d' 0)"
expect_pty_failure $'ACCEPT\n' "$STATE/bad-tooling-hash.log"
grep -Fq 'SHA-256 mismatch' "$STATE/bad-tooling-hash.log"
grep -Fq 'Sailfish_SDK_Tooling-i486.tar.7z' "$STATE/curl-args"
if grep -Fq 'Sailfish_SDK_Target-aarch64.tar.7z' "$STATE/curl-args"; then
  echo 'FAIL: target was downloaded after tooling tampering' >&2
  exit 1
fi
if grep -Fq 'tooling create' "$STATE/sfdk-args"; then
  echo 'FAIL: tampered tooling reached sdk-assistant' >&2
  exit 1
fi
echo '== PASS: tooling tampering stops before tooling/target installation =='

# Target-only tamper case: preserve a fake SDK and its tooling, then prove a
# bad target archive is rejected before sdk-assistant target create is called.
reset_case
su - developer -c /fixtures/installer.run
printf 'SailfishOS-5.2.0.23 user-defined\n' >> "$STATE/tools-list"
rm -f "$STATE/installer-calls" "$STATE/installer-args" "$STATE/installer-env" \
  "$STATE/sfdk-args" "$STATE/curl-args" "$STATE/apt-args"
chown -R developer:developer "$STATE"
chmod 0777 "$STATE"
export SFDK_TARGET_SHA256="$(printf '%064d' 0)"
expect_pty_failure $'ACCEPT\n' "$STATE/bad-target-hash.log"
grep -Fq 'SHA-256 mismatch' "$STATE/bad-target-hash.log"
grep -Fq 'Sailfish_SDK_Target-aarch64.tar.7z' "$STATE/curl-args"
if grep -Fq 'Sailfish_SDK_Tooling-i486.tar.7z' "$STATE/curl-args"; then
  echo 'FAIL: existing tooling was downloaded again' >&2
  exit 1
fi
if grep -Fq 'target create' "$STATE/sfdk-args"; then
  echo 'FAIL: tampered target reached sdk-assistant' >&2
  exit 1
fi
echo '== PASS: target-only setup reuses tooling and rejects target tampering =='

# A failure after real staging must clean only this run's unique directory and
# preserve unrelated/pre-existing cache content.
reset_case
su - developer -c /fixtures/installer.run
su - developer -c 'install -d -m 0777 /home/developer/.cache/devbox-setup-sfdk && printf "keep\n" > /home/developer/.cache/devbox-setup-sfdk/keep'
rm -f "$STATE/installer-calls" "$STATE/installer-args" "$STATE/installer-env" \
  "$STATE/sfdk-args" "$STATE/curl-args" "$STATE/apt-args"
chown -R developer:developer "$STATE"
chmod 0777 "$STATE"
export SFDK_TARGET_SHA256="$(printf '%064d' 0)"
expect_pty_failure $'ACCEPT\n' "$STATE/cleanup-preserve.log"
grep -Fq 'keep' /home/developer/.cache/devbox-setup-sfdk/keep
[ "$(stat -c '%a' /home/developer/.cache/devbox-setup-sfdk)" = 700 ]
if compgen -G '/home/developer/.cache/devbox-setup-sfdk/run.*' >/dev/null; then
  echo 'FAIL: per-run staging directory survived cleanup' >&2
  exit 1
fi
echo '== PASS: failed staging cleans only current-run files =='

# A differently owned staging parent must fail closed before archive consumption.
reset_case
su - developer -c /fixtures/installer.run
mkdir -p /home/developer/.cache/devbox-setup-sfdk
chmod 0777 /home/developer/.cache/devbox-setup-sfdk
rm -f "$STATE/installer-calls" "$STATE/installer-args" "$STATE/installer-env" \
  "$STATE/sfdk-args" "$STATE/curl-args" "$STATE/apt-args"
chown -R developer:developer "$STATE"
chmod 0777 "$STATE"
expect_pty_failure $'ACCEPT\n' "$STATE/unsafe-parent.log"
grep -Fq 'unsafe developer directory' "$STATE/unsafe-parent.log"
if grep -Eq 'tooling create|target create' "$STATE/sfdk-args"; then
  echo 'FAIL: archive was consumed through an unsafe staging parent' >&2
  exit 1
fi
echo '== PASS: differently owned staging parents are rejected =='

reset_case
su - developer -c /fixtures/installer.run
su - developer -c 'mkdir -p /tmp/sfdk-cache-target && ln -s /tmp/sfdk-cache-target /home/developer/.cache'
rm -f "$STATE/installer-calls" "$STATE/installer-args" "$STATE/installer-env" \
  "$STATE/sfdk-args" "$STATE/curl-args" "$STATE/apt-args"
chown -R developer:developer "$STATE"
chmod 0777 "$STATE"
expect_pty_failure $'ACCEPT\n' "$STATE/symlink-cache.log"
grep -Fq 'unsafe developer directory' "$STATE/symlink-cache.log"
if grep -Eq 'tooling create|target create' "$STATE/sfdk-args"; then
  echo 'FAIL: archive was consumed through a symlinked cache component' >&2
  exit 1
fi
echo '== PASS: symlinked staging path components are rejected =='

reset_case
su - developer -c 'mkdir -p /home/developer/SailfishOS'
if bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/incomplete.log" 2>&1; then
  echo 'FAIL: incomplete SDK directory was overwritten' >&2
  exit 1
fi
grep -Fq 'refusing to delete or overwrite' "$STATE/incomplete.log"
[ -d /home/developer/SailfishOS ]

reset_case
su - developer -c 'ln -s /tmp/devbox-no-such-sdk /home/developer/SailfishOS'
if bash /work/bin/devbox-setup-sfdk </dev/null >"$STATE/dangling-sdk.log" 2>&1; then
  echo 'FAIL: dangling SDK symlink was accepted' >&2
  exit 1
fi
grep -Fq 'SDK home must not be a symlink' "$STATE/dangling-sdk.log"
[ -L /home/developer/SailfishOS ]

reset_case
touch "$STATE/mock-arm"
if PATH="$FIXTURES/bin:$PATH" bash /work/bin/devbox-setup-sfdk \
  </dev/null >"$STATE/arm.log" 2>&1; then
  echo 'FAIL: unsupported ARM host was accepted' >&2
  exit 1
fi
grep -Fq 'supports x86-64 hosts only' "$STATE/arm.log"
[ ! -e "$STATE/curl-args" ]
echo '== PASS: incomplete installs are preserved and ARM fails clearly =='
EOF
