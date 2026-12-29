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

# The banner must also reach `lxc exec devbox -- bash` — the LXC "login".
# That path spawns bash without touching PAM, so pam_motd (the MOTD above)
# never runs. Interactive non-login shells — exactly what lxc exec gives —
# source /etc/bash.bashrc right before ~/.bashrc, so hook the banner in
# there for every user (lxc exec lands as the host caller's uid: root or
# developer). Why /etc/bash.bashrc and not ~/.bashrc: devbox-restore
# overwrites $HOME, dragging user-file hooks away with it. Appending to a
# stock conffile is safe: unattended-upgrades runs dpkg with force-confold,
# so bash package upgrades keep the local file. Non-interactive shells
# never source this file, so scripted `lxc exec -- bash -c '…'` output
# stays clean. Interactive LOGIN shells — `su - developer`, the other
# PAM-less shell — are served by the /etc/profile.d hook installed below.
if ! grep -qs "devbox banner hook (devbox-setup)" /etc/bash.bashrc; then
  cat >> /etc/bash.bashrc <<'EOF'

# devbox banner hook (devbox-setup) — `lxc exec` has no PAM, so pam_motd
# never shows the banner there; bash sources this file for the interactive
# non-login shells lxc exec spawns. The guards keep it from double-printing
# where the banner already ran (login shell = pam_motd; SSH_TTY = inside an
# SSH session; DEVBOX_BANNER_SHOWN = nested shell; screen/tmux = panes).
# DEVBOX_BANNER_IN_SHELL=0 disables the hook; see scripts/modules/90-finalize.
if [ "${DEVBOX_BANNER_IN_SHELL:-1}" = 1 ] \
   && [ -x /usr/local/bin/devbox-banner ] \
   && ! shopt -q login_shell \
   && [ -z "${SSH_TTY:-}" ] \
   && [ -z "${DEVBOX_BANNER_SHOWN:-}" ] \
   && case "${TERM:-}" in screen*|tmux*) false;; *) true;; esac; then
  export DEVBOX_BANNER_SHOWN=1
  /usr/local/bin/devbox-banner
fi
# end devbox banner hook (devbox-setup)
EOF
  log "banner hook appended to /etc/bash.bashrc (shows under lxc exec)"
fi

# The login-shell half of the same job: `su - developer` — becoming the
# developer after an SSH root login, or `lxc exec devbox -- su -
# developer` — starts an interactive LOGIN shell. su's PAM stack has no
# pam_motd, and login shells never source /etc/bash.bashrc, so neither
# hook above reaches it. /etc/profile sources /etc/profile.d/*.sh for
# exactly those shells. Why a system file and not ~/.profile: devbox-
# restore overwrites $HOME, dragging user-file hooks away with it (the
# same reason the lxc hook lives in /etc/bash.bashrc). Why the parent-
# process check: ssh, console `login` and `remote` PAM logins also source
# /etc/profile, and pam_motd has already shown the banner there — firing
# only when `su` is the parent keeps those logins from double-printing.
# The interactive guard keeps scripted `su - developer -c …` / `bash -lc
# …` output clean — every module's run_as_developer depends on that.
# Plain overwrite, like /etc/update-motd.d/99-devbox above: converges old
# boxes and re-arms edited files. POSIX syntax: sh login shells source
# /etc/profile too.
mkdir -p /etc/profile.d
cat > /etc/profile.d/devbox-banner.sh <<'EOF'
# devbox banner hook (devbox-setup) — /etc/profile runs this for interactive
# login shells, but only the ones started by `su` (the runbooks'
# `su - developer`) print: every PAM-served login (ssh, console) already got
# the banner from pam_motd, and other parents (sshd, login, bash) are those.
# `su -` resets the environment, so DEVBOX_BANNER_IN_SHELL must come from
# /etc/environment (su's pam_env loads it) or `su -w DEVBOX_BANNER_IN_SHELL
# - <user>`. DEVBOX_BANNER_SHOWN is exported once shown so nested shells
# stay silent. See scripts/modules/90-finalize.
if [ "${DEVBOX_BANNER_IN_SHELL:-1}" = 1 ] \
   && [ -x /usr/local/bin/devbox-banner ] \
   && case $- in *i*) true;; *) false;; esac \
   && [ -z "${DEVBOX_BANNER_SHOWN:-}" ] \
   && case "${TERM:-}" in screen*|tmux*) false;; *) true;; esac \
   && [ "$(cat "/proc/${PPID}/comm" 2>/dev/null)" = su ]; then
  export DEVBOX_BANNER_SHOWN=1
  /usr/local/bin/devbox-banner
fi
# end devbox banner hook (devbox-setup)
EOF
chmod 0755 /etc/profile.d/devbox-banner.sh
log "login-shell banner hook installed (/etc/profile.d/devbox-banner.sh → devbox-banner)"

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
