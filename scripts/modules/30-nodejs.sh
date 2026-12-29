#!/bin/bash
# 30-nodejs: nvm under the devbox user + the pinned Node major
# (NODE_MAJOR, default 24 = active LTS). nvm auto-detects the platform:
# official prebuilt binaries cover the common architectures, and it falls
# back to a source build on exotic ones (slower first install, still works).
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if [[ ! "${NVM_VERSION}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] \
  || ! nvm_version_at_least "${NVM_VERSION}" "${NVM_MIN_VERSION}"; then
  die "NVM_VERSION must be a full release tag at least v${NVM_MIN_VERSION} (got: ${NVM_VERSION})"
fi

installed_nvm_version() {
  run_as_developer 'source "$HOME/.nvm/nvm.sh" >/dev/null 2>&1 && nvm --version'
}

# su - loads the developer's profile, whose exports must not select another
# installer source/release or trigger NODE_VERSION's automatic Node install.
# Parent shell options also do not cross su, so enable pipefail in the child.
install_nvm() {
  run_as_developer "env -i HOME=\"\$HOME\" PATH=\"\$PATH\" SHELL=/bin/bash NVM_DIR=\"\$HOME/.nvm\" NVM_INSTALL_VERSION=\"${NVM_VERSION}\" bash -c 'set -o pipefail; curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh | bash'"
}

CURRENT_NVM_VERSION=""
if run_as_developer '[ -s "$HOME/.nvm/nvm.sh" ]'; then
  if ! CURRENT_NVM_VERSION="$(installed_nvm_version)"; then
    die "could not determine the installed nvm version for ${DEVBOX_USER}"
  fi
fi

if [ -z "$CURRENT_NVM_VERSION" ]; then
  log "installing nvm ${NVM_VERSION} for ${DEVBOX_USER}"
  install_nvm
elif ! nvm_version_at_least "$CURRENT_NVM_VERSION" "$NVM_VERSION"; then
  log "upgrading nvm ${CURRENT_NVM_VERSION} to ${NVM_VERSION} for ${DEVBOX_USER}"
  install_nvm
else
  log "nvm ${CURRENT_NVM_VERSION} already installed for ${DEVBOX_USER}"
fi

# Never invoke nvm install with an old or unverified nvm: CVE-2026-150603 can
# replace a Node archive after its checksum has passed.
if ! CURRENT_NVM_VERSION="$(installed_nvm_version)"; then
  die "could not verify the installed nvm version for ${DEVBOX_USER}"
fi
if ! nvm_version_at_least "$CURRENT_NVM_VERSION" "$NVM_MIN_VERSION"; then
  die "nvm v${NVM_MIN_VERSION} or later is required (found: ${CURRENT_NVM_VERSION:-unknown})"
fi
if ! nvm_version_at_least "$CURRENT_NVM_VERSION" "$NVM_VERSION"; then
  die "nvm installation did not converge to ${NVM_VERSION} (found: ${CURRENT_NVM_VERSION:-unknown})"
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
