#!/bin/bash
# 10-base-packages: compilers and everyday CLI tooling.
# apt selects the right packages for the host architecture automatically.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

apt_update
apt_install \
  ca-certificates \
  curl \
  wget \
  git \
  build-essential \
  pkg-config \
  libssl-dev \
  jq \
  ripgrep \
  fd-find \
  fzf \
  tmux \
  htop \
  unzip \
  zip \
  xz-utils \
  man-db \
  ufw

# Debian/Ubuntu ships the fd binary as fdfind; expose the conventional name.
if command -v fdfind >/dev/null 2>&1 && [ ! -e /usr/local/bin/fd ]; then
  ln -s "$(command -v fdfind)" /usr/local/bin/fd
  log "symlinked fdfind → /usr/local/bin/fd"
fi

log "base packages installed"
