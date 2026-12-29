# LXC/LXD: devbox in ~4 minutes

The same cloud-init chain provisions a devbox as an LXC/LXD container on a
host you already run — identical toolchain, started in seconds. Two
differences come from the kernel, not from this repo: a container **shares
its host's swap table** (it cannot `swapon` its own file) and it cannot load
netfilter modules (no `ufw` inside). The setup modules detect containers
and self-skip — **swap and firewall move to the host here; everything else
is identical to the VM providers.**

## 0. One-time: publish the repo

Same as the VM providers:

```bash
bin/set-repo OWNER/REPO main          # refresh bootstrap + README hashes
git add <reviewed-files> && git commit && git push  # repo must be public
```

After later changes under `scripts/` or `bin/`, rerun `bin/set-repo` before
committing to refresh the embedded manifest and README checksum. Create
containers with the resulting `install.sh` copied from a trusted checkout, or
use the README's verified curl quickstart for manual installs; mismatched remote
content is rejected before execution. For a reusable user-data template, set
`REPO_COMMIT` to the full commit matching that template as described in
[README.md](../README.md#pin-a-version-for-reusable-templates); later `main`
updates will not invalidate the pinned payload.

## 1. Prerequisites on the host

```bash
lxd init                           # storage pool + bridge; defaults are fine
```

The host picks up the two jobs the container cannot do:

- **Swap**: containers swap via the host kernel — give the host swap if it
  will host small devboxes (rust builds OOM without it).
- **Firewall**: the network boundary is host-side (`ufw` on the host); the
  container's ufw module self-skips.

## 2. Create the container

```bash
lxc launch ubuntu:26.04 devbox \
  --config user.user-data="$(cat install.sh)" \
  --config security.nesting=true
```

Notes:

- `security.nesting=true` is **required** — Docker inside a container needs
  it. Without nesting the docker module fails fast and prints this exact fix.
- A devbox needs disk headroom — preflight requires ≥6 GiB free on `/`. If
  your storage pool sizes root volumes small, grow it:
  `lxc config device set devbox root size=20GiB`.
- Repeat launches: bake both settings into a profile
  (`lxc profile create devbox && lxc profile edit devbox`) and launch with
  `--profile devbox`.
- `ubuntu:26.04` is the only supported image — the LXC sibling of the VM
  providers' cloud image.

## 3. Verify (~3 minutes)

The LXC-idiomatic login is `lxc exec` — the container analog of the VM
providers' root-only SSH (only the host operator gets root):

```bash
lxc exec devbox -- bash       # login banner prints box status
cloud-init status --wait      # blocks until the setup chain has finished
devbox-info                   # versions + host facts + opencode providers
free -h                       # swap 0B is expected here — host-managed
```

The banner prints because finalize hooks it into `/etc/bash.bashrc`: `lxc
exec` has no PAM, so the MOTD path can't run — bash there is an interactive
non-login shell, which is the shell class that sources that file. The hook
self-suppresses on nesting, inside SSH sessions and inside tmux. `lxc exec
devbox -- su - developer` (§4) shows it too: `su` has no pam_motd either,
so finalize installs `/etc/profile.d/devbox-banner.sh`, which interactive
login shells source through `/etc/profile`.

If something failed: `tail -100 /var/log/devbox-setup.log` — everything is
logged there, and `install.sh` is idempotent, so fix and re-run.

## 4. Work

```bash
lxc exec devbox -- su - developer   # dash = login shell → PATH has nvm, cargo, opencode
cd ~
opencode auth login                 # first run only — hetzner / scaleway / verda / …
```

The `developer` user has no sudo; admin work happens through
`lxc exec devbox` as root. Docker group membership still grants
root-equivalent control of the Docker daemon inside the container; this alone
does not grant access to the LXD host. `lxc console devbox` is the out-of-band
terminal — sshd has no keys by default here, `lxc exec` replaces it.

## 5. Session over — destroy

The box is disposable: push your work (git remotes, artifacts elsewhere)
**before** tearing it down, then:

```bash
lxc delete --force devbox
lxc list                       # confirm gone
```

Nothing in the container is worth keeping — that is the design.
