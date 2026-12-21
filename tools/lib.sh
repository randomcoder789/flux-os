#!/usr/bin/env bash
# Shared helpers for Flux build scripts. Source this file; do not run it.

set -euo pipefail

FLUX_ROOT="${FLUX_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
BUILD_DIR="${FLUX_BUILD_DIR:-$FLUX_ROOT/build}"
AUR_REPO="${FLUX_AUR_REPO:-/var/lib/flux/aur-repo}"
PACMAN_CONF="$BUILD_DIR/pacman.conf"
MIRRORLIST="/etc/pacman.d/mirrorlist"

log()  { printf '\n[flux-build] %s\n' "$*"; }
warn() { printf '[flux-build] warning: %s\n' "$*" >&2; }
die()  { printf '[flux-build] error: %s\n' "$*" >&2; exit 1; }

need_root() { [ "$(id -u)" -eq 0 ] || die "run as root (or inside the build container)"; }
need_cmd()  { command -v "$1" >/dev/null 2>&1 || die "missing command: $1"; }

# Print packages from list files: drop comments and blank lines, trim spaces.
list_packages() {
  local file
  for file in "$@"; do
    [ -r "$file" ] || die "missing package list: $file"
    sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$file"
  done
}

# Import the linux-surface signing key into the current (or given) keyring.
import_surface_key() {
  local chroot="${1:-}"
  local cmd=(pacman-key --recv-keys 56C464BAAC421453)
  if [ -n "$chroot" ]; then
    arch-chroot "$chroot" pacman-key --recv-keys 56C464BAAC421453
    arch-chroot "$chroot" pacman-key --lsign-key 56C464BAAC421453
  else
    "${cmd[@]}"
    pacman-key --lsign-key 56C464BAAC421453
  fi
}

# Build the pacman config used for pacstrap and mkarchiso.
write_build_pacman_conf() {
  mkdir -p "$BUILD_DIR"
  cp "$FLUX_ROOT/packages/pacman-build.conf" "$PACMAN_CONF"
  # The container mirrorlist is the one pacman reads via Include. Make sure it exists.
  [ -s "$MIRRORLIST" ] || die "missing $MIRRORLIST"
  mkdir -p "$AUR_REPO"
}
