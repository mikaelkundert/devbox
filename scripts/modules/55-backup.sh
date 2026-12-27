#!/bin/bash
# 55-backup: borg + sshpass — the binaries behind devbox-backup/devbox-restore.
#
# Everything machine-specific (endpoint, credentials, profile) is collected
# interactively by the user-side wizard on the first `devbox-backup` /
# `devbox-restore` run, so this module stays pure install idempotency:
# nothing user-scoped, nothing hardcoded, safe to run inside the container
# test.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if ! command -v borg >/dev/null 2>&1; then
  # borg talks to a Storage Box over SSH (port 23) — WebDAV cannot host a
  # repository: without real file locking, borg corrupts repos on it.
  apt_install borgbackup
fi
if ! command -v sshpass >/dev/null 2>&1; then
  # sshpass exists for exactly one moment: the wizard uses it a single time
  # to install the generated SSH key, then the storage-box password is
  # discarded — it is never written to disk (unless key auth is explicitly
  # declined in the wizard).
  apt_install sshpass
fi

log "borg ready: $(borg --version 2>/dev/null || echo n/a) (apt: borgbackup, sshpass)"
log "day-2: su - ${DEVBOX_USER} -c 'devbox-backup'   # wizard asks for the Storage Box, then takes the first backup"
