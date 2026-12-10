#!/bin/bash
# devbox-setup entry point.
#
# Runs every module in scripts/modules/ in lexical order. Strict, fail-fast:
# the first module failure aborts the run. Every module is idempotent, so this
# script is safe to re-run at any time to converge a box (fresh or existing).
#
#   bash scripts/install.sh                 # as root
#   DEVBOX_TEST_MODE=1 bash scripts/install.sh   # container-friendly variant
#
# Full output is appended to /var/log/devbox-setup.log.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/scripts/lib/common.sh"

require_root

mkdir -p "$(dirname "$DEVBOX_LOG")"
touch "$DEVBOX_LOG"
exec > >(tee -a "$DEVBOX_LOG") 2>&1

log "=== devbox-setup start: $(date -u '+%Y-%m-%dT%H:%M:%SZ') os=$(os_field PRETTY_NAME) arch=$(uname -m)"

for module in "$ROOT"/scripts/modules/*.sh; do
  log "--- module: $(basename "$module")"
  bash "$module"
done

log "=== devbox-setup done — all modules completed successfully"
