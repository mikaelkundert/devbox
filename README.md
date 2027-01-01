# devbox-setup

Utilities and helper scripts to go from **zero → fully provisioned devbox in
~4 minutes** on [Hetzner](docs/hetzner.md), [UpCloud](docs/upcloud.md) or
[LXC/LXD](docs/lxc.md):
opencode, Node.js (nvm), Rust (rustup), Docker, and everyday CLI tooling —
installed through one self-contained, checksum-verifying curl/cloud-init script.
Target OS: **Ubuntu 26.04 LTS** (any CPU architecture) — the only supported
version.

## Design constraints

1. **Any CPU architecture must be supported.** No script assumes one host
   architecture. apt resolves per-arch packages; nvm, rustup, and OpenCode
   detect the host platform and select reviewed artifact hashes for that
   target (exotic architectures may trigger nvm's source-build fallback).
   Unlisted targets require explicit reviewed target/hash overrides rather
   than unverified execution; the Docker repo line carries
   `$(dpkg --print-architecture)`. The optional `devbox-setup-sfdk` utility is
   the exception: upstream supports only x86-64 hosts, so it fails clearly on
   other architectures instead of affecting the architecture-neutral base
   provisioning.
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
| opencode | pinned 2.7.0 release artifact, hash-verified, as developer | `~developer/.opencode/bin` | `opencode upgrade` / `devbox-update` |
| Node.js | nvm (pinned major, default 24 = active LTS), as developer | `~developer/.nvm` | `nvm install <major>` / `devbox-update` |
| Rust | hash-verified rustup-init 1.29.4 + stable/rustfmt/clippy, as developer | `~developer/.rustup`, `~developer/.cargo` | `rustup update` / `devbox-update` |
| Docker CE | official apt repo (any arch) | system | apt / `devbox-update` |
| Dev CLI basics | apt: build-essential, pkg-config, libssl-dev, ripgrep, fd, jq, fzf, tmux, htop, … | system | apt |
| Swap | 4 GiB `/swapfile` (tunable; VMs only — containers use host swap) | system | — |
| Firewall | ufw: deny incoming, allow OpenSSH only | system | `ufw allow` / `ufw delete allow` |
| Timezone | `Europe/Helsinki` (knob: `DEVBOX_TIMEZONE`) — via `timedatectl`; the systemd-less test container uses direct `/etc` writes | system | re-run `install.sh` |
| Home backups | borg → Storage Box (SSH :23); wizard in `devbox-backup` | `~developer/.config/devbox-backup` | `devbox-backup wizard` |
| Login banner | `bin/devbox-banner` via `/etc/update-motd.d/99-devbox` + guarded `/etc/bash.bashrc` and `/etc/profile.d` hooks for `lxc exec` and `su - developer` shells (stock MOTD noise disabled) | system | re-run `install.sh` |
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
curl download or server creation (user data)
        │  install.sh (self-contained; embedded SHA-256 manifest)
        ▼
bootstrap script (root, manual run or cloud-init first boot)
        │  apt: git + ca-certificates
        │  git clone --depth 1 → temporary workspace
        │  verify expected file list + hashes; reject changes/extras/symlinks
        │  install only the verified tree → /opt/devbox-setup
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

The repository is fetched once per bootstrap and cloud-init user data executes
**once per instance** — reboots are safe. Re-running the bootstrap or
`/opt/devbox-setup/scripts/install.sh` converges an existing box without damage.

### Provisioning integrity and update boundaries

The root `install.sh` carries an embedded manifest covering
`scripts/install.sh` and every regular file under `scripts/lib`,
`scripts/modules`, and `bin`, including the integrity helpers and artifact pin
data. Documentation and tests are outside the runtime payload scope. Missing,
changed, extra, or symlinked runtime files fail closed before candidate code
executes.

The bootstrap itself is excluded from its embedded manifest to avoid a
self-referential hash. `bin/set-repo` therefore also publishes its SHA-256 in
the marked curl quickstart below. A copied `install.sh` from a trusted checkout
is the local trust root. A curled bootstrap instead trusts its download source
and whichever checksum the operator uses; no bootstrap can authenticate its own
initial copy. A README checksum detects corruption or a mismatched download,
but when both files come from the same repository it is **not independent
protection against repository compromise**. Use a hash or signature obtained
out-of-band when that stronger boundary is required.

After changing anything under `scripts/` or `bin/`, maintainers must rerun
`bin/set-repo OWNER/REPO main` **before committing** to refresh the embedded
manifest and README checksum. An older unpinned bootstrap rejects newer
executable content until it is refreshed. A copied template with `REPO_COMMIT`
set to its matching commit keeps fetching that snapshot instead. The manifest
pins exact file content and the optional commit pin selects the repository
snapshot; neither provides signed provenance. Running `scripts/install.sh`
directly trusts that local checkout; it does not invoke the bootstrap manifest
check.
Artifact download, staging, and extraction use root-only directories; only
verified executables are exposed through a root-owned traverse-only directory.
OpenCode's final home-directory copy runs as `developer` from that verified
source. Profile-hook reads and appends also run as `developer`, never as root
following developer-controlled symlinks.

Rustup-init and OpenCode version pins apply to fresh installations; existing
installations are preserved. The subsequent Rust `stable` channel, the nvm
installer and Node.js downloads, and day-2 `devbox-update` operations remain
mutable upstream update paths and are not independently pinned by this change.

## Quickstart

### 1. Publish the repository

```bash
# Point the bootstrap at your public GitHub repo and refresh its hashes.
bin/set-repo OWNER/REPO main
git add <reviewed-files> && git commit -m "target my repo" && git push
# After later changes under scripts/ or bin/, rerun bin/set-repo before committing.
```

This refreshes both the bootstrap's embedded payload manifest and the marked
curl block below.

### 2A. Install with curl on an existing Ubuntu 26.04 box

Run these commands on the target as a user with sudo, or omit `sudo` when
already root. Review `/tmp/devbox-install.sh` before the final command if
desired. This generated example follows `main`; pin a version as described
below for reusable templates or reproducible installations.

<!-- DEVBOX_CURL_BEGIN -->
```bash
curl -fsSL "https://raw.githubusercontent.com/mikaelkundert/devbox/main/install.sh" -o /tmp/devbox-install.sh
echo '8d21b90253ac05643fc5e1233fd21e3b34578d21b258745966cdf2c30f62ef26  /tmp/devbox-install.sh' | sha256sum -c -
sudo bash /tmp/devbox-install.sh
```
<!-- DEVBOX_CURL_END -->

The checksum is generated by `bin/set-repo`. See **Provisioning integrity and
update boundaries** above for its trust limitations.

### 2B. Or create a server with cloud-init

Pass the same root `install.sh` as user data:

- **Hetzner:** `docs/hetzner.md` (`hcloud … --user-data-from-file install.sh`)
- **UpCloud:** `docs/upcloud.md` (`upctl … --user-data "$(cat install.sh)"`)
- **LXC/LXD:** `docs/lxc.md` (`lxc launch … --config user.user-data=…`)

### Pin a version for reusable templates

`REPO_COMMIT` is empty by default, so the bootstrap follows `REPO_REF`. Set it
to a full lowercase 40-character commit hash to fetch that exact snapshot;
`REPO_REF` is then ignored. The embedded manifest is still verified, so a pin
cannot make mismatched content acceptable.

#### Cloud-init templates

Identify the commit in the trusted checkout used to create the template:

```bash
git rev-parse HEAD
```

Then set the literal setting in the copied `install.sh` to that full hash:

```bash
REPO_COMMIT="<full-40-character-commit>"
```

Use the commit matching the template's embedded manifest, normally the checkout
commit above. Later changes to `main` no longer invalidate that template; an
old **unpinned** template still fails closed. Upgrade deliberately by refreshing
the template's script, manifest, and pin together. Editing the pin changes the
template's SHA-256, so publish a new checksum if you distribute the customized
file.

#### Curl installations

Pin both the bootstrap download and its payload to the same commit. Replace both
placeholders, using the checksum published for that exact bootstrap rather than
the checksum for `main`:

```bash
DEVBOX_COMMIT='<full-40-character-commit>'
curl -fsSL "https://raw.githubusercontent.com/OWNER/REPO/${DEVBOX_COMMIT}/install.sh" -o /tmp/devbox-install.sh
echo '<bootstrap-sha256-for-that-commit>  /tmp/devbox-install.sh' | sha256sum -c -
sudo env DEVBOX_REPO_COMMIT="$DEVBOX_COMMIT" bash /tmp/devbox-install.sh
```

The runtime override leaves the downloaded file unchanged, so its verified
checksum remains valid. `bin/set-repo` deliberately preserves `REPO_COMMIT` and
never guesses a commit hash. A tracked script cannot embed the hash of its own
containing commit; apply pins to copied templates or separately generated
release artifacts.

### 3. Verify and start working

```bash
# For cloud-init, after roughly four minutes:
ssh root@<SERVER_IP>    # the login banner shows box status + provider help
cloud-init status --wait

# On the provisioned box, for either installation method:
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
| `devbox-setup-sfdk` | root, interactive | optionally install the headless Sailfish SDK CLI + Docker build engine and the pinned aarch64 target; see `docs/sailfish-sdk.md` |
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
  the box host, account and profile. Before sending the Storage Box password,
  it verifies the Storage Box SSH host key against the fingerprints
  [Hetzner publishes](https://docs.hetzner.com/storage/storage-box/general/#ssh-host-keys)
  — a copy is embedded in the tool, a match pins the **server** key
  automatically, a mismatch (typically a Hetzner rotation) asks you to
  confirm against that page. The pin lives in `~/.config/devbox-backup/`.
  Every network command then prompts for both the
  Storage Box password and the borg repository passphrase (**cannot be
  recovered**). Both are hidden, used only for that process, and never stored;
  no client SSH key is generated, installed, or used. The endpoint alone stays
  in `~/.config/devbox-backup/config`, mode 600. Run commands from an
  interactive terminal—unattended backups are intentionally unsupported.
- **The profile is the box identity, not the hostname.** Repositories live at
  `./devbox/<profile>` on the storage box. Reinit a box → answer the wizard
  with the same profile → backups resume in the old repository (attach,
  never re-init). Separate boxes use separate profiles.
- **Restores merge into `$HOME` by default** behind a typed confirmation
  (`su - developer -c 'devbox-restore'`); `--dest` stages into a directory
  for cherry-picking conflicted homes, `--dry-run` previews. Restores prompt
  for both secrets too; `--yes` skips only confirmations. Archives never
  restore the local config, status, known_hosts, legacy SSH keys, SDK payloads,
  or the generated `sfdk` wrapper. When the archive predates the current
  provisioning, re-running `install.sh` re-arms the PATH hooks afterwards.
- **Version-pinned toolchains are excluded** (`~/.nvm`, `~/.rustup`,
  `~/.cargo/registry`, `~/.opencode/bin`, `~/SailfishOS`,
  `~/.config/SailfishSDK`, caches, `node_modules`, `target/`, `.venv`,
  `__pycache__`) — restoring those would resurrect stale tools over fresh
  ones. The Sailfish exclusions remain mandatory with customized exclude
  files and when restoring older archives; the generated `sfdk` wrapper is
  also filtered on restore. Instead, tiny manifests of npm/cargo globals are
  captured to `~/.config/devbox-backup/manifests/` for reinstallation after a
  restore.
- Retention: 7 daily / 4 weekly / 6 monthly via `devbox-backup prune`.

The login banner shows backup state — set-up commands on a fresh box, or the
age of the last backup. Full runbook: **docs/backup.md**.

## Login banner

Every SSH login (root, by design) prints a status banner before the prompt —
and so does every other way a human reaches a shell. Two of those ways bypass
PAM, so `pam_motd` cannot serve them and finalize hooks them directly:

- `lxc exec devbox -- bash` spawns an interactive non-login shell: the hook
  finalize appends to `/etc/bash.bashrc`, the file bash sources for that
  shell class.
- `su - developer` — after an SSH root login, or as
  `lxc exec devbox -- su - developer` — starts an interactive login shell:
  finalize installs `/etc/profile.d/devbox-banner.sh`, which `/etc/profile`
  sources, firing only when `su` started the shell — `ssh`, console `login`
  and other PAM-served logins already got the banner from `pam_motd`, so
  they don't print it twice.

Both hooks stay silent in SSH sessions, console logins, tmux and nested
shells, so the banner never double-prints; `devbox-banner` re-renders it on
demand, as any user:

- host facts — OS, kernel, uptime/load, memory/swap, disk
- toolchain health — node, npm, rustc, opencode versions (one `su -`
  snapshot, so logins stay fast)
- docker + ufw state, convergence timestamp
- opencode providers — which have stored credentials, plus ready-to-paste
  `opencode auth login <provider>` commands (default hints: Hetzner,
  Scaleway, Verda — every other provider is on the interactive picker; the
  `su - developer -c` wrapper around every ready-to-paste command is
  dropped when the developer user is the one reading)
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
| `RUSTUP_VERSION` | `1.29.4` | pinned rustup-init release for fresh installs |
| `RUSTUP_TARGET` | detected | explicit Rust target override for an unlisted platform; requires independent review |
| `RUSTUP_INIT_SHA256` | per-target manifest | reviewed rustup-init SHA-256 override; required with an unlisted target/version |
| `OPENCODE_VERSION` | `2.7.0` | pinned OpenCode release for fresh installs |
| `OPENCODE_ARCHIVE` | detected | explicit OpenCode Linux release asset override |
| `OPENCODE_SUMS_SHA256` | release manifest | reviewed SHA-256 of OpenCode's `SHA256SUMS`; required for an unlisted version |
| `SWAP_SIZE` | `4G` | swapfile size (0 = disable) |
| `DEVBOX_TIMEZONE` | `Europe/Helsinki` | system timezone, IANA zone name (set by `05-timezone`) |
| `DEVBOX_FORCE_OS` | `0` | bypass the Ubuntu-only preflight guard |
| `DEVBOX_TEST_MODE` | `0` | container-friendly: skip swap/ufw/docker |
| `DEVBOX_PROVIDERS` | `hetzner scaleway verda` | provider ids shown in the login banner's auth hints (read by `devbox-banner`) |
| `DEVBOX_BANNER_IN_SHELL` | `1` | read by the `/etc/bash.bashrc` and `/etc/profile.d/devbox-banner.sh` hooks: `0` disables the banner under `lxc exec` and on `su - developer` logins (`su -` resets the environment, so set it in `/etc/environment`, which su's pam_env loads, or pass `su -w DEVBOX_BANNER_IN_SHELL - developer`); export `DEVBOX_BANNER_SHOWN=1` to silence a session's nested shells |
| `DEVBOX_BACKUP_STALE_DAYS` | `7` | login banner: backup age in days counted as OVERDUE (read by `devbox-banner`; the wizard's own knobs live in `devbox-backup help`) |

## Testing without a server

```bash
test/run-in-docker.sh                 # full install twice on your host's arch
test/run-backup.sh                   # password-only backup/restore fixtures
test/run-bootstrap.sh                # manifest and bootstrap tamper fixtures
test/run-integrity.sh                # Rustup/OpenCode artifact tamper fixtures
test/run-sfdk.sh                     # mocked Sailfish SDK setup/tamper fixtures
test/run-in-docker.sh ubuntu:26.10   # experiments only — not a supported target
```

The full test runs `install.sh` twice inside a container — the second run must
be a clean no-op — and checks real tool versions in the state summary. It also
checks the nvm security floor, malformed overrides, installer-environment
isolation, upgrades through setup and `devbox-update`, and preservation of
newer nvm releases.

The backup test uses mocked Borg/SSH commands to prove fresh wizards never
install keys, both secrets are prompted on every run, legacy configs are
sanitized without being executed, and restores exclude authentication material.
The bootstrap test uses a local Git remote to prove matching trees execute,
the generated README checksum matches, and modified, missing, extra, or
symlinked trees are rejected before execution. It also proves old pinned
templates survive newer `main` revisions, runtime pins preserve download
checksums, and malformed or manifest-mismatched pins fail closed. The artifact
test uses fixture downloaders to prove bad Rustup binaries and OpenCode
manifests/archives are rejected before installation or execution. It
also attempts developer symlink substitution against artifact and profile
paths, checks wrong-version rejection on consecutive runs, and table-tests
architecture selection and missing host data. Good fixtures install and second
runs do not download again. The Sailfish SDK fixture verifies license gating,
artifact tamper rejection, headless Docker installation, custom 5.2.0.23
target installation, and second-run convergence without repeating downloads.
The backup test also proves SDK payloads stay excluded with customized
exclude files and uses real local Borg repositories to verify backup patterns
and old-archive restore filtering.

## Troubleshooting

- **Setup log**: `ssh root@IP` then `tail -100 /var/log/devbox-setup.log`
- **cloud-init state**: `cloud-init status --long` / `journalctl -u cloud-init`
- **No cloud-init / manual box**: use the verified curl quickstart above, or
  as root run `bash /path/to/devbox-setup/install.sh` from a trusted copy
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
- **Sailfish SDK**: run `devbox-setup-sfdk` as root in an interactive terminal.
  It is optional, x86-64-only, and needs substantial disk space plus X11/Qt
  libraries even though no GUI is used. Full setup/target/troubleshooting
  guide: `docs/sailfish-sdk.md`.
- **Running in a container (LXC/LXD)**: swap and ufw self-skip — a container
  shares its host's swap table and cannot load netfilter modules, so both
  are host-side jobs (**docs/lxc.md**). Docker needs
  `security.nesting=true` at launch, or the docker module fails fast with
  the exact fix.

## Repository layout

```
install.sh    self-contained curl/cloud-init bootstrap + embedded manifest
scripts/      install.sh + lib/{common,integrity}.sh + provisioning.sha256 + modules/
bin/          set-repo (retarget/refresh bootstrap + README hashes); devbox-* tools
docs/         provider runbooks, backup.md, sailfish-sdk.md
test/         run-in-docker.sh, run-bootstrap.sh, run-integrity.sh, run-sfdk.sh, run-backup.sh
```
