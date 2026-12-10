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

run_as_developer 'rustc --version && cargo --version'
log "rust toolchain ready for ${DEVBOX_USER}"
