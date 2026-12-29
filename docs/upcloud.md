# UpCloud: devbox in ~4 minutes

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
upctl login    # authenticate the UpCloud CLI (API user with server-create rights)
upctl zone list      # pick a zone, e.g. de-fra-1
```

## 2. Create the server

```bash
upctl server create \
  --title devbox \
  --hostname devbox \
  --zone de-fra-1 \
  --plan 2xCPU-4GB \
  --os "Ubuntu Server 26.04 LTS" \
  --username root \
  --ssh-keys ~/.ssh/id_ed25519.pub \
  --user-data "$(cat install.sh)"
```

Notes:

- `--user-data` takes the script body — hence `"$(cat …)"`. Any plan /
  CPU architecture works (the setup scripts are arch-agnostic); `2xCPU-4GB`
  is just the example. Check `upctl server create --help` for current
  plan/zone names and the `--ssh-keys` format on your upctl version.
- Console alternative: Create server → *Delivery* → advanced/custom options →
  **user data** field → paste the contents of `install.sh`.
- Ubuntu 26.04 LTS template — the only supported target. Check
  `upctl server create --help` for the current template name.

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
upctl server delete devbox     # by title (or UUID)
upctl server list              # confirm gone
```

Nothing on the server is worth keeping — that is the design.
