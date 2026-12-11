#!/bin/bash
# 50-opencode: the opencode AI coding agent, installed by its official
# installer (platform/arch-adaptive) under the devbox user:
# ~/.opencode/bin/opencode plus PATH lines in ~/.bashrc and ~/.profile.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

HOME_DIR="$(developer_home)"

if run_as_developer 'command -v opencode >/dev/null 2>&1'; then
  log "opencode already installed: $(run_as_developer 'opencode --version')"
else
  log "installing opencode for ${DEVBOX_USER}"
  run_as_developer "curl -fsSL https://opencode.ai/install | bash"
fi

# Belt and braces: guarantee the PATH line exists in BOTH hook files
# (idempotent). Ubuntu's stock ~/.bashrc returns early in non-interactive
# shells and the installer puts its line at the bottom — so scripted login
# shells (`su - developer -c`, devbox-banner/devbox-info, the check below)
# only see the ~/.profile copy, which every login shell sources in full.
for RCFILE in "${HOME_DIR}/.bashrc" "${HOME_DIR}/.profile"; do
  if ! grep -qs "\.opencode/bin" "$RCFILE"; then
    printf '\n# opencode\nexport PATH="%s/.opencode/bin:$PATH"\n' "$HOME_DIR" >> "$RCFILE"
    chown "$DEVBOX_USER:$DEVBOX_USER" "$RCFILE"
    log "appended opencode PATH line to ${RCFILE}"
  fi
done

run_as_developer 'opencode --version'
log "opencode ready for ${DEVBOX_USER} — first-run auth inside a session: opencode auth login"
