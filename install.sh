#!/bin/bash
# Self-contained devbox bootstrap with payload content verification.
#
# Download this file from a trusted source, verify the SHA-256 published in
# README.md, and run it as root. The same file can be passed to a provider's
# user-data field. It never downloads a second bootstrap script. The embedded
# manifest covers scripts/install.sh and every regular file under scripts/lib,
# scripts/modules, and bin; install.sh itself is excluded to avoid a
# self-referential hash, so its initial copy must be authenticated separately.
# bin/set-repo refreshes the repository URL/ref, manifest, and README checksum;
# literal REPO_COMMIT pins in copied templates are deliberately preserved.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

REPO_URL="https://github.com/mikaelkundert/devbox.git"
REPO_REF="main"
# Pin copied templates to the commit matching their embedded manifest. The
# environment override pins curl runs without changing the downloaded file.
REPO_COMMIT=""
if [ -n "${DEVBOX_REPO_COMMIT:-}" ]; then
  REPO_COMMIT="$DEVBOX_REPO_COMMIT"
fi
DEST="/opt/devbox-setup"

log()  { printf '[bootstrap] %s\n' "$*"; }
fail() { printf '[bootstrap] ERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || fail "must run as root"
if [[ "$REPO_URL" == *"OWNER/REPO"* ]]; then
  fail "repository URL is still the placeholder — run bin/set-repo OWNER/REPO [ref], commit & push, then use the refreshed install.sh"
fi
if [ -n "$REPO_COMMIT" ] && [[ ! "$REPO_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
  fail "REPO_COMMIT must be empty or a full lowercase 40-character commit hash"
fi

log "apt: update + upgrade + autoremove…"
apt-get update -y
apt-get upgrade -y
apt-get autoremove -y
log "installing prerequisites (git, ca-certificates)…"
apt-get install -y --no-install-recommends git ca-certificates

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
chmod 0700 "$WORK_DIR"

if [ -n "$REPO_COMMIT" ]; then
  log "fetching ${REPO_URL} at pinned commit ${REPO_COMMIT}…"
  git init -q "$WORK_DIR/repo"
  git -C "$WORK_DIR/repo" remote add origin "$REPO_URL"
  git -C "$WORK_DIR/repo" fetch --depth 1 origin "$REPO_COMMIT"
  git -C "$WORK_DIR/repo" checkout --detach FETCH_HEAD
else
  log "cloning ${REPO_URL} (ref: ${REPO_REF}) into a verification workspace…"
  git clone --depth 1 --branch "$REPO_REF" "$REPO_URL" "$WORK_DIR/repo"
fi
CANDIDATE_COMMIT="$(git -C "$WORK_DIR/repo" rev-parse HEAD)" \
  || fail "could not resolve the candidate commit"
if [ -n "$REPO_COMMIT" ] && [ "$CANDIDATE_COMMIT" != "$REPO_COMMIT" ]; then
  fail "candidate commit ${CANDIDATE_COMMIT} does not match pinned commit ${REPO_COMMIT}"
fi
log "candidate commit: ${CANDIDATE_COMMIT}"

cat > "$WORK_DIR/expected.raw" <<'DEVBOX_MANIFEST'
__DEVBOX_MANIFEST_BEGIN__
2808e6396ae0a670bfffe4c03ce1b89cddc670b36d1ee6083c7f6b33827af0e8  bin/devbox-backup
b5059b67fa8c1ca227e3a76dfd654e0b355ed97914180af6950a0ca93cfcf356  bin/devbox-banner
cc35aacdc23e32fc6be0cb808fc5bd0580dcb6848fc0234399373db100ed1d16  bin/devbox-info
f1f8bc5f963f525da82cb7d4cd4d1f1cfa5065e43ab7a345e83c9aaf22a73df0  bin/devbox-restore
80c18c42612640b3c56e7419d5177f77253f94ac0adfcb223beafb643eb1b570  bin/devbox-setup-sfdk
173c0e924a5f3386070e0e99f6021632070bb78648a5ddeb6df8e623b942fb3c  bin/devbox-update
89635435cec973813ebde625d195248ddcda9a3395721852337bc0467f556579  bin/set-repo
e333e2033e32eab59431e21cec7c39ac7b8bbd17c2a917a84357205a3f570649  scripts/install.sh
d587af7abaa19162fc9a393ba9a4a26cde29a9fe106d7ac92a20f07caf330d45  scripts/lib/common.sh
07e6556a01c1ffd6e2f406fb70561768b9ff48c0b9f96c4aac463cbfa1b30333  scripts/lib/integrity.sh
33ccb705f166ab8d0487003c0bf481208160461898d1f268ef779d61088980f2  scripts/lib/provisioning.sha256
fa75c62206ba65154f10003ff1592a1d92890a98c04998e064d4c13eeca1d0c6  scripts/modules/00-preflight.sh
6898a61f7890b464de5550622e39b7e6e5260699a0e9d69a13207948a627bd59  scripts/modules/05-timezone.sh
ef5e3360e4da06134f9d1e77a5d9d5c08258bb483321fbb43f81f285161f5484  scripts/modules/10-base-packages.sh
851ac4af4f111464959b00f04adb1cacc1a7036b9be63fd09970d60b8bb176ce  scripts/modules/15-swap.sh
e6ad3019344f41410a1bb3a7ac90d764cfa06854b8f17a52f07493c2370f7a4e  scripts/modules/20-user.sh
518843dc9545880cf727404fac7c36d3ecf65b26c4e15b8236c2da124ce0f845  scripts/modules/25-firewall.sh
90435cade38da4a896b36b71fd42ad5d6a7e8f4402b13fa2d3be4144fae89a4a  scripts/modules/26-docker.sh
a74fe412167b4fb82b01b28d73ba5d7d53262b4179ff10d55c86baf1602fbcd0  scripts/modules/30-nodejs.sh
1b970035662d6d0eaecc350dadd4983c2575106c665fc126407c1ce40211702f  scripts/modules/40-rust.sh
8f1dbe35fdfa2f528bc7beac8e89e8f124a8048411c3f3ab28243485af96f887  scripts/modules/50-opencode.sh
7969868f04e53f66addab46a327d5b54a9535c2da2e63bf167ccebe2a16583c3  scripts/modules/55-backup.sh
b623a1f8437470564a336812c0a7a0c4c92da1a261a5c71b03956233da1df029  scripts/modules/90-finalize.sh
__DEVBOX_MANIFEST_END__
DEVBOX_MANIFEST
sed '/^__DEVBOX_MANIFEST_BEGIN__$/d; /^__DEVBOX_MANIFEST_END__$/d' \
  "$WORK_DIR/expected.raw" > "$WORK_DIR/expected.manifest"
[ -s "$WORK_DIR/expected.manifest" ] \
  || fail "embedded repository manifest is empty; run bin/set-repo"

# Reject links and special files before hashing. In particular, an extra
# symlink matching modules/*.sh or bin/devbox-* must not bypass the file list.
if find "$WORK_DIR/repo/scripts/lib" "$WORK_DIR/repo/scripts/modules" "$WORK_DIR/repo/bin" \
  ! -type d ! -type f -print -quit | grep -q .; then
  fail "repository contains a symlink or special file in a verified directory"
fi
[ -f "$WORK_DIR/repo/scripts/install.sh" ] && [ ! -L "$WORK_DIR/repo/scripts/install.sh" ] \
  || fail "scripts/install.sh is missing or is a symlink"

# Generate the candidate manifest without sourcing any candidate code. Null
# delimiters keep the file list unambiguous; the manifest format itself accepts
# only the simple relative paths used by this repository.
if ! (
  cd "$WORK_DIR/repo" || exit 1
  {
    printf '%s\0' scripts/install.sh
    find scripts/lib scripts/modules bin -type f -print0
  } | LC_ALL=C sort -zu | while IFS= read -r -d '' path; do
    case "$path" in
      *[!A-Za-z0-9_./-]*)
        printf 'unsupported path in verified tree: %q\n' "$path" >&2
        exit 1
        ;;
    esac
    hash="$(sha256sum < "$path")" || exit 1
    hash="${hash%% *}"
    printf '%s  %s\n' "$hash" "$path"
  done
) > "$WORK_DIR/actual.manifest"; then
  fail "could not hash the candidate repository"
fi

if ! diff -u "$WORK_DIR/expected.manifest" "$WORK_DIR/actual.manifest"; then
  fail "repository integrity check failed; refusing to execute candidate code"
fi
log "verified $(wc -l < "$WORK_DIR/expected.manifest") provisioning files against the embedded manifest"

rm -rf "$DEST"
mv "$WORK_DIR/repo" "$DEST"
rm -rf "$WORK_DIR"
trap - EXIT

log "handing over to verified scripts/install.sh (full log: /var/log/devbox-setup.log)"
exec bash "$DEST/scripts/install.sh"
