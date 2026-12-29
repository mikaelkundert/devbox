#!/bin/bash
# 50-opencode: pinned OpenCode under the devbox user. The immutable release's
# SHA256SUMS is authenticated first, then the selected archive is verified
# before its single top-level binary is installed into ~/.opencode/bin.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

HOME_DIR="$(developer_home)"
FRESH_INSTALL=0
INSTALLED_VERSION=""

if run_as_developer 'command -v opencode >/dev/null 2>&1'; then
  INSTALLED_VERSION="$(run_as_developer 'opencode --version')" \
    || die "could not read the existing opencode version"
  log "opencode already installed: ${INSTALLED_VERSION}"
else
  FRESH_INSTALL=1
  [[ "$OPENCODE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
    || die "OPENCODE_VERSION must be a full release (got: ${OPENCODE_VERSION})"

  if [ -n "${OPENCODE_SUMS_SHA256:-}" ]; then
    SUMS_EXPECTED="$OPENCODE_SUMS_SHA256"
  else
    SUMS_EXPECTED="$(integrity_expected "opencode/${OPENCODE_VERSION}/SHA256SUMS")" \
      || die "no reviewed SHA256SUMS hash for OpenCode ${OPENCODE_VERSION}; set OPENCODE_SUMS_SHA256 after independent review"
  fi
  [[ "$SUMS_EXPECTED" =~ ^[0-9a-f]{64}$ ]] || die "invalid OpenCode SHA256SUMS SHA-256"

  WORK_DIR="$(integrity_temp_dir)" || die "could not create download workspace"
  trap 'rm -rf "$WORK_DIR"' EXIT
  RELEASE_URL="https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}"

  log "downloading OpenCode ${OPENCODE_VERSION} release checksums"
  download_file "${RELEASE_URL}/SHA256SUMS" "$WORK_DIR/download/SHA256SUMS" \
    || die "OpenCode SHA256SUMS download failed"
  install -m 0600 "$WORK_DIR/download/SHA256SUMS" "$WORK_DIR/verified/SHA256SUMS"
  verify_sha256 "$WORK_DIR/verified/SHA256SUMS" "$SUMS_EXPECTED" \
    || die "OpenCode SHA256SUMS checksum mismatch; refusing to trust the release"

  ARCHIVE="${OPENCODE_ARCHIVE:-}"
  if [ -z "$ARCHIVE" ]; then
    ARCHIVE="$(detect_opencode_archive)" \
      || die "could not select an OpenCode archive for this architecture; set OPENCODE_ARCHIVE to a reviewed release asset"
  fi
  [[ "$ARCHIVE" =~ ^opencode-linux-[A-Za-z0-9_.-]+\.tar\.gz$ ]] \
    || die "invalid OPENCODE_ARCHIVE: ${ARCHIVE}"
  ARCHIVE_EXPECTED="$(awk -v file="$ARCHIVE" '$2 == file {print $1}' "$WORK_DIR/verified/SHA256SUMS")"
  [[ "$ARCHIVE_EXPECTED" =~ ^[0-9a-f]{64}$ ]] \
    || die "authenticated SHA256SUMS does not contain exactly one entry for ${ARCHIVE}"

  log "downloading ${ARCHIVE}"
  download_file "${RELEASE_URL}/${ARCHIVE}" "$WORK_DIR/download/opencode.tar.gz" \
    || die "OpenCode archive download failed"
  install -m 0600 "$WORK_DIR/download/opencode.tar.gz" "$WORK_DIR/verified/opencode.tar.gz"
  verify_sha256 "$WORK_DIR/verified/opencode.tar.gz" "$ARCHIVE_EXPECTED" \
    || die "OpenCode archive checksum mismatch; refusing to extract it"

  # The reviewed 2.x Linux archives contain exactly one top-level binary.
  # Checking the listing before extraction also rejects links and traversal.
  ARCHIVE_LISTING="$(tar -tzf "$WORK_DIR/verified/opencode.tar.gz")" \
    || die "could not list the verified OpenCode archive"
  [ "$ARCHIVE_LISTING" = "opencode" ] \
    || die "unexpected OpenCode archive contents; refusing extraction"
  tar -xzf "$WORK_DIR/verified/opencode.tar.gz" \
    -C "$WORK_DIR/extract" --no-same-owner --no-same-permissions opencode
  [ -f "$WORK_DIR/extract/opencode" ] && [ ! -L "$WORK_DIR/extract/opencode" ] \
    || die "verified OpenCode archive did not contain a regular opencode binary"

  BINARY_EXPECTED="$(sha256sum < "$WORK_DIR/extract/opencode")" \
    || die "could not hash the extracted OpenCode binary"
  BINARY_EXPECTED="${BINARY_EXPECTED%% *}"
  install -m 0555 "$WORK_DIR/extract/opencode" "$WORK_DIR/public/opencode"
  verify_sha256 "$WORK_DIR/public/opencode" "$BINARY_EXPECTED" \
    || die "staged OpenCode binary checksum mismatch"

  # Validate the root-owned verified executable before touching the home.
  printf -v STAGED_Q '%q' "$WORK_DIR/public/opencode"
  STAGED_VERSION="$(run_as_developer "$STAGED_Q --version")" \
    || die "verified OpenCode binary could not be executed"
  [[ "$STAGED_VERSION" == *"${OPENCODE_VERSION}"* ]] \
    || die "verified OpenCode binary version mismatch: expected ${OPENCODE_VERSION}, got ${STAGED_VERSION}"

  # Only developer writes into developer's home. Root never copies from or to
  # a developer-writable artifact path, avoiding symlink/TOCTOU confused deputies.
  printf -v PUBLIC_Q '%q' "$WORK_DIR/public/opencode"
  printf -v BIN_DIR_Q '%q' "${HOME_DIR}/.opencode/bin"
  printf -v NEW_Q '%q' "${HOME_DIR}/.opencode/bin/.opencode.new"
  printf -v FINAL_Q '%q' "${HOME_DIR}/.opencode/bin/opencode"
  run_as_developer "/usr/bin/mkdir -p $BIN_DIR_Q && /usr/bin/install -m 0755 $PUBLIC_Q $NEW_Q" \
    || die "could not stage the verified OpenCode binary as ${DEVBOX_USER}"

  # Validate the temporary file before the final rename. Postchecks run as
  # developer so root never follows a home-directory symlink. Failures remove
  # only the temporary file; no wrong binary can reach the final path.
  if ! INSTALLED_HASH="$(run_as_developer "/usr/bin/sha256sum < $NEW_Q")"; then
    run_as_developer "/usr/bin/rm -f $NEW_Q" || true
    die "could not hash the staged OpenCode binary"
  fi
  INSTALLED_HASH="${INSTALLED_HASH%% *}"
  if [ "$INSTALLED_HASH" != "$BINARY_EXPECTED" ]; then
    run_as_developer "/usr/bin/rm -f $NEW_Q" || true
    die "staged OpenCode binary checksum mismatch"
  fi
  if ! INSTALLED_VERSION="$(run_as_developer "$NEW_Q --version")"; then
    run_as_developer "/usr/bin/rm -f $NEW_Q" || true
    die "staged OpenCode binary could not be executed"
  fi
  if [[ "$INSTALLED_VERSION" != *"${OPENCODE_VERSION}"* ]]; then
    run_as_developer "/usr/bin/rm -f $NEW_Q" || true
    die "staged OpenCode version mismatch: expected ${OPENCODE_VERSION}, got ${INSTALLED_VERSION}"
  fi
  if ! run_as_developer "/usr/bin/mv -f $NEW_Q $FINAL_Q"; then
    run_as_developer "/usr/bin/rm -f $NEW_Q" || true
    die "could not move the verified OpenCode binary into place"
  fi
fi

# Belt and braces: guarantee the PATH line exists in BOTH hook files
# (idempotent). Ubuntu's stock ~/.bashrc returns early in non-interactive
# shells and the installer puts its line at the bottom — so scripted login
# shells (`su - developer -c`, devbox-banner/devbox-info, the check below)
# only see the ~/.profile copy, which every login shell sources in full.
printf -v OPENCODE_HOOK '\n# opencode\nexport PATH="%s/.opencode/bin:$PATH"' "$HOME_DIR"
for RCFILE in "${HOME_DIR}/.bashrc" "${HOME_DIR}/.profile"; do
  if ensure_developer_hook "$RCFILE" '\.opencode/bin' "$OPENCODE_HOOK"; then
    log "opencode PATH hook converged in ${RCFILE}"
  else
    die "could not update ${RCFILE} as ${DEVBOX_USER}"
  fi
done

printf '%s\n' "$INSTALLED_VERSION"
log "opencode ready for ${DEVBOX_USER} — first-run auth inside a session: opencode auth login"
