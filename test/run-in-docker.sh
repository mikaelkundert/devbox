#!/bin/bash
# Test the full install chain inside a container — no server needed.
#
#   test/run-in-docker.sh [image]      # default: ubuntu:26.04 (the supported LTS)
#                                      # an explicit image is for experiments only
#
# Runs on the host's CPU architecture (containers inherit it), so this also
# exercises the arm64 path on an arm64 machine. DEVBOX_TEST_MODE=1 makes the
# swap/ufw/docker modules no-ops (they cannot run in containers).
# install.sh runs TWICE — the second run must pass cleanly (idempotency).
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
  echo "== PASS: two clean runs, state marker present =="
'
