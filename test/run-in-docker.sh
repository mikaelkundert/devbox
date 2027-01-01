#!/bin/bash
# Test the full install chain inside a container — no server needed.
#
#   test/run-in-docker.sh [image]      # default: ubuntu:26.04 (the supported LTS)
#                                      # an explicit image is for experiments only
#
# Runs on the host's CPU architecture (containers inherit it), so this also
# exercises the arm64 path on an arm64 machine. DEVBOX_TEST_MODE=1 keeps
# short-cutting the swap/ufw/docker modules: swap and ufw would self-skip
# via in_container inside this sandbox anyway, but the docker module's
# dead-daemon check can never pass nested inside the test container.
# install.sh runs TWICE — the second run must pass cleanly (idempotency).
# nvm checks cover the security floor, invalid overrides, installer environment
# isolation, invocation ordering, upgrades through setup and devbox-update,
# newer-version preservation, and avoiding reinstallation on the second run.
# The state file must also carry REAL tool versions: a tool that a scripted
# (non-interactive) login shell cannot see degrades to "n/a" there — an
# existence-only state check once let exactly that slip through.
# The login shell banner is asserted too: `su - developer` (how both
# runbooks become the developer, and su has no pam_motd) must print it in a
# real interactive login shell, while scripted `su - developer -c` stays
# clean — run_as_developer captures would be polluted otherwise.
# Bootstrap/manifest and artifact tamper fixtures live in run-bootstrap.sh and
# run-integrity.sh respectively; this test exercises real upstream installs.
set -euo pipefail

IMAGE="${1:-ubuntu:26.04}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "== devbox-setup container test: ${IMAGE} ($(uname -m) host)"
docker run --rm -i -e DEVBOX_TEST_MODE=1 -v "${ROOT}:/src:ro" "$IMAGE" bash -s <<'EOF'
  set -euo pipefail
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y >/dev/null
  apt-get install -y --no-install-recommends git ca-certificates >/dev/null   # bootstrap prerequisites; verification is tested separately
  cp -r /src /work
  cd /work
  bash scripts/install.sh

  installed_nvm_version() {
    su - developer -c 'source "$HOME/.nvm/nvm.sh" >/dev/null 2>&1 && nvm --version'
  }

  assert_nvm_supported() {
    local version
    version="$(installed_nvm_version)"
    echo "nvm version: ${version}"
    if ! dpkg --compare-versions "${version#v}" ge 0.42.0; then
      echo "FAIL: nvm ${version} is below the 0.42.0 security floor" >&2
      exit 1
    fi
  }

  simulate_nvm_version() {
    local version="$1"
    rm -f /tmp/devbox-nvm-install-called
    # This fixture reports the selected release and records any install call.
    # Hostile exports verify that the real installer ignores profile overrides;
    # no vulnerable nvm code is downloaded or executed by the test.
    cat > /home/developer/.nvm/nvm.sh <<'FAKE_NVM'
export NVM_INSTALL_VERSION=v0.41.0
export NODE_VERSION=24
export NVM_SOURCE=https://raw.githubusercontent.com/nvm-sh/nvm/v0.41.0/nvm.sh
export METHOD=script
for NVM_TEST_NODE in "$HOME"/.nvm/versions/node/v*/bin/node; do
  if [ -x "$NVM_TEST_NODE" ]; then
    export PATH="$(dirname "$NVM_TEST_NODE"):$PATH"
    break
  fi
done
unset NVM_TEST_NODE
nvm() {
  case "${1:-}" in
    --version|-v)
      printf '%s\n' 'NVM_TEST_VERSION'
      ;;
    which)
      command -v node
      ;;
    install)
      touch /tmp/devbox-nvm-install-called
      return 99
      ;;
    *)
      return 99
      ;;
  esac
}
FAKE_NVM
    sed -i "s/NVM_TEST_VERSION/${version}/" /home/developer/.nvm/nvm.sh
    chown developer:developer /home/developer/.nvm/nvm.sh
    test "$(installed_nvm_version)" = "$version"
  }

  assert_nvm_supported
  echo "== PASS: fresh install uses supported nvm =="

  for invalid in v0.41.0 not-a-version; do
    if NVM_VERSION="$invalid" bash scripts/modules/30-nodejs.sh >/dev/null 2>&1; then
      echo "FAIL: setup accepted NVM_VERSION=${invalid}" >&2
      exit 1
    fi
    if NVM_VERSION="$invalid" devbox-update >/dev/null 2>&1; then
      echo "FAIL: devbox-update accepted NVM_VERSION=${invalid}" >&2
      exit 1
    fi
  done
  echo "== PASS: vulnerable and malformed nvm overrides rejected =="

  simulate_nvm_version 0.41.0
  bash scripts/modules/30-nodejs.sh
  assert_nvm_supported
  test ! -e /tmp/devbox-nvm-install-called
  echo "== PASS: setup upgrades before Node install and ignores profile overrides =="

  simulate_nvm_version 99.0.0
  bash scripts/modules/30-nodejs.sh
  test "$(installed_nvm_version)" = "99.0.0"
  test ! -e /tmp/devbox-nvm-install-called
  su - developer -c 'git -C "$HOME/.nvm" checkout -f HEAD -- nvm.sh >/dev/null'
  assert_nvm_supported
  echo "== PASS: setup preserves nvm newer than the requested release =="

  simulate_nvm_version 0.41.0
  devbox-update
  assert_nvm_supported
  test ! -e /tmp/devbox-nvm-install-called
  echo "== PASS: devbox-update upgrades before Node install and ignores profile overrides =="

  echo
  echo "== second run — must be a clean no-op =="
  SECOND_RUN_OUTPUT="$(bash scripts/install.sh 2>&1)"
  printf '%s\n' "$SECOND_RUN_OUTPUT"
  if grep -Eq 'installing nvm|upgrading nvm' <<<"$SECOND_RUN_OUTPUT"; then
    echo "FAIL: second run reinstalled or upgraded nvm" >&2
    exit 1
  fi
  assert_nvm_supported
  test -f /var/lib/devbox-setup/state
  SUMMARY="$(grep "^summary=" /var/lib/devbox-setup/state || true)"
  echo "state summary: ${SUMMARY:-<missing>}"
  # The state file quotes the value: summary='node=v…' — the ? glob
  # swallows the opening quote in the pattern below.
  case "$SUMMARY" in
    *n/a*)
      echo "FAIL: a tool degraded to n/a in the state summary" >&2
      exit 1 ;;
    "summary="?node=v*" npm="*" rustc="*" cargo="*" opencode="*)
      echo "== PASS: two clean runs, real tool versions in state ==" ;;
    *)
      echo "FAIL: state summary lacks expected version fields" >&2
      exit 1 ;;
  esac
  # Backup toolchain: binaries plus the day-2 utilities (fresh boxes must
  # advertise working commands, so their presence is part of convergence).
  command -v borg >/dev/null
  command -v sshpass >/dev/null
  command -v devbox-backup >/dev/null
  command -v devbox-restore >/dev/null
  command -v devbox-setup-sfdk >/dev/null
  echo "== PASS: day-2 tools present (backup/restore + optional Sailfish SDK setup) =="
  # Timezone: the sandbox has no systemd, so this also exercises the
  # non-systemd path of 05-timezone (symlink + /etc/timezone write); the
  # double run above already proved it converges to a no-op.
  test "$(cat /etc/timezone 2>/dev/null)" = "Europe/Helsinki"
  echo "== PASS: timezone set (Europe/Helsinki) =="

  # Login-shell banner: `su - developer` is how the runbooks become the
  # developer after `ssh root@` and under `lxc exec devbox -- su -
  # developer`, and su has no pam_motd — so the /etc/profile.d hook must
  # print the banner in a real interactive login shell. `script` lends the
  # pty (bsdutils is Priority: required); the piped `exit` logs back out
  # again. The scripted non-interactive login shells every module relies on
  # must stay silent.
  test -f /etc/profile.d/devbox-banner.sh
  LOGIN_BANNER="$(printf 'exit\n' | script -qec 'su - developer' /dev/null | tr -d '\r')"
  test "$(grep -c 'ephemeral by design' <<<"$LOGIN_BANNER")" -eq 1
  test -z "$(su - developer -c true)"
  echo "== PASS: banner in developer login shells, silent when scripted =="

  # Ready-to-paste hints are rendered for the reader: developer pastes the
  # bare commands (they have no root to `su` with), root keeps the
  # `su - developer -c` wrappers. Capture first — `grep -q` on a live pipe
  # closes it at the first match and pipefail would turn the writer's
  # SIGPIPE into a test failure.
  DEV_BANNER_OUTPUT="$(su - developer -c devbox-banner)"
  grep -q 'opencode auth login hetzner' <<<"$DEV_BANNER_OUTPUT"
  if grep -q 'su - developer' <<<"$DEV_BANNER_OUTPUT"; then
    echo "FAIL: developer-facing banner still shows su - wrappers" >&2
    exit 1
  fi
  grep -q "su - developer -c 'opencode auth login" <<<"$(devbox-banner)"
  echo "== PASS: banner hints match the reading user =="
EOF
