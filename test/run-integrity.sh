#!/bin/bash
# Test artifact verification with local fixtures — no upstream downloads.
# Usage: test/run-integrity.sh [image] (default ubuntu:26.04, needs Docker).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

IMAGE="${1:-ubuntu:26.04}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "== devbox artifact integrity test: ${IMAGE} ($(uname -m) host)"
docker run --rm -i -e DEVBOX_TEST_MODE=1 -v "${ROOT}:/src:ro" "$IMAGE" bash -s <<'EOF'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -y >/dev/null
apt-get install -y --no-install-recommends git ca-certificates >/dev/null
cp -r /src /work
cd /work
useradd -m -U -s /bin/bash developer

mkdir -m 0755 /fixtures
cp /home/developer/.profile /fixtures/profile.original
cp /home/developer/.bashrc /fixtures/bashrc.original
: > /tmp/integrity-curl.log
chmod 0666 /tmp/integrity-curl.log

cat > /fixtures/fake-curl <<'FAKE_CURL'
#!/bin/bash
set -euo pipefail
for url in "$@"; do :; done
out=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --output|-o) out="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "$out" ] || exit 2
printf '%s\n' "$url" >> /tmp/integrity-curl.log
mode="$(cat /fixtures/mode)"
case "$url" in
  */rustup-init)
    if [ "$mode" = "bad-rust" ]; then
      src=/fixtures/rustup-init.bad
    else
      src=/fixtures/rustup-init.good
    fi
    ;;
  */SHA256SUMS)
    case "$mode" in
      bad-sums) src=/fixtures/SHA256SUMS.bad ;;
      wrong-version) src=/fixtures/SHA256SUMS.wrong-version ;;
      *) src=/fixtures/SHA256SUMS.good ;;
    esac
    ;;
  *.tar.gz)
    case "$mode" in
      bad-archive) src=/fixtures/opencode.bad.tar.gz ;;
      wrong-version) src=/fixtures/opencode.wrong-version.tar.gz ;;
      *) src=/fixtures/opencode.good.tar.gz ;;
    esac
    ;;
  *) exit 22 ;;
esac
cp "$src" "$out"
# The downloader now runs as root. Prove developer cannot read, replace, or
# symlink-substitute its output before root stages the downloaded bytes.
printf -v qout '%q' "$out"
if su - developer -c "test -r $qout || test -w $qout" 2>/dev/null; then
  printf 'developer can access root download: %s\n' "$out" >&2
  exit 97
fi
if su - developer -c "ln -sf /etc/shadow $qout" 2>/dev/null; then
  printf 'developer substituted root download: %s\n' "$out" >&2
  exit 98
fi
FAKE_CURL

cat > /fixtures/rustup-init.good <<'RUSTUP_GOOD'
#!/bin/bash
set -euo pipefail
touch /tmp/rustup-good-executed
mkdir -p "$HOME/.cargo/bin"
cat > "$HOME/.cargo/env" <<'CARGO_ENV'
export PATH="$HOME/.cargo/bin:$PATH"
CARGO_ENV
for tool in rustup rustc cargo; do
  cat > "$HOME/.cargo/bin/$tool" <<TOOL
#!/bin/bash
printf '%s\n' '$tool 1.0.0'
TOOL
  chmod 0755 "$HOME/.cargo/bin/$tool"
done
RUSTUP_GOOD

cat > /fixtures/rustup-init.bad <<'RUSTUP_BAD'
#!/bin/bash
touch /tmp/rustup-bad-executed
exit 99
RUSTUP_BAD

mkdir -p /fixtures/good-archive /fixtures/bad-archive /fixtures/wrong-version-archive
cat > /fixtures/good-archive/opencode <<'OPENCODE_GOOD'
#!/bin/bash
if [ "${1:-}" = "--version" ]; then
  printf '2.7.0\n'
else
  printf 'opencode fixture\n'
fi
OPENCODE_GOOD
cat > /fixtures/bad-archive/opencode <<'OPENCODE_BAD'
#!/bin/bash
touch /tmp/opencode-bad-executed
printf '9.9.9\n'
OPENCODE_BAD
cat > /fixtures/wrong-version-archive/opencode <<'OPENCODE_WRONG_VERSION'
#!/bin/bash
printf '9.9.9\n'
OPENCODE_WRONG_VERSION
chmod 0755 /fixtures/good-archive/opencode /fixtures/bad-archive/opencode \
  /fixtures/wrong-version-archive/opencode
tar -czf /fixtures/opencode.good.tar.gz -C /fixtures/good-archive opencode
tar -czf /fixtures/opencode.bad.tar.gz -C /fixtures/bad-archive opencode
tar -czf /fixtures/opencode.wrong-version.tar.gz -C /fixtures/wrong-version-archive opencode

hash_file() {
  local value
  value="$(sha256sum < "$1")"
  printf '%s\n' "${value%% *}"
}
RUSTUP_GOOD_HASH="$(hash_file /fixtures/rustup-init.good)"
ARCHIVE_GOOD_HASH="$(hash_file /fixtures/opencode.good.tar.gz)"
printf '%s  opencode-linux-x64.tar.gz\n' "$ARCHIVE_GOOD_HASH" > /fixtures/SHA256SUMS.good
printf '%064d  opencode-linux-x64.tar.gz\n' 0 > /fixtures/SHA256SUMS.bad
ARCHIVE_WRONG_VERSION_HASH="$(hash_file /fixtures/opencode.wrong-version.tar.gz)"
printf '%s  opencode-linux-x64.tar.gz\n' "$ARCHIVE_WRONG_VERSION_HASH" > /fixtures/SHA256SUMS.wrong-version
SUMS_GOOD_HASH="$(hash_file /fixtures/SHA256SUMS.good)"
SUMS_WRONG_VERSION_HASH="$(hash_file /fixtures/SHA256SUMS.wrong-version)"
chmod 0755 /fixtures/fake-curl /fixtures/rustup-init.good /fixtures/rustup-init.bad

reset_home() {
  rm -rf /home/developer/.cargo /home/developer/.rustup /home/developer/.opencode
  rm -f /home/developer/.profile /home/developer/.bashrc
  cp /fixtures/profile.original /home/developer/.profile
  cp /fixtures/bashrc.original /home/developer/.bashrc
  chown developer:developer /home/developer/.profile /home/developer/.bashrc
  rm -f /tmp/rustup-good-executed /tmp/rustup-bad-executed /tmp/opencode-bad-executed
  : > /tmp/integrity-curl.log
  printf '%s\n' "$1" > /fixtures/mode
}

set_root_target() {
  printf 'root-target-original\n' > /fixtures/root-target
  chown root:root /fixtures/root-target
  chmod 0600 /fixtures/root-target
}

assert_root_target() {
  test "$(cat /fixtures/root-target)" = 'root-target-original'
  test "$(stat -c '%u:%g:%a' /fixtures/root-target)" = '0:0:600'
}

# Shared helper checks, including duplicate manifest entries and tampering.
. scripts/lib/common.sh
printf 'fixture\n' > /tmp/hash-fixture
FIXTURE_HASH="$(hash_file /tmp/hash-fixture)"
verify_sha256 /tmp/hash-fixture "$FIXTURE_HASH"
ln -sf /tmp/hash-fixture /tmp/hash-link
if verify_sha256 /tmp/hash-link "$FIXTURE_HASH"; then
  echo 'FAIL: symlink passed SHA-256 verification' >&2
  exit 1
fi
printf 'tampered\n' >> /tmp/hash-fixture
if verify_sha256 /tmp/hash-fixture "$FIXTURE_HASH"; then
  echo 'FAIL: tampered file passed SHA-256 verification' >&2
  exit 1
fi
printf '%s  duplicate/key\n%s  duplicate/key\n' "$FIXTURE_HASH" "$FIXTURE_HASH" > /tmp/duplicate.manifest
if INTEGRITY_MANIFEST=/tmp/duplicate.manifest integrity_expected duplicate/key; then
  echo 'FAIL: duplicate integrity manifest entry was accepted' >&2
  exit 1
fi
test "$(integrity_expected rustup/1.29.4/x86_64-unknown-linux-gnu/rustup-init)" = dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13
test "$(integrity_expected opencode/2.7.0/SHA256SUMS)" = 9041b95e3b0dd6064143e785a2fe2d286ff957748ddf85667cc4bc3c5588e8ef
echo '== PASS: shared hash and manifest helpers fail closed =='

# Deterministic substitution fixtures: developer must not read or replace any
# root-handled path. The public executable is intentionally accessible.
TEST_WORK="$(integrity_temp_dir)"
printf 'root-only\n' > "$TEST_WORK/verified/secret"
chmod 0600 "$TEST_WORK/verified/secret"
printf -v QSECRET '%q' "$TEST_WORK/verified/secret"
if su - developer -c "cat $QSECRET" 2>/dev/null; then
  echo 'FAIL: developer read a root-only staging file' >&2
  exit 1
fi
for dir in download extract verified public; do
  printf -v QPATH '%q' "$TEST_WORK/$dir/substituted"
  if su - developer -c "ln -sf /etc/shadow $QPATH" 2>/dev/null; then
    echo "FAIL: developer created a symlink in $dir" >&2
    exit 1
  fi
done
install -m 0555 /fixtures/rustup-init.good "$TEST_WORK/public/rustup-init"
printf -v QPUBLIC '%q' "$TEST_WORK/public/rustup-init"
su - developer -c "test -x $QPUBLIC"
rm -rf "$TEST_WORK"
echo '== PASS: root-only artifact handling blocks symlink substitution =='

# Pure target-selection tables cover non-host inputs and missing host data.
test "$(rustup_target_for x86_64 64 gnu '')" = x86_64-unknown-linux-gnu
test "$(rustup_target_for x86_64 32 gnu '')" = i686-unknown-linux-gnu
test "$(rustup_target_for x86_64 64 musl '')" = x86_64-unknown-linux-musl
test "$(rustup_target_for aarch64 64 gnu '')" = aarch64-unknown-linux-gnu
test "$(rustup_target_for armv7l 32 gnu 'Features: neon')" = armv7-unknown-linux-gnueabihf
test "$(rustup_target_for armv7l 32 gnu 'Features:')" = arm-unknown-linux-gnueabihf
if rustup_target_for x86_64 128 gnu '' 2>/dev/null; then exit 1; fi
if rustup_target_for x86_64 64 unknown '' 2>/dev/null; then exit 1; fi
if rustup_target_for armv7l 32 gnu '' 2>/dev/null; then exit 1; fi
test "$(opencode_archive_for x64 gnu 'flags: sse4_2 popcnt avx2')" = opencode-linux-x64.tar.gz
test "$(opencode_archive_for x64 gnu 'flags: sse4_2 popcnt')" = opencode-linux-x64-baseline.tar.gz
test "$(opencode_archive_for x64 musl 'flags: sse4_2 popcnt')" = opencode-linux-x64-baseline-musl.tar.gz
test "$(opencode_archive_for arm64 gnu '')" = opencode-linux-arm64.tar.gz
if opencode_archive_for x64 gnu '' 2>/dev/null; then exit 1; fi
if opencode_archive_for x64 gnu 'flags: avx2' 2>/dev/null; then exit 1; fi
if opencode_archive_for x64 unknown 'flags: sse4_2 popcnt avx2' 2>/dev/null; then exit 1; fi
case "$(uname -m)" in
  x86_64|amd64)
    test "$(detect_rustup_target)" = x86_64-unknown-linux-gnu
    integrity_expected "rustup/1.29.4/$(detect_rustup_target)/rustup-init" >/dev/null
    ;;
  aarch64|arm64)
    test "$(detect_rustup_target)" = aarch64-unknown-linux-gnu
    integrity_expected "rustup/1.29.4/$(detect_rustup_target)/rustup-init" >/dev/null
    ;;
esac
case "$(detect_opencode_archive)" in
  opencode-linux-*.tar.gz) ;;
  *) echo 'FAIL: OpenCode asset detection returned an invalid name' >&2; exit 1 ;;
esac
echo '== PASS: architecture tables and default manifest-key selection =='

reset_home bad-rust
if INTEGRITY_CURL=/fixtures/fake-curl RUSTUP_INIT_SHA256="$RUSTUP_GOOD_HASH" \
  bash scripts/modules/40-rust.sh >/tmp/rust-bad.log 2>&1; then
  echo 'FAIL: tampered rustup-init was accepted' >&2
  exit 1
fi
test ! -e /tmp/rustup-good-executed
test ! -e /tmp/rustup-bad-executed
test ! -e /home/developer/.cargo/bin/rustup
echo '== PASS: tampered rustup-init is rejected before execution =='

reset_home good
INTEGRITY_CURL=/fixtures/fake-curl RUSTUP_INIT_SHA256="$RUSTUP_GOOD_HASH" \
  bash scripts/modules/40-rust.sh >/tmp/rust-good.log 2>&1 || {
    cat /tmp/rust-good.log
    exit 1
  }
test -e /tmp/rustup-good-executed
test -x /home/developer/.cargo/bin/rustup
su - developer -c 'rustc --version' | grep -q 'rustc 1.0.0'
: > /tmp/integrity-curl.log
INTEGRITY_CURL=/fixtures/fake-curl bash scripts/modules/40-rust.sh >/tmp/rust-second.log 2>&1
test ! -s /tmp/integrity-curl.log
test "$(grep -c '\.cargo/env' /home/developer/.profile)" -eq 1
echo '== PASS: verified rustup-init installs and second run does not download =='

reset_home good
set_root_target
ln -sf /fixtures/root-target /home/developer/.profile
if INTEGRITY_CURL=/fixtures/fake-curl RUSTUP_INIT_SHA256="$RUSTUP_GOOD_HASH" \
  bash scripts/modules/40-rust.sh >/tmp/rust-profile-symlink.log 2>&1; then
  echo 'FAIL: Rust profile symlink attack was not rejected' >&2
  exit 1
fi
assert_root_target
echo '== PASS: Rust profile hook cannot redirect root writes through symlinks =='

reset_home bad-sums
if INTEGRITY_CURL=/fixtures/fake-curl OPENCODE_SUMS_SHA256="$SUMS_GOOD_HASH" \
  OPENCODE_ARCHIVE=opencode-linux-x64.tar.gz \
  bash scripts/modules/50-opencode.sh >/tmp/opencode-bad-sums.log 2>&1; then
  echo 'FAIL: tampered OpenCode SHA256SUMS was accepted' >&2
  exit 1
fi
if grep -q '\.tar\.gz' /tmp/integrity-curl.log; then
  echo 'FAIL: OpenCode archive was downloaded after SHA256SUMS mismatch' >&2
  exit 1
fi
test ! -e /home/developer/.opencode/bin/opencode
echo '== PASS: tampered OpenCode checksum manifest stops before archive download =='

reset_home bad-archive
if INTEGRITY_CURL=/fixtures/fake-curl OPENCODE_SUMS_SHA256="$SUMS_GOOD_HASH" \
  OPENCODE_ARCHIVE=opencode-linux-x64.tar.gz \
  bash scripts/modules/50-opencode.sh >/tmp/opencode-bad-archive.log 2>&1; then
  echo 'FAIL: tampered OpenCode archive was accepted' >&2
  exit 1
fi
test ! -e /tmp/opencode-bad-executed
test ! -e /home/developer/.opencode/bin/opencode
echo '== PASS: tampered OpenCode archive is rejected before installation =='

reset_home wrong-version
for attempt in 1 2; do
  if INTEGRITY_CURL=/fixtures/fake-curl OPENCODE_SUMS_SHA256="$SUMS_WRONG_VERSION_HASH" \
    OPENCODE_ARCHIVE=opencode-linux-x64.tar.gz \
    bash scripts/modules/50-opencode.sh >"/tmp/opencode-wrong-version-${attempt}.log" 2>&1; then
    echo "FAIL: wrong-version OpenCode was accepted on attempt ${attempt}" >&2
    exit 1
  fi
  test ! -e /home/developer/.opencode/bin/opencode
  test ! -e /home/developer/.opencode/bin/.opencode.new
done
echo '== PASS: wrong-version OpenCode is rejected before installation on every run =='

reset_home good
INTEGRITY_CURL=/fixtures/fake-curl OPENCODE_SUMS_SHA256="$SUMS_GOOD_HASH" \
  OPENCODE_ARCHIVE=opencode-linux-x64.tar.gz \
  bash scripts/modules/50-opencode.sh >/tmp/opencode-good.log 2>&1
test -x /home/developer/.opencode/bin/opencode
test ! -e /home/developer/.opencode/bin/.opencode.new
test "$(su - developer -c 'opencode --version')" = '2.7.0'
: > /tmp/integrity-curl.log
INTEGRITY_CURL=/fixtures/fake-curl bash scripts/modules/50-opencode.sh >/tmp/opencode-second.log 2>&1
test ! -s /tmp/integrity-curl.log
test "$(grep -c '\.opencode/bin' /home/developer/.profile)" -eq 1
echo '== PASS: verified OpenCode archive installs and second run does not download =='

for rcfile in .bashrc .profile; do
  reset_home good
  set_root_target
  ln -sf /fixtures/root-target "/home/developer/${rcfile}"
  if INTEGRITY_CURL=/fixtures/fake-curl OPENCODE_SUMS_SHA256="$SUMS_GOOD_HASH" \
    OPENCODE_ARCHIVE=opencode-linux-x64.tar.gz \
    bash scripts/modules/50-opencode.sh >"/tmp/opencode-profile-symlink-${rcfile}.log" 2>&1; then
    echo "FAIL: OpenCode ${rcfile} symlink attack was not rejected" >&2
    exit 1
  fi
  assert_root_target
done
echo '== PASS: OpenCode profile hooks cannot redirect root writes through symlinks =='
EOF
