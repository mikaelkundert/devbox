# Backups: devbox → Storage Box (borg)

`devbox-backup` protects the one thing a disposable box cannot reproduce:
`/home/developer` — projects, opencode sessions and configs, credentials,
dotfiles. Transport is **SSH on port 23** (the Storage Box's borg endpoint):
WebDAV cannot host a borg repository — no real file locking means corruption
— so SSH is the only sane transport, not a fallback.

Authentication is **interactive password authentication only**. The tools do
not generate, install, or use client SSH keys. Every network command prompts
for both the Storage Box password and the borg repository passphrase; neither
secret is saved in the config, in an archive created by the current tools, or
on the command line.

## 0. One-time: prepare the Storage Box

In the [Hetzner Console](https://console.hetzner.com) → your Storage Box →
*Change settings*:

- enable **SSH support** (port 23),
- enable **External reachability** (the devbox connects from the Hetzner
  cloud network; harmless to have on either way).

Main account or sub-account both work. A **sub-account is the tidier
choice**: its own directory, its own credentials (e.g. `u123456-sub1` at
`u123456-sub1.your-storagebox.de`), and blast-radius isolation. Have the
Storage Box password and the borg repository passphrase handy. No SSH public
key needs to be installed for the current tools.

If an older devbox wizard already installed a key, revoke it as described in
[Legacy key revocation](#legacy-key-revocation) below. Updating the client
alone does not revoke a public key already stored at Hetzner.

## 1. First backup (wizard)

```bash
ssh root@<SERVER_IP>
su - developer -c 'devbox-backup'
```

Run this from an interactive terminal. The wizard asks for:

- **host** — `u123456`, `u123456.your-storagebox.de`, or a sub-account host
  (a bare account id is completed with `.your-storagebox.de`),
- **SSH host-key fingerprint** — before prompting for or sending the password,
  the wizard probes the endpoint over SSH — a connection with every
  authentication method disabled, so it cannot send a secret — and records
  the server's ED25519 public host key. Its SHA256 fingerprint is compared
  with the fingerprints Hetzner publishes at
  <https://docs.hetzner.com/storage/storage-box/general/#ssh-host-keys>;
  a copy of that list is embedded in the tool itself, and every Storage Box
  host server presents one of the published keys. When the probed
  fingerprint matches the embedded ED25519 value, the key is pinned with no
  further questions. When it does not — typically because Hetzner rotated a
  key and the embedded copy has not caught up — the wizard prints the link
  and the embedded list and asks you to confirm the fingerprint against the
  page. Do not confirm a fingerprint shown only by the wizard: the page (or
  a match with the embedded copy) is the trusted source, not the
  connection. This pins the **server's public host key**; it is not a
  client login credential,
- **username** — the account you connect with (main or sub-account name),
- **profile name** — this box's identity in the repository; see the lifecycle
  rules below,
- **Storage Box password** — hidden input, prompted on every run and used only
  for that run,
- **repository passphrase** — hidden input, prompted on every run; it encrypts
  the borg repository and **cannot be recovered**.

What it does mechanically: connects on port 23 with password authentication
and checks the remote borg version → attaches to or creates the repository
`./devbox/<profile>` (encryption `repokey-blake2`) → writes only non-secret
endpoint settings to `~/.config/devbox-backup/config` (mode 600) → takes the
first backup. It does **not** generate a client key or run `install-ssh-key`
and `ssh-copy-id`. The host key is fetched by a no-auth SSH probe (BatchMode,
all authentication methods disabled), which replaces `ssh-keyscan` —
`openssh-client` 10.2p1 (Ubuntu 26.04) breaks `ssh-keyscan` in terminal
contexts, and this step is interactive by definition. Fingerprint verification
still uses `ssh-keygen` to inspect the
server's public host key, compared against the embedded copy of
Hetzner's published fingerprints, with typed confirmation only as
the rotation fallback. When creating a new repository, the wizard asks
for the borg passphrase a second time to confirm it; attaching to an existing
repository uses the single prompt (apart from explicit wrong-passphrase retries).

The secrets are passed to child processes through their environment so borg
and `sshpass` can use them. They are not written to disk or placed in command
arguments, and the utilities clear them on exit. As with other process-based
credential handling, a compromised local account or root can inspect process
memory/environment; this is not a defense against a fully compromised box.

> **Borg version pinning:** the storage box serves selectable borg binaries
> (`borg-1.2` is its default). The wizard pins `borg-1.4` to match the
> apt-packaged borg — if Hetzner ever changes what's on offer:
> `DEVBOX_BACKUP_REMOTE_PATH=borg-1.2 su - developer -c 'devbox-backup wizard'`
> (or `borg-1.1`).

> **Connect timeout:** each SSH connection the wizard makes (host-key probe
> and connection check) waits up to 15 seconds per attempt, and the host-key
> probe retries three times before giving up. Override with
> `DEVBOX_BACKUP_CONNECT_TIMEOUT=<seconds>`, e.g.
> `DEVBOX_BACKUP_CONNECT_TIMEOUT=30 su - developer -c 'devbox-backup wizard'`.

**The profile is the box identity, not the hostname:**

| Situation | Profile answer |
|---|---|
| brand-new setup | fresh name, e.g. `box-2026h2` |
| replaced / reinitialised box | **the previous box's profile** — the wizard attaches to the old repository and backups continue with full dedup |
| second concurrent box | its own new profile — separate repository, no collisions |

## 2. Daily use

```bash
su - developer -c 'devbox-backup'          # create an archive
su - developer -c 'devbox-backup list'     # archive names + dates
su - developer -c 'devbox-backup status'   # borg info + local status file
su - developer -c 'devbox-backup prune'    # retention: 7 daily / 4 weekly / 6 monthly
```

Every command above prompts for **both** secrets, including `list`, `status`,
and `prune`. There is no environment-variable, saved-config, or `--yes`
bypass. Consequently, cron and other unattended backups are intentionally not
supported; run the command from an interactive SSH/session terminal instead.
`prune --yes` skips only its deletion confirmation. New-repository creation
adds a passphrase confirmation prompt; wrong-passphrase retries are explicit.

- Archives are named `<profile>-<UTC timestamp>`.
- If opencode is running, the tool prints a notice: its session DB is
  SQLite with a live WAL, and a backup mid-write can cost the last
  in-flight session bits. Quit opencode first for a pristine snapshot.
- The login banner tracks the last backup (OVERDUE after 7 days — knob
  `DEVBOX_BACKUP_STALE_DAYS`). The banner itself never contacts the Storage
  Box and therefore does not prompt.

## What is in an archive — and what deliberately is not

Included: opencode sessions/config/auth (`~/.config/opencode`,
`~/.local/share/opencode`), `~/.ssh`, `~/.gitconfig`, shell histories,
dotfiles, projects, `~/.cargo/bin` + `~/.cargo/config` + credentials, and the
backup config itself. The current config contains only endpoint/profile
settings, not the Storage Box password, repository passphrase, or a client
key. Other credentials in `$HOME` still ride along inside the encrypted
archive, so protect the repository passphrase accordingly.

Excluded (rebuildable): `~/.nvm`, `~/.rustup`, `~/.cargo/registry`,
`~/.opencode/bin`, `~/SailfishOS`, `~/.config/SailfishSDK`, `~/.npm`,
`~/.cache` — version-pinned, arch-specific binaries that provisioning or a
day-2 utility re-installs; restoring them would resurrect stale tools over
fresh ones. The Sailfish SDK exclusions are also passed directly to Borg, so
they remain in force when an older customized `excludes` file lacks the new
default patterns. Restore unconditionally filters `SailfishOS`,
`.config/SailfishSDK`, and the generated `.local/bin/sfdk` wrapper from every
archive, including old archives and dry-run output. Plus per-project artifacts:
`node_modules`, `target`, `.venv`, `__pycache__`. Reinstall the optional SDK
with `devbox-setup-sfdk` (see `sailfish-sdk.md`).

Instead of the bytes, tiny manifests record what to reinstall:
`~/.config/devbox-backup/manifests/npm-globals.json` and `cargo-installs.txt`
(captured before every backup).

Old archives may contain a legacy config with saved credentials, temporary
`config.*` files, a legacy `id_ed25519` keypair, or reproducible Sailfish SDK
payloads. Restore always excludes the local config, status, `known_hosts`,
host-key scan/temp files, `id_ed25519*` files, SDK payload/config, and the
generated `sfdk` wrapper, so those materials are not reintroduced by
`devbox-restore`; the freshly verified `known_hosts` pin is excluded as well.
New backups also exclude legacy keypairs and interrupted credential/host-key
temporary files, even when an older customized excludes file is in use.

## 3. Restore (typical: fresh box)

```bash
ssh root@<NEW_SERVER_IP>
su - developer -c 'devbox-restore'
```

The wizard runs first (attach-only — restore can never create or modify a
repository), prompts for both secrets, then shows the archive picker (newest
first, Enter takes the latest), and finally asks for a **typed confirmation**.
The default target is your live `$HOME` and restored files overwrite matching
paths. That merge also handles the "conflicting home directories" case; for
surgical restores stage instead:

```bash
su - developer -c 'devbox-restore --dest ~/inbox --archive box-2026h2-20261227T103000Z'
su - developer -c 'devbox-restore --dry-run'          # preview only
su - developer -c 'devbox-restore --profile oldbox'   # another profile's repo
```

| Option | Meaning |
|---|---|
| `--archive, -a NAME` | skip the picker |
| `--profile NAME` | restore from a different profile's repository |
| `--dest, -d DIR` | extract into DIR instead of `$HOME` |
| `--dry-run` | list what would be restored without extracting files; initial login/config migration may still write local state |
| `--yes, -y` | skip confirmations only; both authentication prompts still require a terminal |

The former `--include-config` option is rejected: old archives can contain
legacy passwords and SSH keys, so restoring that material is deliberately not
supported. Configure a fresh box interactively instead.

### Post-restore checklist

1. Reinstall globals you need — check
   `~/.config/devbox-backup/manifests/` (`npm i -g …` / `cargo install …`).
2. If the archive predates this box's provisioning, re-run as root:
   `bash /opt/devbox-setup/scripts/install.sh` — idempotent, re-arms the
   PATH hooks the restored dotfiles may not know yet. If you used Sailfish
   SDK, run `devbox-setup-sfdk` separately to reinstall its excluded payload.
3. Take the new box's first backup: `su - developer -c 'devbox-backup'` —
   same profile, same repository, dedup picks up where the old box left off.
   Prompt for both secrets again.

## 4. Maintenance: raw borg access

The sanitized config is intentionally not a ready-made borg environment: it
contains no `BORG_PASSPHRASE`, `BORG_RSH`, or Storage Box password. Run
`devbox-backup status` once first to migrate any legacy config. The utilities
never source config as shell code; the manual snippet below sources only the
resulting sanitized file. For an ad-hoc operation, use an interactive developer
shell, prompt for fresh secrets, and set the same forced password-only RSH
explicitly; never reuse a legacy config or put secrets in a file/command
argument:

```bash
su - developer
read -r -s -p 'Storage Box password: ' SSHPASS; printf '\n'
read -r -s -p 'borg repository passphrase: ' BORG_PASSPHRASE; printf '\n'
export SSHPASS BORG_PASSPHRASE
unset BORG_NEW_PASSPHRASE BORG_PASSCOMMAND BORG_PASSPHRASE_FD SSH_ASKPASS
export SSH_ASKPASS_REQUIRE=never
. ~/.config/devbox-backup/config
export BORG_REPO="$DEVBOX_BACKUP_REPOSITORY"
export BORG_REMOTE_PATH="$DEVBOX_BACKUP_REMOTE_PATH"
export BORG_RSH="sshpass -e ssh -F /dev/null \
  -o PubkeyAuthentication=no -o PasswordAuthentication=yes \
  -o KbdInteractiveAuthentication=no -o PreferredAuthentications=password \
  -o NumberOfPasswordPrompts=1 -o IdentitiesOnly=yes -o IdentityAgent=none \
  -o UserKnownHostsFile=$HOME/.config/devbox-backup/known_hosts \
  -o GlobalKnownHostsFile=/dev/null -o StrictHostKeyChecking=yes"
borg check --progress                 # or break-lock / compact / key export
unset SSHPASS BORG_PASSPHRASE BORG_RSH BORG_NEW_PASSPHRASE BORG_PASSCOMMAND \
  BORG_PASSPHRASE_FD SSH_ASKPASS SSH_ASKPASS_REQUIRE
```

Folder size: the Hetzner Console shows usage; `devbox-backup status` shows
dedup ratios. Use the same interactive pattern for `borg break-lock`,
`borg compact`, or `borg key export`; clear the variables immediately after
the operation.

## 5. Security notes

- **On-disk:** config + status + the verified server host key live in
  `~/.config/devbox-backup/` (dir 700, files 600). Current versions store no
  Storage Box password, borg passphrase, or client private key there.
- **Every run:** both secrets are prompted with hidden input. SSH ignores the
  user's SSH config and agent, disables public-key and keyboard-interactive
  authentication, restricts authentication to `password`, disables askpass
  overrides, and retains strict pinned-host-key checking. A leaked client key
  therefore is not selected by these tools, even if an old config names it.
  Config files are parsed as strict data, never sourced as shell code; legacy
  auth assignments are discarded and active statements are rejected. Secrets
  are exported only inside the Borg/SSH wrapper processes, not to unrelated
  children such as npm or cargo. Non-interactive invocation is rejected before
  any legacy migration, so a cron job cannot discard the old passphrase and
  then fail to prompt for a replacement.

If the strict parser rejects legacy quoting or an active statement, it fails
closed. Correct the file or move it aside (preserving a copy elsewhere if
needed), then rerun `devbox-backup wizard`; an explicit rewrite does not bypass
parser validation.

- **The repository passphrase is the crown jewel — it cannot be recovered.**
  New configs and archives do not contain it. Keep it in your password manager;
  losing both the home and the passphrase loses the backups. Old configs and
  old archives may still contain it, so rotate it if those may have leaked.
- **Repokey mode** stores the (passphrase-encrypted) key inside the repository.
  An offline key copy can be made with `borg key export` using the interactive
  maintenance pattern above; put the result somewhere the Storage Box cannot
  reach.
- **Server host-key pinning remains necessary — more so since client keys
  were dropped.** It authenticates the Storage Box to the client and is
  unrelated to client private-key leakage: the two key types solve
  different problems (**client key** = "who is logging in" — removed;
  **server host key** = "who are we talking to" — pinned). With password-only
  authentication and no verified server key, a first-contact impostor would
  capture the Storage Box password the moment it is typed — on a fresh box's
  first wizard run, before any other protection exists. Existing
  configurations without a local pin require interactive fingerprint
  verification before connecting; a changed host key must be verified out of
  band before replacing the pin. The published fingerprints are embedded in
  the tools and compared automatically: that copy counts as out of band
  because it reaches the box through the repo and its SHA-256 manifest
  verification, not over the Storage Box connection an impostor would
  control — the opposite of the wizard's own probe output, which must never
  be typed back in as "verified". If Hetzner rotates a key, the embedded
  copy goes stale, the wizard falls back to typed verification against the
  page, and a repo update restores automatic matching.

### Legacy key revocation

Migration on the next interactive backup/restore run removes legacy auth fields
from the local config and deletes a local keypair when its public-key comment
identifies it as `devbox-backup-*` or `devbox-restore-*`, or when the legacy
config explicitly identifies the dedicated key path (including a private-only
file). Unrecognized files are left in place but are never used. Legacy
`config.XXXXXX`, `known_hosts.XXXXXX`, and `hostkey-scan.XXXXXX` temporary files
are removed. The migration prints a fingerprint when available.

**Local deletion is not revocation.** To stop a leaked private key from working
anywhere, use Hetzner's file access (console/WebDAV/SMB) to open the relevant
main or sub-account `.ssh/authorized_keys` and remove only the old devbox public
key entry, identified by its fingerprint or by a comment such as
`devbox-backup-<profile>` or `devbox-restore-<profile>`. The old
`install-ssh-key` flow could write entries for both SSH port formats; remove
the corresponding devbox entries in each format present. Do not overwrite the
whole file or remove unrelated keys. Revoke any other potentially leaked
authorized keys too; password-only client code cannot revoke keys for you.

If the Storage Box password may have leaked, rotate it in the Hetzner Console.
If an old config or archive containing the borg passphrase may have leaked,
rotate the repository passphrase with borg's passphrase-change procedure after
regaining access. Until the public key is removed at Hetzner, assume the old
private key can still authenticate outside these utilities.

## 6. Troubleshooting

| Symptom | Meaning / fix |
|---|---|
| `interactive terminal is required` | Run from an interactive SSH/session terminal; saved/environment secrets and `--yes` cannot replace the prompts |
| `could not retrieve the Storage Box ED25519 host key` or `could not reach u…:23 for the host key` (wizard host-key step) | the wizard's no-auth SSH probe could not reach the Storage Box — read the printed ssh error: `Could not resolve` means a host typo or a DNS problem; `Network is unreachable`/refused/timeout means *SSH support* (or *External reachability*) is disabled in the Hetzner Console, the SSH port is wrong, or an outbound firewall blocks it. The probe retries three times; on a fresh box a momentary blip usually clears — rerun the wizard |
| `cannot reach u…:23` | *SSH support* (or *External reachability*) disabled in the Hetzner Console |
| `Permission denied` | wrong Storage Box password or username — sub-accounts connect with their own name; check that the old key is not being used outside the tool |
| `remote borg 'borg-1.4' not found` | override: `DEVBOX_BACKUP_REMOTE_PATH=borg-1.2` (or `borg-1.1`) in the wizard |
| `no repository at ssh://…` (restore) | wrong profile — pick another with `--profile <name>` |
| `wrong passphrase` loop | enter the repository passphrase from creation time; it is prompted again on the next run |
| `Repository ... does not exist` (backup) | normal on first contact — the wizard offers to create it |
| `Storage Box host key fingerprint did not match` (typed confirmation) | the probed key is not the one Hetzner publishes — either the embedded copy predates a Hetzner rotation (re-check <https://docs.hetzner.com/storage/storage-box/general/#ssh-host-keys>, update the repo, re-run) or something is tampering with the connection — do not proceed on a lingering doubt |
| host key warnings | Verify any Hetzner rotation out of band, then remove the old pin with `ssh-keygen -f ~/.config/devbox-backup/known_hosts -R "[uXXXXX.your-storagebox.de]:23"`; the next interactive run will ask you to confirm the new fingerprint |
| old private key still works | Remove its public key from the Storage Box `.ssh/authorized_keys`; changing the local client cannot revoke it remotely |
| storage box full, prune not helping | borg keeps space until compaction; use the interactive raw-maintenance pattern with `borg compact` |

## Appendix: append-only mode (defense in depth)

The old append-only instructions relied on restricting an SSH public key in
`authorized_keys` with a forced `borg serve --append-only` command. That
mechanism is not available to this password-only client: password
authentication has no per-key `authorized_keys` restriction. Do not assume the
backups are append-only merely because they use a sub-account.

If append-only protection is required, enforce it with a Storage Box policy or
an independent backup copy/service that supports it, and keep pruning on a
separately authorized read-write path. The current tools intentionally do not
install or manage such key restrictions.
