#!/bin/bash
# 15-swap: small devboxes (2-4 GiB RAM) OOM during rust builds without swap.
# Creates ${SWAP_SIZE} at /swapfile, persists it in fstab, tunes swappiness.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if skip_in_test; then log "test mode — skipping swapfile"; exit 0; fi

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
