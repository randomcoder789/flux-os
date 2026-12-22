#!/usr/bin/env bash
# Build the AUR-only packages into a local pacman repository.
# Run inside the Arch build container as root: tools/build-aur.sh
set -euo pipefail
# shellcheck source=tools/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

need_root
need_cmd pacman
need_cmd git
need_cmd repo-add

log "preparing build user and keys"
id builder >/dev/null 2>&1 || useradd --create-home --shell /bin/bash builder
printf 'builder ALL=(ALL) NOPASSWD: ALL\n' > /etc/sudoers.d/flux-builder
chmod 440 /etc/sudoers.d/flux-builder

mkdir -p "$AUR_REPO"
chmod 755 /var/lib/flux
chown builder:builder "$AUR_REPO"
chmod 755 "$AUR_REPO"

# Host keyring: Arch keys plus the Surface Linux repository key.
pacman-key --init
pacman-key --populate archlinux
pacman-key --recv-keys 56C464BAAC421453 || warn "could not fetch the linux-surface key"
pacman-key --lsign-key 56C464BAAC421453 || warn "could not sign the linux-surface key"

# Local packages and the local repo are signed. Pacman requires signatures.
pacman -Sy --noconfirm --needed gnupg
if ! runuser -u builder -- env HOME=/home/builder gpg --batch --list-secret-keys flux-build@localhost >/dev/null 2>&1; then
  runuser -u builder -- env HOME=/home/builder gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key \
    "Flux Build <flux-build@localhost>" default default never
fi
BUILD_FPR="$(runuser -u builder -- env HOME=/home/builder gpg --batch --with-colons --list-keys flux-build@localhost | awk -F: '/^fpr:/{print $10; exit}')"
[ -n "$BUILD_FPR" ] || die "could not create the Flux build signing key"
runuser -u builder -- env HOME=/home/builder gpg --batch --armor --export "$BUILD_FPR" > /etc/flux-build-key.asc
pacman-key --add /etc/flux-build-key.asc >/dev/null
pacman-key --lsign-key "$BUILD_FPR" >/dev/null
mkdir -p /usr/share/flux
gpg --dearmor < /etc/flux-build-key.asc > /usr/share/flux/flux-build-key.gpg 2>/dev/null || cp /etc/flux-build-key.asc /usr/share/flux/flux-build-key.asc

log "refreshing pacman and installing build tools"
pacman -Sy --noconfirm --needed base-devel git archiso sudo python ldc liblphobos cmake ninja pkgconf qt6-base qt6-webengine libzip libxml2 sqlite gnupg

log "checking AUR package list and dependencies"
python "$FLUX_ROOT/tools/check-aur.py" "$FLUX_ROOT/packages/aur.list"

log "preflight: compiling local app sources"
"$FLUX_ROOT/tools/check-app-sources.sh"

mapfile -t AUR_PKGS < <(list_packages "$FLUX_ROOT/packages/aur.list")
[ "${#AUR_PKGS[@]}" -gt 0 ] || die "packages/aur.list is empty"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
chown builder:builder "$TMP"

# Stage our own apps in srcroot/. makepkg uses $startdir/src as its build
# workspace, and --cleanbuild deletes that folder; keeping the real sources
# in srcroot/ stops makepkg from deleting the app's src/ directory.
stage_local() {
  local src="$1"
  rm -rf "$TMP/$pkg"
  mkdir -p "$TMP/$pkg/srcroot"
  cp -a "$FLUX_ROOT/$src/." "$TMP/$pkg/srcroot/"
  cp -f "$FLUX_ROOT/$src/PKGBUILD" "$TMP/$pkg/PKGBUILD"
  rm -f "$TMP/$pkg/srcroot/PKGBUILD"
  chown -R builder:builder "$TMP/$pkg"
}

# Import validpgpkeys from an AUR PKGBUILD into the builder keyring before makepkg.
import_aur_pgp_keys() {
  local pkgbuild="$1"
  mapfile -t keys < <(python - "$pkgbuild" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding="utf-8", errors="ignore").read()
for match in re.finditer(r"validpgpkeys=\((.*?)\)", text, re.S):
    for key in re.findall(r"[0-9A-Fa-f]{16,40}", match.group(1)):
        print(key)
PY
)
  local key
  for key in "${keys[@]}"; do
    log "importing AUR signing key $key"
    runuser -u builder -- env HOME=/home/builder gpg --batch \
      --keyserver hkps://keyserver.ubuntu.com --recv-keys "$key" >/dev/null 2>&1 || \
      warn "could not import AUR signing key $key"
  done
}

# Make packages built earlier in this loop available to makepkg --syncdeps.
# Some AUR tools depend on other AUR packages from aur.list.
publish_local_repo() {
  shopt -s nullglob
  local pkgs=()
  for f in "$AUR_REPO"/*.pkg.tar.*; do
    [[ "$f" == *.sig ]] || pkgs+=("$f")
  done
  shopt -u nullglob
  [ "${#pkgs[@]}" -gt 0 ] || return 0
  runuser -u builder -- env HOME=/home/builder \
    repo-add --sign --key "$BUILD_FPR" "$AUR_REPO/flux-aur.db.tar.gz" "${pkgs[@]}" >/dev/null
  if ! grep -q '^\[flux-aur\]' /etc/pacman.conf; then
    printf '\n[flux-aur]\nSigLevel = Required TrustedOnly\nServer = file://%s\n' "$AUR_REPO" >> /etc/pacman.conf
  fi
  pacman -Sy --noconfirm >/dev/null
}

for pkg in "${AUR_PKGS[@]}"; do
  log "building package: $pkg"
  rm -rf "$TMP/$pkg"
  if [ "$pkg" = "flux-browser" ]; then
    # Flux Browser is our own source in browser/, not an AUR package.
    stage_local browser
  elif [ "$pkg" = "flux-office" ]; then
    # Flux Office is our own source in office/, not an AUR package.
    stage_local office
  elif [ "$pkg" = "flux-files" ]; then
    stage_local files
  elif [ "$pkg" = "flux-ai" ]; then
    stage_local ai
  elif [ "$pkg" = "flux-red" ]; then
    stage_local red
  else
    runuser -u builder -- git clone --depth 1 "https://aur.archlinux.org/$pkg.git" "$TMP/$pkg"
  fi

  # Flux safety patch: Calamares must never touch Windows or EFI partitions.
  if [ "$pkg" = "calamares" ]; then
    if grep -qE '^prepare\(\)' "$TMP/$pkg/PKGBUILD"; then
      die "calamares PKGBUILD already has a prepare() function; update the Flux safety patch"
    fi
    cat >> "$TMP/$pkg/PKGBUILD" <<EOF

prepare() {
  cd "\$srcdir/\${_pkgname}-\${pkgver}"
  python3 "$FLUX_ROOT/installer/calamares/flux-calamares-safety.py"
}
EOF
  fi

  if [ -f "$TMP/$pkg/PKGBUILD" ]; then
    import_aur_pgp_keys "$TMP/$pkg/PKGBUILD"
  fi

  runuser -u builder -- env HOME=/home/builder bash -lc \
    "cd '$TMP/$pkg' && makepkg --syncdeps --noconfirm --needed --cleanbuild --nocolor --sign --key '$BUILD_FPR'"
  shopt -s nullglob
  built=("$TMP/$pkg"/*.pkg.tar.*)
  shopt -u nullglob
  [ "${#built[@]}" -gt 0 ] || die "makepkg produced no package for $pkg"
  cp -f "${built[@]}" "$AUR_REPO/"
  # Remove debug packages if the AUR PKGBUILD produced any.
  rm -f "$AUR_REPO"/*-debug-*.pkg.tar.* 2>/dev/null || true
  publish_local_repo
done

log "publishing local repository at $AUR_REPO"
publish_local_repo

ls -lh "$AUR_REPO"
log "AUR build complete"
