#!/bin/bash
# 05-timezone: set the system timezone (default Europe/Helsinki).
#
# Pure rootfs state, not host-kernel-global like swap/firewall, so this runs
# unchanged on VMs, inside real LXC containers and in the docker test sandbox.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

# Fail fast on a typo'd knob BEFORE touching anything: `ln -sf` would happily
# leave /etc/localtime dangling and break every date(1) on the box.
if [ ! -e "/usr/share/zoneinfo/${DEVBOX_TIMEZONE}" ]; then
  # Not a given: the ubuntu:26.04 docker image ships WITHOUT tzdata (the
  # container test exercises exactly this path), and cloud images vary.
  # Installing on demand keeps the module self-sufficient; boxes that
  # already carry tzdata skip straight past apt, so a re-run stays a no-op.
  apt_update
  apt_install tzdata
  [ -e "/usr/share/zoneinfo/${DEVBOX_TIMEZONE}" ] \
    || die "unknown timezone '${DEVBOX_TIMEZONE}' — no such zone in tzdata"
fi

if [ -d /run/systemd/system ]; then
  # systemd runs as PID 1 (Hetzner/UpCloud VMs, real LXC containers):
  # timedatectl is the canonical setter — it persists the zone AND notifies
  # the running system.
  CURRENT="$(timedatectl show -p Timezone --value 2>/dev/null || true)"
  if [ "$CURRENT" = "$DEVBOX_TIMEZONE" ]; then
    log "timezone already ${DEVBOX_TIMEZONE} — nothing to do"
    exit 0
  fi
  timedatectl set-timezone "$DEVBOX_TIMEZONE"
else
  # No systemd PID 1 (the docker test sandbox): there is no timedated to
  # talk to, so apply the exact two writes timedatectl would make. Setting
  # the timezone in a container is legitimate: /etc/localtime belongs to the
  # container's own rootfs, unlike swap or netfilter which are host-owned.
  if [ "$(readlink /etc/localtime 2>/dev/null)" = "/usr/share/zoneinfo/${DEVBOX_TIMEZONE}" ] \
     && [ "$(cat /etc/timezone 2>/dev/null)" = "$DEVBOX_TIMEZONE" ]; then
    log "timezone already ${DEVBOX_TIMEZONE} — nothing to do"
    exit 0
  fi
  # -n: treat destination /etc/localtime as a plain file even when it is a
  # symlink — otherwise a destination pointing into a zoneinfo directory
  # would make ln place the new link inside that directory.
  ln -snf "/usr/share/zoneinfo/${DEVBOX_TIMEZONE}" /etc/localtime
  printf '%s\n' "$DEVBOX_TIMEZONE" > /etc/timezone
fi

log "timezone set: ${DEVBOX_TIMEZONE} ($(date '+%H:%M %Z') local)"
