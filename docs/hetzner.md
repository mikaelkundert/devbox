# Hetzner: devbox in ~4 minutes

## 0. One-time: publish the repo

```bash
bin/set-repo OWNER/REPO main          # refresh bootstrap + README hashes
git add <reviewed-files> && git commit && git push  # repo must be public
```

After later changes under `scripts/` or `bin/`, rerun `bin/set-repo` before
committing to refresh the embedded manifest and README checksum. Create servers
with the resulting `install.sh` copied from a trusted checkout, or use the
README's verified curl quickstart for manual installs; mismatched remote content
is rejected before execution. For a reusable user-data template, set
`REPO_COMMIT` to the full commit matching that template as described in
[README.md](../README.md#pin-a-version-for-reusable-templates); later `main`
updates will not invalidate the pinned payload.

## 1. Prerequisites on your machine

```bash
hcloud context create my-project          # or: export HCLOUD_TOKEN=…
hcloud ssh-key create --name mykey \
  --public-key-from-file ~/.ssh/id_ed25519.pub   # skip if the key already exists
```

## 2. Create the server

```bash
hcloud server create \
  --name devbox \
  --type cax11 \
  --image ubuntu-26.04 \
  --location fsn1 \
  --ssh-key mykey \
  --user-data-from-file install.sh
```

Notes:

- **Any `--type` works on any CPU architecture** — `cax*` (ARM64), `cx*` /
  `cpx*` (x86) — the setup scripts are arch-agnostic. `cax11` is just the
  2 vCPU / 4 GiB example.
- `--image ubuntu-26.04` — the only supported image; the setup targets
  Ubuntu 26.04 LTS.
- Console alternative: Cloud Console → New server → *Cloud config* field →
  paste the contents of `install.sh`.
- `--user-data-from-file -` also accepts stdin.

## 3. Verify (~3-4 minutes)

```bash
ssh root@<SERVER_IP>         # login banner prints status + provider help
cloud-init status --wait     # blocks until the setup chain has finished
devbox-info                  # versions + host facts + opencode providers
```

If something failed: `tail -100 /var/log/devbox-setup.log` — everything is
logged there, and `install.sh` is idempotent, so fix and re-run.

## 4. Work

```bash
su - developer        # dash = login shell → PATH has nvm, cargo, opencode
cd ~
opencode auth login   # first run only — hetzner / scaleway / verda / …
```

The `developer` user has no sudo; admin work happens as root. Docker group
membership nevertheless grants root-equivalent control of the Docker daemon
inside the VM.

Need a port open to the world for a demo? As root: `ufw allow 8080/tcp` —
take it back with `ufw delete allow 8080/tcp`. Leave the `OpenSSH` rule
alone (it keeps SSH working); `docker run -p` ports bypass ufw entirely.

## 5. Session over — destroy

The box is disposable: push your work (git remotes, artifacts elsewhere)
**before** tearing it down, then:

```bash
hcloud server delete devbox
hcloud server list          # confirm gone
```

Nothing on the server is worth keeping — that is the design.
