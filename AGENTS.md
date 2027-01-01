# AGENTS.md

Bash-only provisioning repo: a curl/cloud-init chain turns a fresh Ubuntu 26.04
server or container (Hetzner/UpCloud/LXC) into a disposable devbox —
opencode, Node.js (nvm), Rust (rustup), Docker, everyday CLI tooling. All
shell, no build system.

## Non-negotiable rules

1. **Any architecture.** Never assume one arch — apt resolves per-arch
   packages, the Docker repo line carries `$(dpkg --print-architecture)`, and
   nvm/rustup/opencode auto-detect the platform. Architecture is logged in
   preflight. Unlisted artifact targets require explicit reviewed target/hash
   overrides; never respond by skipping integrity verification.
2. **Everything is idempotent.** Detect-then-act (`command -v …`, file checks)
   before doing any work. A re-run must converge to a clean no-op — the
   container test enforces this by running `install.sh` twice.
3. **Strict, fail-fast.** Every script starts with `#!/bin/bash`,
   `set -euo pipefail` and `export DEBIAN_FRONTEND=noninteractive`. The first
   failure aborts the run.
4. **Root installs, developer uses.** Modules run as root; user-scoped tools
   (nvm, rustup, opencode) are installed via `run_as_developer` (a `su -`
   login shell). The `developer` user has no sudo by design.
5. **Boxes are disposable.** No state on a box matters — anything precious
   lives in git remotes and external services. Never add code that assumes a
   long-lived machine.

## Commands

```bash
test/run-in-docker.sh                   # full container test (default ubuntu:26.04, needs Docker)
test/run-backup.sh                     # password-only backup/restore fixtures
test/run-bootstrap.sh                  # bootstrap/manifest tamper fixtures
test/run-integrity.sh                  # Rustup/OpenCode artifact tamper fixtures
test/run-sfdk.sh                       # Sailfish SDK setup/tamper fixtures
shellcheck bin/* install.sh scripts/install.sh scripts/lib/*.sh \
  scripts/modules/*.sh test/*.sh        # not wired up yet — run it if available
bin/set-repo OWNER/REPO [ref]           # refresh bootstrap + README hashes (run from a checkout)
```

The container test runs `install.sh` twice — the second run must pass as a
no-op. It sets `DEVBOX_TEST_MODE=1`, which makes the swap/ufw/docker modules
skip; anything that cannot run in a container must guard itself with
`skip_in_test`. Real containers (docs/lxc.md) need no such knob: swap/ufw
self-skip via `in_container`, and docker runs only under security.nesting
(which the docker module prints on failure). The test also asserts the
written state summary carries real tool versions — a tool only visible to
interactive shells degrades to `n/a` there. And it asserts the login-shell
banner: an interactive `su - developer` (no pam_motd there) prints it once
via /etc/profile.d, while scripted `su - developer -c` stays silent.

## How it fits together

install.sh (self-contained curl/cloud-init script with embedded SHA-256
manifest) → apt git+ca-certificates → clone main into a temporary workspace →
verify the expected file list and hashes under scripts/ and bin/, rejecting
changed/missing/extra/symlinked files → install the verified tree at
/opt/devbox-setup → scripts/install.sh (sources lib/common.sh, logs to
/var/log/devbox-setup.log, runs modules in lexical order) →
scripts/modules/NN-*.sh → 90-finalize
installs bin/devbox-* to /usr/local/bin, slims Ubuntu's stock MOTD, points
/etc/update-motd.d/99-devbox at devbox-banner (the login status banner),
appends a guarded banner hook to /etc/bash.bashrc (lxc exec shells have no
PAM, so only the bashrc path reaches them), installs
/etc/profile.d/devbox-banner.sh (interactive login shells started by `su -`,
which has no pam_motd either), and writes
/var/lib/devbox-setup/state.

## Conventions

- **A new setup step is a new module** in scripts/modules/ with the right
  numeric sort position (00-preflight … 90-finalize). House pattern: shebang,
  one-line purpose comment, source `…/lib/common.sh`, `require_root`, then
  idempotent logic.
- **Use the shared helpers** in scripts/lib/common.sh — `log`, `die`,
  `require_root`, `apt_update`/`apt_install` (they retry apt-lock races),
  `run_as_developer`, `developer_home`, `os_field`, `skip_in_test`,
  `in_container` (true inside lxc/docker/… — modules that touch
  host-kernel-global state self-skip with it), `write_state`. Download and
  artifact checks use scripts/lib/integrity.sh and provisioning.sha256. Do not
  reimplement them or call raw `apt-get` in modules.
- **Knobs are environment-overridable** and read via `${VAR:-default}`:
  DEVBOX_USER, NODE_MAJOR, NVM_VERSION, RUSTUP_VERSION, OPENCODE_VERSION,
  SWAP_SIZE (0 = disable), DEVBOX_TIMEZONE and DEVBOX_TEST_MODE in common.sh;
  RUSTUP_TARGET/RUSTUP_INIT_SHA256 in 40-rust;
  OPENCODE_ARCHIVE/OPENCODE_SUMS_SHA256 in 50-opencode;
  DEVBOX_FORCE_OS in 00-preflight;
  DEVBOX_PROVIDERS in bin/devbox-banner (login-banner provider hints);
  DEVBOX_BANNER_IN_SHELL/DEVBOX_BANNER_SHOWN in the /etc/bash.bashrc and
  /etc/profile.d/devbox-banner.sh hooks 90-finalize installs (lxc-exec
  and su - login-shell banner off/silent);
  SFDK_SDK_VERSION/SFDK_TARGET_VERSION/SFDK_TARGET_ARCH/SFDK_MIN_FREE_MB and
  the corresponding reviewed SHA-256 overrides in bin/devbox-setup-sfdk.
  No hardcoded versions inside modules.
- **bin/** holds standalone day-2 utilities: devbox-info and devbox-banner
  (read-only, any user), devbox-update (root), devbox-setup-sfdk (root,
  interactive, optional x86-64 Sailfish SDK + Docker target setup), and the
  backup/restore tools (user). Self-contained scripts with the same strict-bash
  header and their own `log()` prefix — devbox-banner is the exception on the
  log prefix: it is display-only. Standalone downloaders embed reviewed
  artifact pins because scripts/lib is not installed with them;
  devbox-setup-sfdk verifies its installer and custom target archives before
  execution. set-repo is the exception on location — it edits files in a
  checkout rather than running on a box.
- **Comments explain why**, not just what — rationale comments (e.g. the docker
  channel fallback) live next to the logic they justify.
- **Docs**: README.md is the user-facing source of truth; docs/hetzner.md,
  docs/upcloud.md and docs/lxc.md are create/verify/destroy runbooks;
  docs/sailfish-sdk.md covers the optional headless SDK utility.
  Update them whenever knobs, paths, or behavior change.

## Gotchas

- `su - developer` needs the dash — only a login shell loads the
  nvm/cargo/opencode PATH hooks. `su developer` silently looks broken.
  Even with the dash, a NON-interactive login shell (`su - developer -c …`,
  `bash -lc …`, what `run_as_developer` and the banner/info utilities use)
  returns from Ubuntu's stock ~/.bashrc before the bottom-of-file hooks —
  the modules therefore also mirror their hooks into ~/.profile, which
  every login shell sources in full.
- The /etc/profile.d banner hook leans on that same distinction: it prints
  only in interactive (`$-`) login shells whose parent is `su`
  (`/proc/$PPID/comm`), so scripted `su - developer -c` output stays clean
  and pam_motd-served logins (ssh, console) never double-print.
- apt can be briefly locked by unattended-upgrades right after boot — that is
  why the retry-wrapped helpers exist.
- The bootstrap chain fetches from the **published GitHub main branch**, but
  executes only content matching the copied or downloaded script's embedded
  manifest. After changes under `scripts/` or `bin/`, rerun `bin/set-repo`
  before committing; root `install.sh` is excluded from its own manifest, and
  the utility also refreshes its README SHA-256. A README hash from the same
  repository is not an independent trust root. Changes reach new servers after
  commit + push, and the repo must be public.
- Root `install.sh` defaults `REPO_COMMIT` to empty and follows `REPO_REF`. A
  full lowercase 40-character pin fetches that exact commit before manifest
  verification; `DEVBOX_REPO_COMMIT` overrides it without changing curl file
  bytes. `bin/set-repo` preserves literal pins rather than advancing them, and
  must never embed a script's own containing commit hash.
- Docker's apt channel may lag a brand-new Ubuntu codename; 26-docker.sh falls
  back to the `noble` channel — keep that fallback when touching it.

## Commit messages

Conventional Commits — `type: subject`, or `type(scope): subject` when a change
targets a single module or utility:

```
fix(docker): fall back to noble channel on unpublished codenames

docker.com can lag a new Ubuntu release; pin the last LTS channel
so first boots keep working.
```

- **Subject**: imperative mood ("add", not "added"), lowercase, no trailing
  period, ≤ 50 chars.
- **Body**: optional, after a blank line — explain what the change does and
  why it is needed, wrapped at ~72 columns. Skip it when the subject alone is
  enough.
- **Types**: `feat` (new module or utility), `fix` (broken existing behavior),
  `docs` (README, runbooks, this file), `chore` (repo plumbing), `refactor`,
  `test` (container harness).
- One logical change per commit; code and the docs describing exactly that
  change belong together.
