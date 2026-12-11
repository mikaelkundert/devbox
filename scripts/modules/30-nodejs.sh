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

# Ubuntu's stock ~/.bashrc returns early in non-interactive shells, and the
# nvm installer appends its loader to the bottom of that file — so scripted
# login shells (`su - developer -c`, devbox-banner/devbox-info, and the
# verification below) never reach it. ~/.profile is sourced in full by
# every login shell, so mirror the hook there too (idempotent).
PROFILE_FILE="$(developer_home)/.profile"
if ! grep -qs "NVM_DIR" "$PROFILE_FILE"; then
  {
    printf '\n# nvm — mirror of the ~/.bashrc hook for non-interactive login shells\n'
    printf 'export NVM_DIR="$HOME/.nvm"\n'
    printf '[ -s "$NVM_DIR/nvm.sh" ] && \\. "$NVM_DIR/nvm.sh"\n'
  } >> "$PROFILE_FILE"
  chown "$DEVBOX_USER:$DEVBOX_USER" "$PROFILE_FILE"
  log "appended nvm hook to ${PROFILE_FILE}"
fi

run_as_developer "node -v && npm -v"
log "node ${NODE_MAJOR} ready for ${DEVBOX_USER} (user-scoped: available in login shells)"
