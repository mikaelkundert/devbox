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
  # Both utilities prompt for the Storage Box password on every run. sshpass
  # supplies it to SSH through the child environment; neither it nor the borg
  # passphrase is written to disk, and client SSH keys are never used.
  apt_install sshpass
fi

log "borg ready: $(borg --version 2>/dev/null || echo n/a) (apt: borgbackup, sshpass)"
log "day-2: su - ${DEVBOX_USER} -c 'devbox-backup'   # wizard asks for the Storage Box, then takes the first backup"
