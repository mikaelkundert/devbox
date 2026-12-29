#!/bin/bash
# Shared helpers and tuning knobs for devbox-setup modules.
# Sourced by scripts/install.sh and by every module in scripts/modules/.
set -euo pipefail

# ── Tuning knobs (overridable via environment) ──────────────────────────────
DEVBOX_USER="${DEVBOX_USER:-developer}"   # the non-root work account
DEVBOX_TEST_MODE="${DEVBOX_TEST_MODE:-0}" # 1 = container-friendly: skip swap/ufw/docker
NVM_VERSION="${NVM_VERSION:-v0.42.0}"     # https://github.com/nvm-sh/nvm releases
NODE_MAJOR="${NODE_MAJOR:-24}"            # Node.js major (24 = active LTS as of 2026-12)
SWAP_SIZE="${SWAP_SIZE:-4G}"              # swapfile size, e.g. 2G / 4G; 0/none = disable
# (assignment too long for the aligned comment column above)
DEVBOX_TIMEZONE="${DEVBOX_TIMEZONE:-Europe/Helsinki}"  # IANA zone name, set by 05-timezone

# Security floor, deliberately not overridable: CVE-2026-150603 affects nvm
# 0.2.0 through 0.41.0. Older NVM_VERSION overrides are rejected by 30-nodejs.
NVM_MIN_VERSION="0.42.0"
RUSTUP_VERSION="${RUSTUP_VERSION:-1.29.4}"       # pinned rustup-init release
OPENCODE_VERSION="${OPENCODE_VERSION:-2.7.0}"   # pinned OpenCode release

# ── Well-known paths ────────────────────────────────────────────────────────
DEVBOX_STATE_DIR="/var/lib/devbox-setup"
DEVBOX_LOG="/var/log/devbox-setup.log"

log() { printf '[devbox-setup] %s\n' "$*"; }
die() { printf '[devbox-setup] ERROR: %s\n' "$*" >&2; exit 1; }

# nvm_version_at_least ACTUAL MINIMUM — compare full numeric release versions.
# Invalid versions return false so callers never accidentally accept them.
nvm_version_at_least() {
  local actual="${1#v}" minimum="${2#v}"
  [[ "$actual" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  [[ "$minimum" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  dpkg --compare-versions "$actual" ge "$minimum"
}

require_root() {
  [ "$(id -u)" -eq 0 ] || die "must run as root (ssh as root, or sudo -i)"
}

# os_field VERSION_ID — read a field from /etc/os-release.
os_field() {
  grep "^${1}=" /etc/os-release | head -n1 | cut -d= -f2- | tr -d '"'
}

skip_in_test() {
  [ "$DEVBOX_TEST_MODE" = "1" ]
}

# in_container — true when running inside any container (lxc, docker, …).
# Swap, vm.* sysctls and netfilter are host-kernel-global state: a container
# cannot (and should not) manage them — its host owns swap and the network
# boundary. systemd-detect-virt ships with systemd on every Ubuntu image;
# /.dockerenv covers plain docker where PID 1 carries no tag; the
# /proc/1/environ grep is the dependency-free fallback (LXC and systemd
# containers tag PID 1's environment with container=…).
in_container() {
  systemd-detect-virt --container >/dev/null 2>&1 \
    || [ -e /.dockerenv ] \
    || grep -aq 'container=' /proc/1/environ 2>/dev/null
}

# apt can be briefly locked by unattended-upgrades right after boot; retry.
apt_update() {
  local attempt
  for attempt in 1 2 3; do
    if apt-get update -y; then return 0; fi
    log "apt-get update failed (attempt ${attempt}/3), retrying in 30s…"
    sleep 30
  done
  die "apt-get update kept failing"
}

apt_install() {
  local attempt
  for attempt in 1 2 3; do
    if apt-get install -y --no-install-recommends "$@"; then return 0; fi
    log "apt-get install failed (attempt ${attempt}/3), retrying in 30s…"
    sleep 30
  done
  die "apt-get install kept failing: $*"
}

# Run a command string as the devbox user through a login shell.
#
# `su - … -c` is a NON-interactive login shell: Ubuntu's stock ~/.bashrc
# returns before the bottom-of-file PATH hooks (nvm, cargo, opencode), so
# bare `node`/`cargo`/`opencode` only resolve here thanks to the modules
# mirroring those hooks into ~/.profile — the one init file every login
# shell sources in full.
run_as_developer() {
  su - "$DEVBOX_USER" -c "$1"
}

developer_home() {
  getent passwd "$DEVBOX_USER" | cut -d: -f6
}

# write_state "<summary>" — record convergence facts for MOTD / devbox-info.
#
# The summary arrives from a developer login shell (90-finalize captures
# `node -v` & co. there), so PATH resolution runs through developer-owned
# dotfiles and tool trees: treat every byte as developer-influenced. A raw
# single quote in it would escape the quoted line below, and the banner and
# info utilities used to execute this file as root — so keep only bytes
# real version strings are made of and drop the rest loudly, never silently.
# The other fields project from root-owned sources (date, uname, os-release,
# git in /opt/devbox-setup) and stay inside that byte set by construction.
write_state() {
  local value
  value="$(printf '%s' "$1" | LC_ALL=C tr -cd '[:alnum:] ._+=:/()~@#,-')"
  if [ "$value" != "$1" ]; then
    log "write_state: summary contained unsafe characters — sanitized"
  fi
  mkdir -p "$DEVBOX_STATE_DIR"
  {
    printf 'converged_utc=%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    printf 'arch=%s\n' "$(uname -m)"
    printf 'os=%s %s\n' "$(os_field ID)" "$(os_field VERSION_ID)"
    if command -v git >/dev/null 2>&1; then
      printf 'repo_ref=%s\n' "$(git -C /opt/devbox-setup rev-parse --short HEAD 2>/dev/null || echo n/a)"
    fi
    # value is whitelisted above, so nothing can escape these quotes — and
    # the file stays inert even if something ever sources it again.
    printf "summary='%s'\n" "$value"
  } > "${DEVBOX_STATE_DIR}/state"
}

# Download verification is shared by the Rustup and OpenCode modules. Source
# it last so these helpers can use log/die/run_as_developer above.
. "$(dirname "${BASH_SOURCE[0]}")/integrity.sh"
