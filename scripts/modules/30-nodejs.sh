#!/bin/bash
# 30-nodejs: nvm under the devbox user + the pinned Node major
# (NODE_MAJOR, default 24 = active LTS). nvm auto-detects the platform:
# official prebuilt binaries cover the common architectures, and it falls
# back to a source build on exotic ones (slower first install, still works).
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if run_as_developer '[ -s "$HOME/.nvm/nvm.sh" ]'; then
  log "nvm already installed for ${DEVBOX_USER}"
else
  log "installing nvm ${NVM_VERSION} for ${DEVBOX_USER}"
  run_as_developer "curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh | bash"
fi

if run_as_developer "source ~/.nvm/nvm.sh >/dev/null 2>&1 && [ -x \"\$(nvm which ${NODE_MAJOR})\" ]"; then
  log "node ${NODE_MAJOR} already installed"
else
  log "installing Node.js ${NODE_MAJOR} via nvm (downloads a prebuilt binary)"
  run_as_developer "source ~/.nvm/nvm.sh && nvm install ${NODE_MAJOR} && nvm alias default ${NODE_MAJOR}"
fi

run_as_developer "node -v && npm -v"
log "node ${NODE_MAJOR} ready for ${DEVBOX_USER} (user-scoped: available in login shells)"
