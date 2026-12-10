#!/bin/bash
# 50-opencode: the opencode AI coding agent, installed by its official
# installer (platform/arch-adaptive) under the devbox user:
# ~/.opencode/bin/opencode plus a PATH line in ~/.bashrc.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

HOME_DIR="$(developer_home)"
BASHRC="${HOME_DIR}/.bashrc"

if run_as_developer 'command -v opencode >/dev/null 2>&1'; then
  log "opencode already installed: $(run_as_developer 'opencode --version')"
else
  log "installing opencode for ${DEVBOX_USER}"
  run_as_developer "curl -fsSL https://opencode.ai/install | bash"
fi

# Belt and braces: guarantee the PATH line exists (idempotent).
if ! grep -qs "\.opencode/bin" "$BASHRC"; then
  printf '\n# opencode\nexport PATH="%s/.opencode/bin:$PATH"\n' "$HOME_DIR" >> "$BASHRC"
  chown "$DEVBOX_USER:$DEVBOX_USER" "$BASHRC"
  log "appended opencode PATH line to ${BASHRC}"
fi

run_as_developer 'opencode --version'
log "opencode ready for ${DEVBOX_USER} — first-run auth inside a session: opencode auth login"
