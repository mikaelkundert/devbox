#!/bin/bash
# 00-preflight: validate the environment and record facts.
#
# Architecture-agnostic by design: any CPU architecture supported by the
# upstream installers (apt, nvm, rustup, opencode, docker) works. The
# architecture is logged, never rejected.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

OS_ID="$(os_field ID)"
OS_VERSION="$(os_field VERSION_ID)"
OS_FORCE="${DEVBOX_FORCE_OS:-0}"

log "arch: $(uname -m) (dpkg: $(dpkg --print-architecture)) — any architecture is supported"
log "os:   ${OS_ID} ${OS_VERSION}"

if [ "$OS_ID" != "ubuntu" ] && [ "$OS_FORCE" != "1" ]; then
  die "unsupported OS '${OS_ID}' — this setup targets Ubuntu LTS (set DEVBOX_FORCE_OS=1 to try anyway)"
fi
case "$OS_VERSION" in
  24.04|26.04) ;; # supported Ubuntu LTS cloud images
  *)
    [ "$OS_FORCE" = "1" ] || die "unsupported Ubuntu '${OS_VERSION}' — supported: 24.04, 26.04 (set DEVBOX_FORCE_OS=1 to try anyway)"
    ;;
esac

FREE_MB="$(df -Pm / | awk 'NR==2 {print $4}')"
log "disk: ${FREE_MB} MiB free on /"
[ "$FREE_MB" -ge 6144 ] || die "less than 6 GiB free on / — toolchains need room (node+rust+opencode ≈ 2-3 GiB)"

log "preflight OK"
