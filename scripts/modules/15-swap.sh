#!/bin/bash
# 15-swap: small devboxes (2-4 GiB RAM) OOM during rust builds without swap.
# Creates ${SWAP_SIZE} at /swapfile, persists it in fstab, tunes swappiness.
# VMs only — containers share their host's swap table and self-skip below.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if skip_in_test; then log "test mode — skipping swapfile"; exit 0; fi

# Swap is host-kernel-global state: swapon needs CAP_SYS_ADMIN in the
# initial user namespace, so no container (lxc, docker, …) can activate its
# own swapfile — and never needs to, containers already swap via the host
# kernel.
if in_container; then
  log "container detected — swap is host-managed, skipping"
  # A run that predates this guard may have died at swapon and left an
  # inert /swapfile behind (swapon runs before the fstab append, so no
  # fstab stub can exist). Unconditional rm is safe here: a container can
  # never swapon, so its rootfs /swapfile cannot be active — even a host
  # swap mounted under the same name is a different inode on a different
  # rootfs (/proc/swaps shows the host's swap table, names and all).
  if [ -f /swapfile ]; then
    rm -f /swapfile
    log "removed inert /swapfile left by an earlier run"
  fi
  exit 0
fi

# 0 (or "none") is the explicit off-switch: big-RAM VMs, or operators who
# assert the host already provides swap. Guarded before the size math below,
# which cannot parse a bare 0.
if [ "${SWAP_SIZE%[gG]}" = "0" ] || [ "$SWAP_SIZE" = "none" ]; then
  log "SWAP_SIZE=${SWAP_SIZE} — swapfile disabled by configuration"
  # Converge never damages: an already-active swapfile stays running.
  if swapon --show=NAME --noheadings 2>/dev/null | grep -qx '/swapfile'; then
    log "/swapfile is still active — left untouched (converge never disables)"
  fi
  exit 0
fi

if swapon --show=NAME --noheadings 2>/dev/null | grep -qx '/swapfile'; then
  log "/swapfile already active"
  exit 0
fi

SWAP_MB=$(( ${SWAP_SIZE%[gG]} * 1024 ))
log "creating ${SWAP_SIZE} swapfile at /swapfile"
fallocate -l "$SWAP_SIZE" /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count="$SWAP_MB" status=none
chmod 600 /swapfile
mkswap -f /swapfile >/dev/null
swapon /swapfile

if ! grep -qs '^/swapfile' /etc/fstab; then
  printf '/swapfile none swap sw 0 0\n' >> /etc/fstab
fi

printf 'vm.swappiness=10\n' > /etc/sysctl.d/99-devbox-swap.conf
sysctl -q -w vm.swappiness=10 >/dev/null

log "swap active: $(swapon --show --noheadings | head -n1)"
