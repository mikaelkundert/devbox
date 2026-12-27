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
# The state file must also carry REAL tool versions: a tool that a scripted
# (non-interactive) login shell cannot see degrades to "n/a" there — an
# existence-only state check once let exactly that slip through.
set -euo pipefail

IMAGE="${1:-ubuntu:26.04}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "== devbox-setup container test: ${IMAGE} ($(uname -m) host)"
docker run --rm -e DEVBOX_TEST_MODE=1 -v "${ROOT}:/src:ro" "$IMAGE" bash -c '
  set -euo pipefail
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y >/dev/null
  apt-get install -y --no-install-recommends git ca-certificates >/dev/null   # replicate bootstrap prerequisites
  cp -r /src /work
  cd /work
  bash scripts/install.sh
  echo
  echo "== second run — must be a clean no-op =="
  bash scripts/install.sh
  test -f /var/lib/devbox-setup/state
  SUMMARY="$(grep "^summary=" /var/lib/devbox-setup/state || true)"
  echo "state summary: ${SUMMARY:-<missing>}"
  # The state file quotes the value: summary='node=v…' — the ? glob
  # swallows the opening quote, so no nested single quotes are needed
  # inside this (already single-quoted) bash -c block.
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
  echo "== PASS: backup tooling present (borg, sshpass, devbox-backup, devbox-restore) =="
  # Timezone: the sandbox has no systemd, so this also exercises the
  # non-systemd path of 05-timezone (symlink + /etc/timezone write); the
  # double run above already proved it converges to a no-op.
  test "$(cat /etc/timezone 2>/dev/null)" = "Europe/Helsinki"
  echo "== PASS: timezone set (Europe/Helsinki) =="
'
