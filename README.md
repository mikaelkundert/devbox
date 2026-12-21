# devbox-setup

Utilities and helper scripts to go from **zero → fully provisioned devbox in
~4 minutes** on [Hetzner](docs/hetzner.md) or [UpCloud](docs/upcloud.md):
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
| Swap | 4 GiB `/swapfile` (tunable) | system | — |
| Firewall | ufw: deny incoming, allow OpenSSH only | system | `devbox-port-allow/deny` |
| Login banner | `bin/devbox-banner` via `/etc/update-motd.d/99-devbox` (stock MOTD noise disabled) | system | re-run `install.sh` |
| Patching | unattended-upgrades (security only) | system | — |

The `developer` user: uid/gid 1000 on fresh boxes, `/bin/bash`, member of
`users` (+ `docker`). No sudo — admin work happens as root.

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
        │  00 preflight → 10 base packages → 15 swap → 20 user
        │  → 25 firewall → 26 docker → 30 nodejs → 40 rust
        │  → 50 opencode → 90 finalize (unattended-upgrades, login banner, state)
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

# 2. Create a server, passing cloud-init/user-data.txt as user data
#    Hetzner:  docs/hetzner.md   (hcloud … --user-data-from-file cloud-init/user-data.txt)
#    UpCloud:  docs/upcloud.md   (upctl … --user-data "$(cat cloud-init/user-data.txt)")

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
| `devbox-port-allow` | root | open a port to the public internet — `8080` (tcp implied), `53/udp`, `3000:3010/tcp`, `80,443/tcp` |
| `devbox-port-deny` | root | close a port again (removes the allow rule — default-deny returns; refuses to touch SSH) |
| `devbox-update` | root | apt upgrade + `rustup update` + nvm node bump + `opencode upgrade` |

```bash
devbox-port-allow 8080        # open 8080/tcp to the world
devbox-port-deny 8080         # …and take it back
```

Both are thin `ufw` wrappers and safe to re-run (a no-op when the port is
already in the wanted state); `devbox-port-deny` refuses anything that would
close SSH — on a root-SSH-only box that means losing the box. One caveat:
`docker run -p` publishes ports through Docker's own iptables rules and
bypasses ufw, so these manage non-Docker ports only.

## Login banner

Every SSH login (root, by design) prints a status banner before the prompt;
`devbox-banner` re-renders it on demand, as any user:

- host facts — OS, kernel, uptime/load, memory/swap, disk
- toolchain health — node, npm, rustc, opencode versions (one `su -`
  snapshot, so logins stay fast)
- docker + ufw state, convergence timestamp
- opencode providers — which have stored credentials, plus ready-to-paste
  `opencode auth login <provider>` commands (default hints: Hetzner,
  Scaleway, Verda — every other provider is on the interactive picker)

`90-finalize` silences Ubuntu's stock MOTD noise (motd-news, help text, ESM
blurbs, landscape graph, header) and keeps update counts and reboot notices;
the hint list is the `DEVBOX_PROVIDERS` knob.

## Converging an existing box

The same entry point works on any already-running Ubuntu 26.04 box
(this includes the box the repo was developed on):

```bash
ssh root@<EXISTING_BOX>
bash /path/to/devbox-setup/scripts/install.sh
```

## Configuration knobs

Environment variables (set before running `install.sh`, or edit
`scripts/lib/common.sh`):

| Variable | Default | Purpose |
|---|---|---|
| `DEVBOX_USER` | `developer` | work account name |
| `NODE_MAJOR` | `24` | Node.js major installed via nvm |
| `NVM_VERSION` | `v0.41.0` | pinned nvm release |
| `SWAP_SIZE` | `4G` | swapfile size |
| `DEVBOX_FORCE_OS` | `0` | bypass the Ubuntu-only preflight guard |
| `DEVBOX_TEST_MODE` | `0` | container-friendly: skip swap/ufw/docker |
| `DEVBOX_PROVIDERS` | `hetzner scaleway verda` | provider ids shown in the login banner's auth hints (read by `devbox-banner`) |

## Testing without a server

```bash
test/run-in-docker.sh                 # ubuntu:26.04 on your host's arch
test/run-in-docker.sh ubuntu:26.10   # experiments only — not a supported target
```

Runs `install.sh` twice inside a container — the second run must be a clean
no-op (idempotency check), and the written state summary must carry real tool
versions, not `n/a` placeholders.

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

## Repository layout

```
cloud-init/   user-data.txt (what you paste), bootstrap.sh (first-boot entry)
scripts/      install.sh + lib/common.sh (knobs, helpers) + modules/ (numbered, ordered)
bin/          set-repo (repo targeting), devbox-info, devbox-banner, devbox-port-allow/deny, devbox-update (day-2 utilities)
docs/         hetzner.md, upcloud.md — create/verify/destroy runbooks
test/         run-in-docker.sh — container idempotency test
.githooks/    pre-commit hook — blocks commits with OWNER/REPO placeholders (see below)
```

## Git Hooks

A pre-commit hook is available in `.githooks/pre-commit` that prevents commits
when the bootstrap chain still contains the `OWNER/REPO` placeholder. This helps
catch configuration issues before they are pushed.

**Installation:**

```bash
ln -sf ../../.githooks/pre-commit .git/hooks/pre-commit
```

See `.githooks/README.md` for details.
