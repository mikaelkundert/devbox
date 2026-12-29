#!/bin/bash
# Shared integrity helpers. Sourced by scripts/lib/common.sh after its basic
# helpers are defined; do not execute this file directly.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

INTEGRITY_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INTEGRITY_MANIFEST="${INTEGRITY_MANIFEST:-${INTEGRITY_LIB_DIR}/provisioning.sha256}"
# Tests can substitute a fixture downloader. Production uses the system curl;
# the caller is root, so this is not a developer-controlled trust boundary.
INTEGRITY_CURL="${INTEGRITY_CURL:-/usr/bin/curl}"

# integrity_expected KEY — print the single reviewed SHA-256 for KEY.
# Duplicate, missing, or malformed entries fail closed.
integrity_expected() {
  local key="${1:-}" matches
  [[ "$key" =~ ^[A-Za-z0-9_./-]+$ ]] || return 1
  [ -r "$INTEGRITY_MANIFEST" ] || return 1
  matches="$(awk -v key="$key" '$1 !~ /^#/ && $2 == key {print $1}' "$INTEGRITY_MANIFEST")"
  [[ "$matches" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s\n' "$matches"
}

# verify_sha256 FILE EXPECTED — compare bytes without evaluating the filename
# or following a symlink. Callers also keep source files in root-only dirs.
verify_sha256() {
  local file="${1:-}" expected="${2:-}" actual
  [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || return 1
  [ -f "$file" ] && [ ! -L "$file" ] || return 1
  actual="$(sha256sum < "$file")" || return 1
  actual="${actual%% *}"
  [ "$actual" = "$expected" ]
}

# integrity_temp_dir — create a root-owned workspace. Downloads, staging and
# extraction are root-only (0700). Only public/ is traversable by developer,
# and it is not writable; verified executables are exposed there after checks.
integrity_temp_dir() {
  local dir
  [ "$(id -u)" -eq 0 ] || return 1
  dir="$(mktemp -d)" || return 1
  if ! chmod 0711 "$dir" \
    || ! mkdir -m 0700 "$dir/download" \
    || ! mkdir -m 0700 "$dir/extract" \
    || ! mkdir -m 0700 "$dir/verified" \
    || ! mkdir -m 0711 "$dir/public"; then
    rm -rf "$dir"
    return 1
  fi
  printf '%s\n' "$dir"
}

# download_file URL DEST — root downloads without executing or reading curl
# configuration. DEST must be inside the root-only download directory.
download_file() {
  local url="${1:-}" dest="${2:-}"
  [ "$(id -u)" -eq 0 ] || return 1
  [ -n "$url" ] && [ -n "$dest" ] || return 1
  "$INTEGRITY_CURL" -q --proto '=https' --tlsv1.2 -fsSL \
    --retry 3 --retry-delay 1 --output "$dest" "$url"
}

# ensure_developer_hook FILE MARKER CONTENT — idempotently append a shell hook
# entirely as developer. Root must not grep, append, or chown developer-home
# paths: symlinks and check/use races could otherwise redirect root writes.
ensure_developer_hook() {
  local file="${1:-}" marker="${2:-}" content="${3:-}" qfile qmarker qcontent
  [ "$(id -u)" -eq 0 ] || return 1
  [ -n "$file" ] && [ -n "$marker" ] && [ -n "$content" ] || return 1
  printf -v qfile '%q' "$file"
  printf -v qmarker '%q' "$marker"
  printf -v qcontent '%q' "$content"
  run_as_developer "if ! /usr/bin/grep -qs -- $qmarker $qfile; then printf '%s\\n' $qcontent >> $qfile; fi"
}

# detect_libc — print gnu or musl only when ldd identifies the C library.
detect_libc() {
  local ldd_version
  command -v ldd >/dev/null 2>&1 || return 1
  ldd_version="$(ldd --version 2>&1 || true)"
  if grep -qi musl <<<"$ldd_version"; then
    printf 'musl\n'
  elif grep -Eqi 'glibc|gnu libc' <<<"$ldd_version"; then
    printf 'gnu\n'
  else
    return 1
  fi
}

# rustup_target_for MACHINE BITNESS LIBC [CPU_INFO] — pure target mapping,
# table-tested independently of the host. Unknown inputs fail closed.
rustup_target_for() {
  local machine="${1:-}" bitness="${2:-}" libc="${3:-}" cpu_info="${4:-}"
  local abi cpu
  case "$bitness" in 32|64) ;; *) return 1 ;; esac
  case "$libc" in gnu|musl) ;; *) return 1 ;; esac
  abi="$libc"

  case "$machine" in
    i386|i486|i586|i686|x86) cpu=i686 ;;
    x86_64|x86-64|x64|amd64) cpu=x86_64 ;;
    aarch64|arm64) cpu=aarch64 ;;
    armv6l) cpu=arm; abi=gnueabihf ;;
    armv7l|armv8l)
      [ -n "$cpu_info" ] || return 1
      abi=gnueabihf
      if grep -Eq 'neon|simd' <<<"$cpu_info"; then cpu=armv7; else cpu=arm; fi
      ;;
    arm|xscale) cpu=arm; abi=gnueabi ;;
    ppc) cpu=powerpc ;;
    ppc64) cpu=powerpc64 ;;
    ppc64le) cpu=powerpc64le ;;
    mips) cpu=mips ;;
    mipsel) cpu=mipsel ;;
    mips64) cpu=mips64; abi="${libc}abi64" ;;
    mips64el) cpu=mips64el; abi="${libc}abi64" ;;
    s390x) cpu=s390x ;;
    riscv64) cpu=riscv64gc ;;
    loongarch64) cpu=loongarch64 ;;
    *) return 1 ;;
  esac

  # uname reports the kernel CPU; account for a 32-bit userland where the
  # corresponding upstream installer also selects a different target.
  if [ "$bitness" = "32" ]; then
    case "$cpu" in
      x86_64) cpu=i686 ;;
      aarch64)
        [ -n "$cpu_info" ] || return 1
        abi=gnueabihf
        if grep -Eq 'neon|simd' <<<"$cpu_info"; then cpu=armv7; else cpu=arm; fi
        ;;
      powerpc64) cpu=powerpc; abi="$libc" ;;
      mips64) cpu=mips; abi="$libc" ;;
      mips64el) cpu=mipsel; abi="$libc" ;;
      powerpc64le|riscv64gc) return 1 ;;
    esac
  fi

  printf '%s-unknown-linux-%s\n' "$cpu" "$abi"
}

# detect_rustup_target — gather host facts or fail; never guess bitness, libc,
# or ARM capabilities. Explicit reviewed overrides cover unknown platforms.
detect_rustup_target() {
  local machine bitness libc cpu_info=""
  [ "$(uname -s)" = "Linux" ] || return 1
  machine="$(uname -m)" || return 1
  bitness="$(getconf LONG_BIT 2>/dev/null)" || return 1
  libc="$(detect_libc)" || return 1
  case "$machine" in
    armv7l|armv8l)
      cpu_info="$(cat /proc/cpuinfo 2>/dev/null)" || return 1
      [ -n "$cpu_info" ] || return 1
      ;;
    aarch64|arm64)
      if [ "$bitness" = "32" ]; then
        cpu_info="$(cat /proc/cpuinfo 2>/dev/null)" || return 1
        [ -n "$cpu_info" ] || return 1
      fi
      ;;
  esac
  rustup_target_for "$machine" "$bitness" "$libc" "$cpu_info"
}

# opencode_archive_for ARCH LIBC CPU_FLAGS — pure OpenCode asset selection.
# x64 requires readable CPU flags and Bun's mandatory instruction sets.
opencode_archive_for() {
  local arch="${1:-}" libc="${2:-}" cpu_flags="${3:-}" musl="" baseline=""
  case "$arch" in x64|arm64) ;; *) return 1 ;; esac
  case "$libc" in
    gnu) musl="" ;;
    musl) musl=-musl ;;
    *) return 1 ;;
  esac

  if [ "$arch" = "x64" ]; then
    [ -n "$cpu_flags" ] || return 1
    if ! grep -qw sse4_2 <<<"$cpu_flags" || ! grep -qw popcnt <<<"$cpu_flags"; then
      printf 'OpenCode requires SSE4.2 and POPCNT on x86-64\n' >&2
      return 1
    fi
    if ! grep -qwi avx2 <<<"$cpu_flags"; then baseline=-baseline; fi
  fi

  printf 'opencode-linux-%s%s%s.tar.gz\n' "$arch" "$baseline" "$musl"
}

# detect_opencode_archive — gather host facts or fail; explicit OPENCODE_ARCHIVE
# is required when the platform or CPU capabilities cannot be determined.
detect_opencode_archive() {
  local machine arch libc cpu_flags=""
  [ "$(uname -s)" = "Linux" ] || return 1
  machine="$(uname -m)" || return 1
  case "$machine" in
    x86_64|x86-64|x64|amd64) arch=x64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) return 1 ;;
  esac
  libc="$(detect_libc)" || return 1
  if [ "$arch" = "x64" ]; then
    cpu_flags="$(grep -m1 '^flags' /proc/cpuinfo 2>/dev/null)" || return 1
    [ -n "$cpu_flags" ] || return 1
  fi
  opencode_archive_for "$arch" "$libc" "$cpu_flags"
}
