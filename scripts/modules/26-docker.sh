#!/bin/bash
# 26-docker: Docker CE from the official apt repository, on any architecture
# (the repo line carries $(dpkg --print-architecture)). The devbox user is
# granted rootful daemon access through `docker` — intentionally trusted as
# admin of this single-user scratch box; see the README's Docker privilege model.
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

# Dead-daemon check: `docker --version` prints fine without dockerd and the
# `systemctl … || true` above swallows activation failure, so a broken
# install would otherwise converge "successfully" — most commonly an LXC
# container missing security.nesting. Retry briefly first: dockerd can need
# a moment after enable --now.
DOCKERD_OK=0
for attempt in 1 2 3 4 5; do
  if docker info >/dev/null 2>&1; then DOCKERD_OK=1; break; fi
  log "waiting for dockerd to respond (${attempt}/5)…"
  sleep 3
done
if [ "$DOCKERD_OK" -ne 1 ]; then
  if in_container; then
    die "dockerd unreachable — LXC/LXD containers must nest: lxc config set <name> security.nesting true && lxc restart <name>"
  fi
  die "dockerd unreachable — check: systemctl status docker"
fi

log "docker ready: $(docker --version 2>/dev/null || echo n/a)"
