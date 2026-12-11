#!/bin/bash
# 40-rust: rustup (stable toolchain) under the devbox user.
# rustup auto-detects the host triple; the default profile includes rustfmt
# and clippy. Installs into ~/.rustup + ~/.cargo with PATH hooks in the
# user's shell profile (added by rustup itself).
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if run_as_developer 'command -v rustup >/dev/null 2>&1'; then
  log "rustup already installed for ${DEVBOX_USER}"
else
  log "installing rustup (stable) for ${DEVBOX_USER} — downloads ~200-400 MiB"
  run_as_developer "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile default --default-toolchain stable"
fi

# Belt and braces: rustup usually hooks ~/.profile itself, but nothing here
# should depend on an installer's choice of files — Ubuntu's stock ~/.bashrc
# returns early in non-interactive shells, so scripted login shells
# (`su - developer -c`, devbox-banner/devbox-info) only load hooks that
# live in ~/.profile (sourced in full by every login shell).
PROFILE_FILE="$(developer_home)/.profile"
if ! grep -qs '\.cargo/env' "$PROFILE_FILE"; then
  {
    printf '\n# cargo — mirror of the ~/.bashrc hook for non-interactive login shells\n'
    printf '[ -s "$HOME/.cargo/env" ] && \\. "$HOME/.cargo/env"\n'
  } >> "$PROFILE_FILE"
  chown "$DEVBOX_USER:$DEVBOX_USER" "$PROFILE_FILE"
  log "appended cargo env hook to ${PROFILE_FILE}"
fi

run_as_developer 'rustc --version && cargo --version'
log "rust toolchain ready for ${DEVBOX_USER}"
