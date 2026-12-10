#!/bin/bash
# 20-user: the non-root work account.
#
# No sudo and no SSH keys — root-only login by design: operators ssh in as
# root and run `su - developer` (login shell!) when a user terminal is needed.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if id -u "$DEVBOX_USER" >/dev/null 2>&1; then
  log "user ${DEVBOX_USER} already exists"
else
  log "creating user ${DEVBOX_USER}"
  useradd -m -U -s /bin/bash "$DEVBOX_USER"
fi

# Normalise shell and membership even for pre-existing users.
usermod -s /bin/bash "$DEVBOX_USER"
usermod -aG users "$DEVBOX_USER" 2>/dev/null || true

HOME_DIR="$(developer_home)"
install -d -m 700 -o "$DEVBOX_USER" -g "$DEVBOX_USER" "$HOME_DIR/.ssh"

log "user ${DEVBOX_USER} ready (uid=$(id -u "$DEVBOX_USER"), groups: $(id -Gn "$DEVBOX_USER" | tr ' ' ','))"
