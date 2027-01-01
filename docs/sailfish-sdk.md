# Optional Sailfish SDK (`sfdk`, headless + Docker)

`devbox-setup-sfdk` installs the regular Sailfish SDK's command-line workflow.
It requires no X server or VirtualBox and deselects the Sailfish OS emulator
where upstream dependencies permit. OpenCode and other source tools can invoke
`sfdk` directly.

The SDK is **optional and is not installed by `scripts/install.sh`**. Base
provisioning remains architecture-neutral. This utility supports only the
upstream-supported **Ubuntu 26.04, x86-64 Intel/AMD** host environment.

## Current pins and target channel

| Artifact | Pin | SHA-256 |
|---|---|---|
| Stable Sailfish SDK online installer | 3.13.5 | `1b5703da664a05743ffa93e68cff874f17f21076358adeb85145bd62bf0ddb86` |
| Sailfish OS target | **5.2.0.23-aarch64** | `031b21d568e96c8f398c62c57d801f48b4d0082a61a724913036c5c0bb7f622d` |
| Matching host tooling (`i486` is the tooling host arch) | 5.2.0.23 | `f4df56c8aa0d3170ecd285b7c9425a5cf9a9b6a93cc170d8d4fe6f7aaff441ed` |

The target archives and their published MD5 values were cross-checked on
2027-01-01. The utility uses SHA-256, not MD5, for acceptance.

There are two different "latest" labels to keep distinct:

- Stable SDK 3.13.5's own repository still calls **5.1.0.11** its default
  `SailfishOS-latest` target.
- The [direct target directory](https://releases.sailfishos.org/sdk/targets/)
  now points `Sailfish_OS-latest-…` at **5.2.0.23**. SDK 3.14.2 also bundles
  that target, but 3.14.2 is currently an **Early Access SDK** release.

This utility intentionally stays on stable SDK 3.13.5 and installs the current
5.2.0.23 tooling/target explicitly through the supported custom-tooling
mechanism. It does not silently enable an Early Access SDK repository.

## Requirements

- Ubuntu 26.04 on x86-64; ARM hosts need an x86-64 VM instead.
- Rootful Docker (19.03 or newer), accessible to `developer`. Rootless Docker
  and Podman are not supported substitutes.
- About **15 GiB free on both** the home filesystem and Docker's data-root;
  4 GiB RAM or more is recommended by upstream.
- An interactive root terminal for license acceptance. The SDK installer and
  `sfdk` run as `developer`, not root.
- On LXC/LXD, `security.nesting=true`, for example:
  ```bash
  lxc config set <container> security.nesting=true
  lxc restart <container>
  ```

The installer still has Qt/X11 library dependencies even with
`QT_QPA_PLATFORM=minimal`. The utility installs those libraries, but no display
server is needed. Qt Creator is a forced upstream component and target tooling
depends on its integration files, so its **payload remains installed**; the
workflow never needs to launch it.

## Install and build

```bash
ssh root@<SERVER_IP>
devbox-setup-sfdk
```

Read the printed Jolla Developer Software Agreement and the third-party license
notice. Type `ACCEPT` only if you agree to all SDK/component licenses. Declining
or cancelling stops before the installer or target installation runs.

Then build from a packaged source project:

```bash
su - developer                 # the dash matters
sfdk --version
sfdk tools list
cd ~/your-project
sfdk build
ls ./RPMS                      # resulting RPMs
```

The utility selects `SailfishOS-5.2.0.23-aarch64`. To select another installed
target manually:

```bash
sfdk config --push target SailfishOS-5.2.0.23-aarch64
```

Choose a target appropriate for the **oldest device release you intend to
support**. A newer target can contain a newer glibc/libraries, and a binary
built there may not run on an older phone. Test the resulting RPM on the device
rather than assuming every project is forward/backward compatible.

## What the utility does

1. Preserves a healthy existing SDK and refuses to overwrite an incomplete
   `~/SailfishOS` directory.
2. Checks architecture, OS, Docker access, and free space on both filesystems.
3. On a fresh install, installs the headless runtime libraries and downloads
   the pinned installer into a root-only staging directory.
4. Verifies SHA-256 before exposing the installer, extracts and prints its
   embedded Jolla agreement without executing it, and requires typed license
   acceptance.
5. Runs the installer as `developer` with `QT_QPA_PLATFORM=minimal`,
   `non-interactive=1`, and `build-engine-type=docker`. Where upstream
   dependencies permit, it deselects the emulator, older default targets and
   optional IDE extras. Forced IDE/sfdk components remain.
6. Downloads the custom tooling/target archives, verifies them as root, then
   copies them **as `developer`** into a unique `run.*` directory under
   `~/.cache/devbox-setup-sfdk` and verifies those copies again. This
   shared-workspace location is required for access from the build engine; an
   arbitrary host-only `/tmp` path is not sufficient. Existing path components
   must have the expected owner and no symlinks; staging modes converge to 0700.
7. Uses `sdk-assistant --non-interactive` inside the engine to install tooling
   before the target, selects the target, installs `~/.local/bin/sfdk`, and
   checks the engine and login-shell PATH. Staged archives are removed on exit.

A rerun with both the exact requested target and its matching tooling registered
needs no terminal, performs no downloads or installation, and only converges the
wrapper, selected target, and engine health. A listed target with missing
tooling is not considered ready. Existing SDK versions are preserved; this
utility is not an SDK upgrader and `devbox-update` does not update Sailfish SDK.

## Version and hash overrides

| Variable | Default | Purpose |
|---|---|---|
| `DEVBOX_USER` | `developer` | work account used for SDK/sfdk |
| `SFDK_SDK_VERSION` | `3.13.5` | SDK release for a **fresh** installation |
| `SFDK_TARGET_VERSION` | `5.2.0.23` | four-part Sailfish OS target release |
| `SFDK_TARGET_ARCH` | `aarch64` | `aarch64`, `armv7hl`, or `i486` |
| `SFDK_INSTALLER_SHA256` | reviewed pin above | required with an SDK version override |
| `SFDK_TARGET_SHA256` | reviewed pin above | required with a target version/architecture override |
| `SFDK_TOOLING_SHA256` | reviewed pin above | required with a target version override |
| `SFDK_MIN_FREE_MB` | `15360` | required free MiB on each of the home and Docker filesystems |

Example shape (supply hashes from your independent review, not from an
untrusted mirror):

```bash
SFDK_TARGET_VERSION=5.1.0.11 \
SFDK_TARGET_SHA256='<reviewed-64-lowercase-hex>' \
SFDK_TOOLING_SHA256='<reviewed-64-lowercase-hex>' \
devbox-setup-sfdk
```

Version overrides do not upgrade an existing SDK. Build-engine selection is an
SDK-install-time choice; changing an existing engine between Docker and
VirtualBox requires upstream's reinstall procedure.

### Artifact trust boundary

The online installer and both custom target archives are pinned and verified
before use. However, the **online installer subsequently downloads additional
SDK repository components**. Those later downloads are not independently
pinned by this utility; they remain an upstream HTTPS/Qt-installer trust
boundary, similar to other mutable upstream installers documented in the
README. The custom 5.2.0.23 archives themselves are fully pinned. If your
policy requires every SDK payload byte to be pinned, use a separately reviewed
offline/manual installation workflow instead.

## Backups and restore

`~/SailfishOS` and `~/.config/SailfishSDK` are reproducible SDK payload/config
and are excluded from `devbox-backup`, including with older customized exclude
files. `devbox-restore` also filters those paths and the generated
`~/.local/bin/sfdk` wrapper from every archive, including archives created
before these guards existed. After restoring a home, rerun
`devbox-setup-sfdk` to recreate the SDK. See [backup.md](backup.md).

## Troubleshooting

- **ARM / unsupported OS**: use an x86-64 Ubuntu 26.04 VM. The base devbox still
  installs on other architectures; only this optional utility refuses them.
- **Docker permission or startup failure**: use rootful Docker, re-login after
  group changes, and check `docker info` as `developer`. On LXC/LXD enable
  `security.nesting` as shown above.
- **Disk-space failure**: check both filesystems, not just `/`:
  ```bash
  df -h /home/developer
  docker info --format '{{.DockerRootDir}}'
  df -h "$(docker info --format '{{.DockerRootDir}}')"
  ```
- **Installer library errors**: the utility installs the libraries needed by
  the pinned installer, but a modified/upstream-changed installer can need
  more. Review its output and upstream's
  [installation](https://docs.sailfishos.org/Tools/Sailfish_SDK/Installation/)
  and [known issues](https://docs.sailfishos.org/Tools/Sailfish_SDK/Known_Issues/).
  The utility deliberately stops on an incomplete SDK directory rather than
  deleting evidence or user state.
- **Engine boot problems**: inspect `/var/log/systemboot.log` inside the engine:
  ```bash
  su - developer -c 'sfdk engine exec cat /var/log/systemboot.log'
  ```
  Upstream's FAQ also documents `QT_LOGGING_RULES=sfdk.queue.debug=true sfdk
  engine start` for inspecting the Docker invocation.
- **Custom archive not visible in the engine**: use a file under the shared
  workspace, as this utility does. Do not move the staged archive to an
  arbitrary host-only directory before `sdk-assistant` reads it.
- **Unsafe developer directory**: the utility rejects symlinked or unexpectedly
  owned cache/wrapper paths and group/other-writable directories it cannot
  safely converge. Inspect ownership with `stat` and path components with
  `realpath`; staging uses 0700 and wrapper directories 0755.
- **Multiple users on one host**: upstream instructs assigning distinct build
  engine ports with `sfdk engine set ssh.port=<number> dbus.port=<number>`.
- **Old Docker images accumulating**: this is a documented upstream Docker
  build-engine issue. Do not blindly prune SDK images/containers; follow the
  [SDK FAQ](https://docs.sailfishos.org/Tools/Sailfish_SDK/FAQ/) recovery guide.

Uninstallation is intentionally not automated here. Follow upstream's
[Uninstallation](https://docs.sailfishos.org/Tools/Sailfish_SDK/Uninstallation/)
guide when removing an SDK manually.

## Tests

```bash
test/run-sfdk.sh       # mocked installer/engine, tamper and idempotency fixtures
test/run-backup.sh     # customized exclusions + real new/old Borg archive checks
test/run-in-docker.sh  # verifies the utility is installed; does not run it
```

The fixtures do not prove compatibility with a real device or a nested
container's kernel. After setup, perform a real `sfdk build` and test the RPM on
the intended Sailfish OS device.
