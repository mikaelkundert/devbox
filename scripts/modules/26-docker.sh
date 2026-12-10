#!/bin/bash
# 26-docker: Docker CE from the official apt repository, on any architecture
# (the repo line carries $(dpkg --print-architecture)). The devbox user is
# added to the `docker` group — single-user scratch box, no sudo by design.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if skip_in_test; then log "test mode — skipping docker"; exit 0; fi

if command -v docker >/dev/null 2>&1; then
  log "docker already installed ($(docker --version))"
else
  ARCH="$(dpkg --print-architecture)"
  CODENAME="$(os_field VERSION_CODENAME)"
  apt_update
  apt_install ca-certificates curl gnupg

  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc

  # Prefer the exact codename channel; fall back to the previous LTS channel
  # when a brand-new Ubuntu release is not published on docker.com yet.
  CHANNEL="$CODENAME"
  if ! curl -fsSI "https://download.docker.com/linux/ubuntu/dists/${CODENAME}/Release" >/dev/null 2>&1; then
    CHANNEL="noble"
    log "no docker.com channel for '${CODENAME}' yet — using the '${CHANNEL}' channel"
  fi
  printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu %s stable\n' \
    "$ARCH" "$CHANNEL" > /etc/apt/sources.list.d/docker.list

  apt_update
  apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi

systemctl enable --now docker >/dev/null 2>&1 || true

if ! id -nG "$DEVBOX_USER" | grep -qw docker; then
  usermod -aG docker "$DEVBOX_USER"
  log "added ${DEVBOX_USER} to the docker group (takes effect on next login)"
fi

log "docker ready: $(docker --version 2>/dev/null || echo n/a)"
