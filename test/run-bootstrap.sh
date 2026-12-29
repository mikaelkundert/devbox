#!/bin/bash
# Test the self-contained cloud-init bootstrap against a local Git remote.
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
apt-get install -y --no-install-recommends git ca-certificates >/dev/null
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
git add scripts bin cloud-init/user-data.txt
git commit -m 'fixture code' >/dev/null

# Generate once, prove a second generation is identical, then use a local
# transport. user-data.txt is excluded from its own manifest.
bin/set-repo mikaelkundert/devbox main >/dev/null
first_sum="$(sha256sum cloud-init/user-data.txt)"
first_mode="$(stat -c '%a:%u:%g' cloud-init/user-data.txt)"
bin/set-repo mikaelkundert/devbox main >/dev/null
second_sum="$(sha256sum cloud-init/user-data.txt)"
second_mode="$(stat -c '%a:%u:%g' cloud-init/user-data.txt)"
test "$first_sum" = "$second_sum"
test "$first_mode" = "$second_mode"
sed -i 's#^REPO_URL=.*#REPO_URL="file:///fixture-remote.git"#' cloud-init/user-data.txt
git add cloud-init/user-data.txt
git commit -m 'fixture bootstrap' >/dev/null
GOOD_COMMIT="$(git rev-parse HEAD)"
git clone --bare . /fixture-remote.git >/dev/null 2>&1

run_bootstrap() {
  rm -f /tmp/bootstrap-executed /tmp/bootstrap-evil-executed \
    /tmp/bootstrap-commit /tmp/bootstrap-version
  PATH="/test-bin:$PATH" bash /fixture-src/cloud-init/user-data.txt
}

expect_reject() {
  local log="$1"
  if run_bootstrap >"$log" 2>&1; then
    cat "$log"
    echo 'FAIL: invalid candidate tree was executed' >&2
    exit 1
  fi
  test ! -e /tmp/bootstrap-executed
  test ! -e /tmp/bootstrap-evil-executed
}

run_bootstrap >/tmp/bootstrap-good.log 2>&1
test "$(cat /tmp/bootstrap-executed)" = executed
test "$(cat /tmp/bootstrap-version)" = one
test "$(cat /tmp/bootstrap-commit)" = "$GOOD_COMMIT"
echo '== PASS: matching tree is verified and executed =='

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
sed -i 's#^REPO_URL=.*#REPO_URL="file:///fixture-remote.git"#' cloud-init/user-data.txt
git add cloud-init/user-data.txt
git commit -m 'refresh fixture manifest' >/dev/null
git push --force /fixture-remote.git main >/dev/null 2>&1
GOOD_COMMIT="$(git rev-parse HEAD)"
run_bootstrap >/tmp/bootstrap-refreshed.log 2>&1
test "$(cat /tmp/bootstrap-version)" = two
test "$(cat /tmp/bootstrap-commit)" = "$GOOD_COMMIT"
echo '== PASS: maintainer manifest refresh converges the new tree =='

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
EOF
