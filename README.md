# devbox-setup

Utilities and helper scripts to go from **zero → fully provisioned devbox in
~4 minutes** on [Hetzner](docs/hetzner.md), [UpCloud](docs/upcloud.md) or
[LXC/LXD](docs/lxc.md):
opencode, Node.js (nvm), Rust (rustup), Docker, and everyday CLI tooling —
injected entirely through a cloud-init `#include` directive that points at
this repository. Target OS: **Ubuntu 26.04 LTS** (any CPU architecture) —
the only supported version.

## Design constraints

1. **Any CPU architecture must be supported.** No script hardcodes an
   architecture. apt resolves per-arch packages; nvm, rustup, and the
   opencode installer auto-detect the host platform (exotic architectures
   may trigger nvm's source-build fallback — slower, but it works); the
   Docker apt repo line carries `$(dpkg --print-architecture)`.
2. **Devboxes are disposable.** Every environment is a scratch space for one
   development session: *create → verify → develop → push your work →
   destroy*. Nothing on the box is precious; all state that matters lives in
   git remotes and external services. Setup is fully automated and
   idempotent precisely so a replacement box costs minutes, not hours. Both
   provider docs end with the teardown commands.
3. **Root-only SSH.** SSH public keys live on `root` only. Operators log in
   as root and run `su - developer` (login shell!) when a user terminal is
   needed. The `developer` account has no sudo and no SSH keys.

## What you get

| Component | Method | Location | Upgrade path |
|---|---|---|---|
| opencode | official installer, as developer | `~developer/.opencode/bin` | `opencode upgrade` / `devbox-update` |
| Node.js | nvm (pinned major, default 24 = active LTS), as developer | `~developer/.nvm` | `nvm install <major>` / `devbox-update` |
| Rust | rustup stable + rustfmt + clippy, as developer | `~developer/.rustup`, `~developer/.cargo` | `rustup update` / `devbox-update` |
| Docker CE | official apt repo (any arch) | system | apt / `devbox-update` |
| Dev CLI basics | apt: build-essential, pkg-config, libssl-dev, ripgrep, fd, jq, fzf, tmux, htop, … | system | apt |
| Swap | 4 GiB `/swapfile` (tunable; VMs only — containers use host swap) | system | — |
| Firewall | ufw: deny incoming, allow OpenSSH only | system | `ufw allow` / `ufw delete allow` |
| Timezone | `Europe/Helsinki` (knob: `DEVBOX_TIMEZONE`) — via `timedatectl`; the systemd-less test container uses direct `/etc` writes | system | re-run `install.sh` |
| Home backups | borg → Storage Box (SSH :23); wizard in `devbox-backup` | `~developer/.config/devbox-backup` | `devbox-backup wizard` |
| Login banner | `bin/devbox-banner` via `/etc/update-motd.d/99-devbox` + a guarded `/etc/bash.bashrc` hook for `lxc exec` shells (stock MOTD noise disabled) | system | re-run `install.sh` |
| Patching | unattended-upgrades (security only) | system | — |

The `developer` user: uid/gid 1000 on fresh boxes, `/bin/bash`, member of
`users` (+ `docker`). No sudo — admin work happens as root. However, the
`docker` group grants root-equivalent control of the rootful Docker daemon
inside the devbox; “no sudo” does not mean “no root-equivalent access.”
On LXC/LXD, this is container-level access and does not by itself grant access
to the LXD host.

### Docker privilege model

Docker is intentionally installed with its standard rootful daemon, and
`developer` is granted access through the `docker` group. This disposable,
single-developer box treats the developer as trusted to administer the box;
Docker access is provided for normal development workflows, not as a boundary
between developer processes and root inside the devbox. As a result, code or
container images run by `developer` can take over the devbox and access data
available there. This does not by itself grant access to the cloud provider's
host or, with the documented LXD setup, the LXD host. If the box ever needs to
contain an untrusted developer account, this model should be revisited rather
than treating “no sudo” as isolation.

## How it works

```
server creation (user data)
        │  cloud-init/user-data.txt
        │  #include
        │  https://raw.githubusercontent.com/<OWNER>/<REPO>/main/cloud-init/bootstrap.sh
        ▼
cloud-init #include handler ──► cloud-init/bootstrap.sh        (runs as root, first boot)
        │  apt: git + ca-certificates
        │  git clone --depth 1  →  /opt/devbox-setup
        ▼
scripts/install.sh                                             (fail-fast, logs to /var/log/devbox-setup.log)
        │  modules in order — each idempotent:
        │  00 preflight → 05 timezone → 10 base packages → 15 swap → 20 user
        │  → 25 firewall → 26 docker → 30 nodejs → 40 rust
        │  → 50 opencode → 55 backup (borg + sshpass)
        │  → 90 finalize (unattended-upgrades, login banner, state)
        ▼
ready:  ssh root@IP  →  devbox-info  →  su - developer
```

Scripts are fetched once and execute **once per instance** — reboots are
safe. Re-running `install.sh` converges an existing box without damage.

## Quickstart

```bash
# 1. Point the bootstrap chain at your public GitHub repo (one-time)
bin/set-repo OWNER/REPO main
git add -A && git commit -m "target my repo" && git push

# 2. Create a server or container, passing cloud-init/user-data.txt as user data
#    Hetzner:  docs/hetzner.md   (hcloud … --user-data-from-file cloud-init/user-data.txt)
#    UpCloud:  docs/upcloud.md   (upctl … --user-data "$(cat cloud-init/user-data.txt)")
#    LXC/LXD:  docs/lxc.md       (lxc launch … --config user.user-data=…)

# 3. ~4 minutes later:
ssh root@<SERVER_IP>    # the login banner shows box status + provider help
cloud-init status --wait
devbox-info
su - developer          # note the dash — login shell so nvm/cargo/opencode are on PATH
opencode auth login     # first-run auth — hetzner / scaleway / verda / …
```

## Day-2 utilities (installed to `/usr/local/bin`)

| Command | Runs as | What it does |
|---|---|---|
| `devbox-info` | any | versions (node/npm/cargo/opencode/docker), host facts, convergence date, configured opencode providers |
| `devbox-banner` | any | the login banner on demand: host facts, toolchains, docker/ufw, opencode providers + help |
| `devbox-update` | root | apt upgrade + `rustup update` + nvm/node upgrade + `opencode upgrade` |
| `devbox-backup` | user | wizard → borg backup of `$HOME` to a Storage Box (SSH :23); also `list` / `status` / `prune` |
| `devbox-restore` | user | fresh-box wizard → archive picker → merge into `$HOME` (or `--dest` staging, `--dry-run` preview) |

```bash
ufw allow 8080/tcp          # open 8080 to the world (as root)
ufw delete allow 8080/tcp   # …and take it back
```

Firewall changes are plain `ufw` — simple enough that no wrapper is needed.
SSH stays reachable through the `OpenSSH` rule `25-firewall` adds, so don't
remove that one. One caveat: `docker run -p` publishes ports through
Docker's own iptables rules and bypasses ufw entirely.

## Backups (`devbox-backup` → Storage Box)

`devbox-backup` protects the one thing a disposable box cannot reproduce:
`/home/developer` — projects, opencode sessions and configs, credentials,
dotfiles. Backups are borg archives on a **Hetzner Storage Box over SSH,
port 23** (WebDAV cannot host a borg repository — no real locking means
corruption — so SSH is the transport, not a fallback).

- **First run is a wizard** (`su - developer -c 'devbox-backup'`): asks for
  the box host, account and password. Before sending the password, it requires
  you to verify the Storage Box SSH host-key fingerprint using a trusted
  Hetzner source; the verified key is pinned in `~/.config/devbox-backup/`.
  The password is used once to install a generated SSH key via Hetzner's
  `install-ssh-key`, then discarded by default; only the explicit
  persistent-password fallback stores it in the mode-600 config. The
  repository passphrase (**cannot be recovered**) and the endpoint stay in
  `~/.config/devbox-backup/config`, mode 600.
- **The profile is the box identity, not the hostname.** Repositories live at
  `./devbox/<profile>` on the storage box. Reinit a box → answer the wizard
  with the same profile → backups resume in the old repository (attach,
  never re-init). Separate boxes use separate profiles.
- **Restores merge into `$HOME` by default** behind a typed confirmation
  (`su - developer -c 'devbox-restore'`); `--dest` stages into a directory
  for cherry-picking conflicted homes, `--dry-run` previews. When the archive
  predates the current provisioning, re-running `install.sh` re-arms the
  PATH hooks afterwards.
- **Version-pinned toolchains are excluded** (`~/.nvm`, `~/.rustup`,
  `~/.cargo/registry`, `~/.opencode/bin`, caches, `node_modules`, `target/`,
  `.venv`, `__pycache__`) — restoring those would resurrect stale tools over
  fresh ones. Instead, tiny manifests of npm/cargo globals are captured to
  `~/.config/devbox-backup/manifests/` for reinstallation after a restore.
- Retention: 7 daily / 4 weekly / 6 monthly via `devbox-backup prune`.

The login banner shows backup state — set-up commands on a fresh box, or the
age of the last backup. Full runbook: **docs/backup.md**.

## Login banner

Every SSH login (root, by design) prints a status banner before the prompt —
and so does `lxc exec devbox -- bash`: `lxc exec` bypasses PAM (no
`pam_motd`), so finalize hooks the banner into `/etc/bash.bashrc`, the file
bash sources for interactive non-login shells. The hook stays silent in
login shells, SSH sessions, tmux and nested shells, so it never
double-prints; `devbox-banner` re-renders it on demand, as any user:

- host facts — OS, kernel, uptime/load, memory/swap, disk
- toolchain health — node, npm, rustc, opencode versions (one `su -`
  snapshot, so logins stay fast)
- docker + ufw state, convergence timestamp
- opencode providers — which have stored credentials, plus ready-to-paste
  `opencode auth login <provider>` commands (default hints: Hetzner,
  Scaleway, Verda — every other provider is on the interactive picker)
- backup status — on fresh boxes ready-to-paste `devbox-backup` /
  `devbox-restore` commands; once configured, the profile and the age of the
  last backup (OVERDUE when older than `DEVBOX_BACKUP_STALE_DAYS`, default 7)

`90-finalize` silences Ubuntu's stock MOTD noise (motd-news, help text, ESM
blurbs, landscape graph, header) and keeps update counts and reboot notices;
the provider hint list is the `DEVBOX_PROVIDERS` knob.

## Converging an existing box

The same entry point works on any already-running Ubuntu 26.04 box
(this includes the box the repo was developed on):

```bash
ssh root@<EXISTING_BOX>
bash /path/to/devbox-setup/scripts/install.sh
```

The Node.js step converges nvm itself as well as Node.js: installations older
than `NVM_VERSION` are upgraded, while newer installations are preserved.
Releases below `v0.42.0` are rejected because of CVE-2026-150603, and the
resulting nvm version is verified before any Node.js download. The upstream
installer receives a clean environment with the validated release pinned, so
profile variables cannot select another source or trigger an early Node.js
installation. `devbox-update` applies the same floor and upgrade check before
updating Node.js.

## Configuration knobs

Environment variables (set before running `install.sh`, or edit
`scripts/lib/common.sh`):

| Variable | Default | Purpose |
|---|---|---|
| `DEVBOX_USER` | `developer` | work account name |
| `NODE_MAJOR` | `24` | Node.js major installed via nvm |
| `NVM_VERSION` | `v0.42.0` | pinned nvm release (minimum `v0.42.0`; older/malformed overrides rejected) |
| `SWAP_SIZE` | `4G` | swapfile size (0 = disable) |
| `DEVBOX_TIMEZONE` | `Europe/Helsinki` | system timezone, IANA zone name (set by `05-timezone`) |
| `DEVBOX_FORCE_OS` | `0` | bypass the Ubuntu-only preflight guard |
| `DEVBOX_TEST_MODE` | `0` | container-friendly: skip swap/ufw/docker |
| `DEVBOX_PROVIDERS` | `hetzner scaleway verda` | provider ids shown in the login banner's auth hints (read by `devbox-banner`) |
| `DEVBOX_BANNER_IN_SHELL` | `1` | read by the `/etc/bash.bashrc` hook: `0` disables the banner under `lxc exec`; export `DEVBOX_BANNER_SHOWN=1` to silence a single session |
| `DEVBOX_BACKUP_STALE_DAYS` | `7` | login banner: backup age in days counted as OVERDUE (read by `devbox-banner`; the wizard's own knobs live in `devbox-backup help`) |

## Testing without a server

```bash
test/run-in-docker.sh                 # ubuntu:26.04 on your host's arch
test/run-in-docker.sh ubuntu:26.10   # experiments only — not a supported target
```

Runs `install.sh` twice inside a container — the second run must be a clean
no-op (idempotency check), and the written state summary must carry real tool
versions, not `n/a` placeholders. The test also checks the nvm security floor,
rejects vulnerable/malformed overrides, verifies installer-environment
isolation and invocation ordering, and checks upgrades through both setup and
`devbox-update` plus preservation of newer nvm releases. The simulated old
installation records any premature `nvm install` call without executing
vulnerable code.

## Troubleshooting

- **Setup log**: `ssh root@IP` then `tail -100 /var/log/devbox-setup.log`
- **cloud-init state**: `cloud-init status --long` / `journalctl -u cloud-init`
- **No cloud-init / manual box**: bootstrap directly
  `curl -fsSL https://raw.githubusercontent.com/<OWNER>/<REPO>/main/cloud-init/bootstrap.sh | bash`
- **`su developer` has no node/cargo**: use `su - developer` — the dash makes
  it a login shell, which is what loads the PATH hooks (they also live in
  `~developer/.profile`, so even non-interactive login shells — cloud-init,
  `su - developer -c`, the banner — see them).
- **Half-finished first boot**: everything is idempotent — re-run
  `bash /opt/devbox-setup/scripts/install.sh` as root.
- **Backups**: `su - developer -c 'devbox-backup status'`; the wizard
  translates the common Hetzner Console mistakes (SSH support disabled,
  wrong sub-account name, remote-path mismatch). Full runbook:
  `docs/backup.md`.
- **Running in a container (LXC/LXD)**: swap and ufw self-skip — a container
  shares its host's swap table and cannot load netfilter modules, so both
  are host-side jobs (**docs/lxc.md**). Docker needs
  `security.nesting=true` at launch, or the docker module fails fast with
  the exact fix.

## Repository layout

```
cloud-init/   user-data.txt (what you paste), bootstrap.sh (first-boot entry)
scripts/      install.sh + lib/common.sh (knobs, helpers) + modules/ (numbered, ordered)
bin/          set-repo (repo targeting); devbox-info, devbox-banner, devbox-update,
              devbox-backup, devbox-restore (day-2 utilities)
docs/         hetzner.md, upcloud.md, lxc.md (create/verify/destroy), backup.md (backup runbook)
test/         run-in-docker.sh — container idempotency test
```
