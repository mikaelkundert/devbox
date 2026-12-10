#!/bin/bash
# devbox-setup bootstrap.
#
# Fetched by cloud-init through the `#include` directive in
# cloud-init/user-data.txt. cloud-init runs it as root on first boot; it
# installs git, clones this repository and hands over to scripts/install.sh.
#
# Before publishing, run `bin/set-repo OWNER/REPO [branch]` to bake in your
# repository URL — this script fails loudly while the placeholder is in place.
#
# Re-runnable: safe to execute again at any time on an existing box.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

REPO_URL="https://github.com/mikaelkundert/devbox.git"
REPO_REF="main"
DEST="/opt/devbox-setup"

log()  { printf '[bootstrap] %s\n' "$*"; }
fail() { printf '[bootstrap] ERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || fail "must run as root"

if [[ "$REPO_URL" == *"OWNER/REPO"* ]]; then
  fail "repository URL is still the placeholder — run bin/set-repo OWNER/REPO [branch], commit & push, then recreate the server"
fi

log "apt: update + upgrade + autoremove…"
apt-get update -y
apt-get upgrade -y
apt-get autoremove -y

log "installing prerequisites (git, ca-certificates)…"
apt-get install -y --no-install-recommends git ca-certificates

log "cloning ${REPO_URL} (ref: ${REPO_REF})…"
rm -rf "$DEST"
git clone --depth 1 --branch "$REPO_REF" "$REPO_URL" "$DEST"

log "handing over to scripts/install.sh (full log: /var/log/devbox-setup.log)"
exec bash "$DEST/scripts/install.sh"
