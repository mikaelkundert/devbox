#!/bin/bash
# 25-firewall: default-deny incoming, SSH only.
# The devbox is disposable and root is the only login — keep exposure minimal.
# Open ports ad hoc when a project needs them: devbox-port-allow 80,443/tcp
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if skip_in_test; then log "test mode — skipping ufw"; exit 0; fi

if ufw status 2>/dev/null | grep -q "Status: active"; then
  log "ufw already active — leaving existing rules untouched"
  exit 0
fi

ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw --force enable
ufw status verbose

log "firewall enabled (ssh-only)"
