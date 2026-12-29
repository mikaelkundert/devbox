#!/bin/bash
# 40-rust: pinned, verified rustup-init plus the stable toolchain under the
# devbox user. Installs into ~/.rustup + ~/.cargo with PATH hooks in the
# user's shell profile (added by rustup itself).
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if run_as_developer 'command -v rustup >/dev/null 2>&1'; then
  log "rustup already installed for ${DEVBOX_USER}"
else
  [[ "$RUSTUP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
    || die "RUSTUP_VERSION must be a full release (got: ${RUSTUP_VERSION})"

  TARGET="${RUSTUP_TARGET:-}"
  if [ -z "$TARGET" ]; then
    TARGET="$(detect_rustup_target)" \
      || die "could not map this architecture to a Rustup target; set RUSTUP_TARGET and RUSTUP_INIT_SHA256 to reviewed values"
  fi
  [[ "$TARGET" =~ ^[a-z0-9_.-]+$ ]] || die "invalid RUSTUP_TARGET: ${TARGET}"

  if [ -n "${RUSTUP_INIT_SHA256:-}" ]; then
    EXPECTED="$RUSTUP_INIT_SHA256"
  else
    EXPECTED="$(integrity_expected "rustup/${RUSTUP_VERSION}/${TARGET}/rustup-init")" \
      || die "no reviewed rustup-init hash for ${RUSTUP_VERSION}/${TARGET}; set RUSTUP_INIT_SHA256 after independent review"
  fi
  [[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]] || die "invalid rustup-init SHA-256"

  WORK_DIR="$(integrity_temp_dir)" || die "could not create download workspace"
  trap 'rm -rf "$WORK_DIR"' EXIT
  URL="https://static.rust-lang.org/rustup/archive/${RUSTUP_VERSION}/${TARGET}/rustup-init"

  log "downloading pinned rustup ${RUSTUP_VERSION} for ${TARGET}"
  download_file "$URL" "$WORK_DIR/download/rustup-init" \
    || die "rustup-init download failed"
  # Root handles every source path in root-only directories. Only the verified
  # executable is exposed, through a root-owned traverse-only public directory.
  install -m 0600 "$WORK_DIR/download/rustup-init" "$WORK_DIR/verified/rustup-init"
  verify_sha256 "$WORK_DIR/verified/rustup-init" "$EXPECTED" \
    || die "rustup-init checksum mismatch; refusing to execute it"
  install -m 0555 "$WORK_DIR/verified/rustup-init" "$WORK_DIR/public/rustup-init"
  verify_sha256 "$WORK_DIR/public/rustup-init" "$EXPECTED" \
    || die "staged rustup-init checksum mismatch; refusing to execute it"

  printf -v INSTALLER_Q '%q' "$WORK_DIR/public/rustup-init"
  log "executing verified rustup-init; installing the stable toolchain"
  run_as_developer "$INSTALLER_Q -y --profile default --default-toolchain stable" \
    || die "verified rustup-init failed"
fi

# Belt and braces: rustup usually hooks ~/.profile itself, but nothing here
# should depend on an installer's choice of files — Ubuntu's stock ~/.bashrc
# returns early in non-interactive shells, so scripted login shells
# (`su - developer -c`, devbox-banner/devbox-info) only load hooks that
# live in ~/.profile (sourced in full by every login shell).
PROFILE_FILE="$(developer_home)/.profile"
CARGO_HOOK=$'\n# cargo — mirror of the ~/.bashrc hook for non-interactive login shells\n[ -s "$HOME/.cargo/env" ] && \\. "$HOME/.cargo/env"'
if ensure_developer_hook "$PROFILE_FILE" '\.cargo/env' "$CARGO_HOOK"; then
  log "cargo env hook converged in ${PROFILE_FILE}"
else
  die "could not update ${PROFILE_FILE} as ${DEVBOX_USER}"
fi

run_as_developer 'rustc --version && cargo --version'
log "rust toolchain ready for ${DEVBOX_USER}"
