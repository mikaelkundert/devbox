#!/bin/bash
# Test the self-contained curl/cloud-init bootstrap against a local Git remote.
# Usage: test/run-bootstrap.sh [image] (default ubuntu:26.04, needs Docker).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

IMAGE="${1:-ubuntu:26.04}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "== devbox bootstrap integrity test: ${IMAGE} ($(uname -m) host)"
docker run --rm -i -v "${ROOT}:/src:ro" "$IMAGE" bash -s <<'EOF'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -y >/dev/null
apt-get install -y --no-install-recommends git ca-certificates curl >/dev/null
cp -r /src /fixture-src
cd /fixture-src
rm -rf .git

# Avoid real package operations while exercising the complete bootstrap.
mkdir -m 0755 /test-bin
cat > /test-bin/apt-get <<'APT_STUB'
#!/bin/bash
exit 0
APT_STUB
chmod 0755 /test-bin/apt-get

# The fixture installer records execution and reads a manifest-covered version
# file. It also runs an injected module if one appears, proving extra files are
# rejected before any candidate code can run.
cat > scripts/install.sh <<'FIXTURE_INSTALL'
#!/bin/bash
set -euo pipefail
if [ -f /opt/devbox-setup/scripts/modules/99-evil.sh ]; then
  bash /opt/devbox-setup/scripts/modules/99-evil.sh
fi
printf 'executed\n' >> /tmp/bootstrap-executed
git -C /opt/devbox-setup rev-parse HEAD > /tmp/bootstrap-commit
cat /opt/devbox-setup/scripts/lib/fixture-version > /tmp/bootstrap-version
FIXTURE_INSTALL
printf 'one\n' > scripts/lib/fixture-version

git init -b main
git config user.name 'Integrity Fixture'
git config user.email fixture@example.invalid
git add scripts bin install.sh README.md
git commit -m 'fixture code' >/dev/null

file_hash() {
  local sum
  sum="$(sha256sum < "$1")"
  printf '%s\n' "${sum%% *}"
}

readme_bootstrap_hash() {
  local line hash
  line="$(grep -E "^echo '[0-9a-f]{64}  /tmp/devbox-install.sh' [|] sha256sum -c -$" README.md)"
  hash="$(awk -F"'" '{print $2}' <<<"$line")"
  hash="${hash%% *}"
  [[ "$hash" =~ ^[0-9a-f]{64}$ ]]
  printf '%s\n' "$hash"
}

pin_bootstrap() {
  local source="$1" dest="$2" commit="$3"
  cp "$source" "$dest"
  sed -i "s/^REPO_COMMIT=\"\"$/REPO_COMMIT=\"${commit}\"/" "$dest"
  grep -q "^REPO_COMMIT=\"${commit}\"$" "$dest"
}

# Generate once, prove a second generation is identical, and check that the
# README authenticates the exact bootstrap bytes. install.sh is excluded from
# its own embedded manifest; README.md is outside the runtime payload scope.
bin/set-repo mikaelkundert/devbox main >/dev/null
grep -q '^REPO_COMMIT=""$' install.sh
first_sum="$(file_hash install.sh)"
first_readme_sum="$(file_hash README.md)"
first_mode="$(stat -c '%a:%u:%g' install.sh)"
first_readme_mode="$(stat -c '%a:%u:%g' README.md)"
test "$(readme_bootstrap_hash)" = "$first_sum"
bin/set-repo mikaelkundert/devbox main >/dev/null
second_sum="$(file_hash install.sh)"
second_readme_sum="$(file_hash README.md)"
second_mode="$(stat -c '%a:%u:%g' install.sh)"
second_readme_mode="$(stat -c '%a:%u:%g' README.md)"
test "$first_sum" = "$second_sum"
test "$first_readme_sum" = "$second_readme_sum"
test "$first_mode" = "$second_mode"
test "$first_readme_mode" = "$second_readme_mode"
test "$(readme_bootstrap_hash)" = "$second_sum"
echo '== PASS: bootstrap generation is idempotent and README hash matches =='

git add install.sh README.md
git commit -m 'fixture bootstrap' >/dev/null
GOOD_COMMIT="$(git rev-parse HEAD)"
ORIGINAL_COMMIT="$GOOD_COMMIT"
cp install.sh /tmp/bootstrap-original.sh
pin_bootstrap /tmp/bootstrap-original.sh /tmp/bootstrap-pinned.sh "$ORIGINAL_COMMIT"
git clone --bare . /fixture-remote.git >/dev/null 2>&1

# Keep the distributed bootstrap byte-for-byte intact while redirecting its
# GitHub clone and pinned fetches to the fixture remote.
git config --global protocol.file.allow always
git config --global url."file:///fixture-remote.git".insteadOf \
  "https://github.com/mikaelkundert/devbox.git"

run_bootstrap() {
  local source="${1:-/fixture-src/install.sh}"
  local commit_override="${2:-}"
  local expected
  rm -f /tmp/bootstrap-executed /tmp/bootstrap-evil-executed \
    /tmp/bootstrap-commit /tmp/bootstrap-version /tmp/devbox-install.sh
  curl -fsSL "file://${source}" -o /tmp/devbox-install.sh
  if [ "$source" = "/fixture-src/install.sh" ]; then
    expected="$(readme_bootstrap_hash)"
  else
    expected="$(file_hash "$source")"
  fi
  printf '%s  %s\n' "$expected" /tmp/devbox-install.sh | sha256sum -c - >/dev/null
  if [ -n "$commit_override" ]; then
    PATH="/test-bin:$PATH" DEVBOX_REPO_COMMIT="$commit_override" \
      bash /tmp/devbox-install.sh
  else
    PATH="/test-bin:$PATH" bash /tmp/devbox-install.sh
  fi
}

expect_reject() {
  local log="$1"
  shift
  if run_bootstrap "$@" >"$log" 2>&1; then
    cat "$log"
    echo 'FAIL: invalid bootstrap input was executed' >&2
    exit 1
  fi
  test ! -e /tmp/bootstrap-executed
  test ! -e /tmp/bootstrap-evil-executed
}

run_bootstrap >/tmp/bootstrap-good.log 2>&1
test "$(cat /tmp/bootstrap-executed)" = executed
test "$(cat /tmp/bootstrap-version)" = one
test "$(cat /tmp/bootstrap-commit)" = "$GOOD_COMMIT"
echo '== PASS: downloaded matching tree is verified and executed =='

# A content change must fail with the old manifest, then succeed after the
# maintainer refreshes it. The previously installed tree remains untouched on
# rejection.
printf 'two\n' > scripts/lib/fixture-version
git add scripts/lib/fixture-version
git commit -m 'changed candidate' >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
expect_reject /tmp/bootstrap-modified.log
test "$(cat /opt/devbox-setup/scripts/lib/fixture-version)" = one
echo '== PASS: modified file is rejected before execution =='

bin/set-repo mikaelkundert/devbox main >/dev/null
refreshed_sum="$(file_hash install.sh)"
test "$refreshed_sum" != "$first_sum"
test "$(readme_bootstrap_hash)" = "$refreshed_sum"
git add install.sh README.md
git commit -m 'refresh fixture manifest' >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
GOOD_COMMIT="$(git rev-parse HEAD)"
run_bootstrap >/tmp/bootstrap-refreshed.log 2>&1
test "$(cat /tmp/bootstrap-version)" = two
test "$(cat /tmp/bootstrap-commit)" = "$GOOD_COMMIT"
echo '== PASS: maintainer refresh converges bootstrap and README hashes =='

cat > scripts/modules/99-evil.sh <<'EVIL_MODULE'
#!/bin/bash
touch /tmp/bootstrap-evil-executed
EVIL_MODULE
git add scripts/modules/99-evil.sh
git commit -m 'extra module' >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
expect_reject /tmp/bootstrap-extra.log
test "$(cat /opt/devbox-setup/scripts/lib/fixture-version)" = two
echo '== PASS: unmanifested module is rejected before execution =='

git reset --hard "$GOOD_COMMIT" >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
git rm scripts/lib/integrity.sh >/dev/null
git commit -m 'missing library' >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
expect_reject /tmp/bootstrap-missing.log
echo '== PASS: missing manifested file is rejected =='

git reset --hard "$GOOD_COMMIT" >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
ln -s common.sh scripts/lib/alias.sh
git add scripts/lib/alias.sh
git commit -m 'symlink candidate' >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
expect_reject /tmp/bootstrap-symlink.log
echo '== PASS: symlink in a verified directory is rejected =='

git reset --hard "$GOOD_COMMIT" >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
run_bootstrap >/tmp/bootstrap-final.log 2>&1
test "$(cat /tmp/bootstrap-version)" = two
echo '== PASS: verified tree recovers after rejected candidates =='

# Reproduce the reusable-template problem after main has moved and been
# refreshed: the same old bootstrap still fails unpinned, but succeeds when its
# literal REPO_COMMIT identifies the original matching payload.
expect_reject /tmp/bootstrap-old-unpinned.log /tmp/bootstrap-original.sh
test "$(cat /opt/devbox-setup/scripts/lib/fixture-version)" = two
echo '== PASS: old unpinned template still rejects newer main =='
run_bootstrap /tmp/bootstrap-pinned.sh >/tmp/bootstrap-pinned.log 2>&1
test "$(cat /tmp/bootstrap-executed)" = executed
test "$(cat /tmp/bootstrap-version)" = one
test "$(cat /tmp/bootstrap-commit)" = "$ORIGINAL_COMMIT"
echo '== PASS: literal commit pin keeps an old cloud-init template working =='

# The environment override selects the same old payload without changing the
# downloaded bootstrap or its published checksum.
run_bootstrap /tmp/bootstrap-original.sh "$ORIGINAL_COMMIT" \
  >/tmp/bootstrap-commit-override.log 2>&1
test "$(cat /tmp/bootstrap-version)" = one
test "$(cat /tmp/bootstrap-commit)" = "$ORIGINAL_COMMIT"
test "$(file_hash /tmp/devbox-install.sh)" = "$first_sum"
echo '== PASS: runtime commit pin preserves the downloaded checksum =='

# A pin selects content; it does not make a mismatched embedded manifest valid.
pin_bootstrap install.sh /tmp/bootstrap-mismatched-pin.sh "$ORIGINAL_COMMIT"
expect_reject /tmp/bootstrap-mismatched-pin.log /tmp/bootstrap-mismatched-pin.sh
echo '== PASS: pinned payload with mismatched manifest is rejected =='

for invalid in \
  abc123 \
  0123456789abcdef0123456789abcdef0123456g; do
  expect_reject /tmp/bootstrap-invalid-pin.log /fixture-src/install.sh "$invalid"
  grep -q 'REPO_COMMIT must be empty or a full lowercase 40-character commit hash' \
    /tmp/bootstrap-invalid-pin.log
done
echo '== PASS: malformed and short commit pins fail closed =='
expect_reject /tmp/bootstrap-missing-pin.log /fixture-src/install.sh \
  0000000000000000000000000000000000000000
echo '== PASS: unavailable commit pin fails before execution =='

run_bootstrap >/tmp/bootstrap-pinned-final.log 2>&1
test "$(cat /tmp/bootstrap-version)" = two
test "$(cat /tmp/bootstrap-commit)" = "$GOOD_COMMIT"
echo '== PASS: default empty pin converges the current tree after pinned runs =='
EOF
