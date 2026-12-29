# Backups: devbox → Storage Box (borg)

`devbox-backup` protects the one thing a disposable box cannot reproduce:
`/home/developer` — projects, opencode sessions and configs, credentials,
dotfiles. Transport is **SSH on port 23** (the Storage Box's borg endpoint):
WebDAV cannot host a borg repository — no real file locking means corruption
— so SSH is the only sane transport, not a fallback.

## 0. One-time: prepare the Storage Box

In the [Hetzner Console](https://console.hetzner.com) → your Storage Box →
*Change settings*:

- enable **SSH support** (port 23),
- enable **External reachability** (the devbox connects from the Hetzner
  cloud network; harmless to have on either way).

Main account or sub-account both work. A **sub-account is the tidier
choice**: its own directory, its own credentials (e.g. `u123456-sub1` at
`u123456-sub1.your-storagebox.de`), and blast-radius isolation — see the
appendix on append-only mode. Have the password handy.

## 1. First backup (wizard)

```bash
ssh root@<SERVER_IP>
su - developer -c 'devbox-backup'
```

The wizard asks for:

- **host** — `u123456`, `u123456.your-storagebox.de`, or a sub-account host
  (a bare account id is completed with `.your-storagebox.de`),
- **SSH host-key fingerprint** — before prompting for or sending the password,
  the wizard scans the endpoint and requires the ED25519 SHA256 fingerprint(s)
  to be confirmed against a trusted Hetzner source. Do not treat the fingerprint
  shown by the wizard itself as trusted.
- **username** — the account you connect with (main or sub-account name),
- **password** — hidden input; used **once** to install a generated SSH key
  via Hetzner's `install-ssh-key`, then discarded by default (only the
  explicit persistent-password fallback stores it in the mode-600 config),
- **profile name** — this box's identity in the repository; see the
  lifecycle rules below,
- **repository passphrase** — encrypts the archive; **cannot be recovered**,
  not stored at Hetzner; the wizard asks twice.

What it does mechanically: connects on port 23 and checks the remote borg
version → generates `~/.config/devbox-backup/id_ed25519` → installs the
public key → attaches to or creates the repository `./devbox/<profile>`
(encryption `repokey-blake2`) → writes `~/.config/devbox-backup/config`
(mode 600) → takes the first backup.

> **Borg version pinning:** the storage box serves selectable borg binaries
> (`borg-1.2` is its default). The wizard pins `borg-1.4` to match the
> apt-packaged borg — if Hetzner ever changes what's on offer:
> `DEVBOX_BACKUP_REMOTE_PATH=borg-1.2 su - developer -c 'devbox-backup wizard'`
> (or `borg-1.1`).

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
su - developer -c 'devbox-backup prune'   # retention: 7 daily / 4 weekly / 6 monthly
```

- Archives are named `<profile>-<UTC timestamp>`.
- If opencode is running, the tool prints a notice: its session DB is
  SQLite with a live WAL, and a backup mid-write can cost the last
  in-flight session bits. Quit opencode first for a pristine snapshot.
- The login banner tracks the last backup (OVERDUE after 7 days — knob
  `DEVBOX_BACKUP_STALE_DAYS`).

## What is in an archive — and what deliberately is not

Included: opencode sessions/config/auth (`~/.config/opencode`,
`~/.local/share/opencode`), `~/.ssh`, `~/.gitconfig`, shell histories,
dotfiles, projects, `~/.cargo/bin` + `~/.cargo/config` + credentials, and
the backup config itself (mode-600 secrets ride along inside the encrypted
archive — recoverable with your passphrase).

Excluded (rebuildable): `~/.nvm`, `~/.rustup`, `~/.cargo/registry`,
`~/.opencode/bin`, `~/.npm`, `~/.cache` — version-pinned, arch-specific
binaries that provisioning re-installs; restoring them would resurrect
stale tools over fresh ones. Plus per-project artifacts: `node_modules`,
`target/`, `.venv`, `__pycache__`.

Instead of the bytes, tiny manifests record what to reinstall:
`~/.config/devbox-backup/manifests/npm-globals.json` and `cargo-installs.txt`
(captured before every backup).

## 3. Restore (typical: fresh box)

```bash
ssh root@<NEW_SERVER_IP>
su - developer -c 'devbox-restore'
```

The wizard runs first (attach-only — restore can never create or modify a
repository), then the archive picker (newest first, Enter takes the latest),
then a **typed confirmation** — the default target is your live `$HOME` and
restored files overwrite matching paths. That merge also handles the
"conflicting home directories" case; for surgical restores stage instead:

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
| `--dry-run` | list what would be restored, write nothing |
| `--yes, -y` | scripted restores — skip confirmations |
| `--include-config` | also restore the *old* config/status/SSH key (off by default so an archive cannot swap the endpoint from under you) |

### Post-restore checklist

1. Reinstall globals you need — check
   `~/.config/devbox-backup/manifests/` (`npm i -g …`, `cargo install …`).
2. If the archive predates this box's provisioning, re-run as root:
   `bash /opt/devbox-setup/scripts/install.sh` — idempotent, re-arms the
   PATH hooks the restored dotfiles may not know yet.
3. Take the new box's first backup: `su - developer -c 'devbox-backup'` —
   same profile, same repository, dedup picks up where the old box left off.

## 4. Maintenance: raw borg access

The config is plain, sourceable shell — so ad-hoc repo maintenance is a
one-liner (the exports turn it into a working borg environment):

```bash
su - developer -c '. ~/.config/devbox-backup/config;
  export BORG_REPO="$DEVBOX_BACKUP_REPOSITORY" BORG_PASSPHRASE BORG_RSH
         BORG_REMOTE_PATH="$DEVBOX_BACKUP_REMOTE_PATH";
  borg check --progress'                             # integrity check
```

Folder size: the Hetzner Console shows usage; `devbox-backup status`
shows dedup ratios. Stuck after an interrupted run:
`borg break-lock` via the same snippet.

## 5. Security notes

- On-disk: config + SSH key + status live in `~/.config/devbox-backup/`
  (dir 700, files 600); the verified SSH host key is pinned there as well.
  The storage-box password is **not** stored unless you explicitly fall back
  to persistent password auth in the wizard.
- The repository passphrase is the crown jewel — **it cannot be recovered**.
  It is inside the (encrypted) archives, so a fresh box restores it, but
  losing *both* the home and the passphrase loses the backups. Keep the
  passphrase in your password manager.
- Repokey mode stores the (passphrase-encrypted) key inside the repository.
  An offline key copy is one command away — with the section-4 snippet
  sourced, run `borg key export "$DEVBOX_BACKUP_REPOSITORY" <file>` and put
  the result somewhere the storage box cannot reach.
- SSH uses the pinned host key with strict checking. Existing configurations
  without a local pin will require the wizard to verify the fingerprint before
  connecting; a changed host key must be verified out of band before replacing
  the pin.

## 6. Troubleshooting

| Symptom | Meaning / fix |
|---|---|
| `cannot reach u…:23` | *SSH support* (or *External reachability*) disabled in the Hetzner Console |
| `Permission denied` | wrong password, or wrong username — sub-accounts connect with their own name |
| `remote borg 'borg-1.4' not found` | override: `DEVBOX_BACKUP_REMOTE_PATH=borg-1.2` (or `borg-1.1`) in the wizard |
| `no repository at ssh://…` (restore) | wrong profile — pick another with `--profile <name>` |
| `wrong passphrase` loop | the repository passphrase from creation time is required to attach |
| `Repository ... does not exist` (backup) | normal on first contact — the wizard offers to create it |
| host key warnings | Verify any Hetzner rotation out of band, then remove the old pin with `ssh-keygen -f ~/.config/devbox-backup/known_hosts -R "[uXXXXX.your-storagebox.de]:23"`; the next interactive run will ask you to confirm the new fingerprint |
| storage box full, prune not helping | borg keeps space until compaction; run the snippet with `borg compact` |

## Appendix: append-only mode (defense in depth)

A compromised devbox can destroy its own backups. `borg serve
--append-only` on the storage side prevents that — new archives can be
created, nothing deleted. Hetzner supports it by restricting the key in the
storage box's `authorized_keys`, which the wizard's key does **not** do
(`install-ssh-key` writes a plain key, and prune/compact then fail by
design). If you want it: manage `authorized_keys` on the box manually with
`command="borg serve --append-only --restrict-to-path …"` per the BorgBackup
docs, and run pruning from a trusted machine instead. Tradeoff: deleted-
flagged archives need an unrestricted client to actually free space.
