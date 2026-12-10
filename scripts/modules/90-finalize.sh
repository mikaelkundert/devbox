#!/bin/bash
# 90-finalize: automatic security updates, login banner, state marker,
# final version report, apt cleanup.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if ! skip_in_test; then
  apt_install unattended-upgrades
  printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades
  log "unattended-upgrades enabled (security patches only)"
fi

# Login banner. Ubuntu's stock MOTD mostly duplicates what the devbox banner
# shows (or is pure marketing), so the noise is silenced — chmod, not delete:
# package upgrades can restore the exec bit, and a re-run converges it back.
# Update counts (90-updates-available) and reboot notices are kept.
for f in 00-header 10-help-text 50-motd-news 50-landscape-sysinfo 91-contract-ua-esm-status; do
  if [ -x "/etc/update-motd.d/$f" ]; then
    chmod 0644 "/etc/update-motd.d/$f"
    log "disabled stock MOTD script: $f"
  fi
done

# The banner logic lives in bin/devbox-banner (installed to /usr/local/bin
# below) so it can also be run on demand. Same motd filename this chain has
# always used — converges old boxes by plain overwrite.
mkdir -p /etc/update-motd.d
cat > /etc/update-motd.d/99-devbox <<'EOF'
#!/bin/sh
# devbox status banner — see bin/devbox-banner in the devbox-setup repo
exec /usr/local/bin/devbox-banner
EOF
chmod 0755 /etc/update-motd.d/99-devbox
log "login banner installed (/etc/update-motd.d/99-devbox → devbox-banner)"

# Install day-2 utilities into /usr/local/bin.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [ -d "${REPO_ROOT}/bin" ]; then
  install -m 0755 "${REPO_ROOT}"/bin/devbox-* /usr/local/bin/
  # Enumerate from the glob so the log stays truthful as utilities are added.
  UTILITIES="$(basename -a "${REPO_ROOT}"/bin/devbox-* | paste -sd, -)"
  log "installed devbox utilities to /usr/local/bin (${UTILITIES})"
fi

# Fail fast on a broken banner: render it once. Missing tools degrade to
# n/a inside devbox-banner (it always exits 0), so this only traps genuine
# script breakage — on every install run, including the container test.
/usr/local/bin/devbox-banner >/dev/null
log "login banner rendered OK (devbox-banner)"

SUMMARY="$(run_as_developer 'echo "node=$(node -v 2>/dev/null || echo n/a) npm=$(npm -v 2>/dev/null || echo n/a) rustc=$(rustc --version 2>/dev/null || echo n/a) cargo=$(cargo --version 2>/dev/null || echo n/a) opencode=$(opencode --version 2>/dev/null || echo n/a)"')"

write_state "$SUMMARY"
log "state written to ${DEVBOX_STATE_DIR}/state"
log "versions: docker=$(docker --version 2>/dev/null || echo n/a); ${SUMMARY}"

apt-get -y autoremove >/dev/null 2>&1 || true
log "devbox is ready — ssh as root, then: su - developer"
