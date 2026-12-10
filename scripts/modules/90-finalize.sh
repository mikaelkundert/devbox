#!/bin/bash
# 90-finalize: automatic security updates, MOTD reminder, state marker,
# final version report, apt cleanup.
. "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

require_root

if ! skip_in_test; then
  apt_install unattended-upgrades
  printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades
  log "unattended-upgrades enabled (security patches only)"
fi

# MOTD reminder: this box is disposable.
cat > /etc/update-motd.d/99-devbox <<'EOF'
#!/bin/sh
[ -r /var/lib/devbox-setup/state ] && . /var/lib/devbox-setup/state 2>/dev/null
printf '\n devbox: ephemeral by design — push your work, then destroy this server.\n'
[ -n "${converged_utc:-}" ] && printf ' converged: %s\n' "$converged_utc"
EOF
chmod +x /etc/update-motd.d/99-devbox

# Install day-2 utilities into /usr/local/bin.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [ -d "${REPO_ROOT}/bin" ]; then
  install -m 0755 "${REPO_ROOT}"/bin/devbox-* /usr/local/bin/
  # Enumerate from the glob so the log stays truthful as utilities are added.
  UTILITIES="$(basename -a "${REPO_ROOT}"/bin/devbox-* | paste -sd, -)"
  log "installed devbox utilities to /usr/local/bin (${UTILITIES})"
fi

SUMMARY="$(run_as_developer 'echo "node=$(node -v 2>/dev/null || echo n/a) npm=$(npm -v 2>/dev/null || echo n/a) rustc=$(rustc --version 2>/dev/null || echo n/a) cargo=$(cargo --version 2>/dev/null || echo n/a) opencode=$(opencode --version 2>/dev/null || echo n/a)"')"

write_state "$SUMMARY"
log "state written to ${DEVBOX_STATE_DIR}/state"
log "versions: docker=$(docker --version 2>/dev/null || echo n/a); ${SUMMARY}"

apt-get -y autoremove >/dev/null 2>&1 || true
log "devbox is ready — ssh as root, then: su - developer"
