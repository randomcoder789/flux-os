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
pacman -Sy --noconfirm --needed base-devel git archiso sudo python ldc liblphobos cmake ninja pkgconf qt6-base libzip libxml2 sqlite gnupg

mapfile -t AUR_PKGS < <(list_packages "$FLUX_ROOT/packages/aur.list")
[ "${#AUR_PKGS[@]}" -gt 0 ] || die "packages/aur.list is empty"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
chown builder:builder "$TMP"

for pkg in "${AUR_PKGS[@]}"; do
  log "building package: $pkg"
  rm -rf "$TMP/$pkg"
  if [ "$pkg" = "flux-browser" ]; then
    # Flux Browser is our own source in browser/, not an AUR package.
    cp -a "$FLUX_ROOT/browser" "$TMP/$pkg"
    chown -R builder:builder "$TMP/$pkg"
  elif [ "$pkg" = "flux-office" ]; then
    # Flux Office is our own source in office/, not an AUR package.
    cp -a "$FLUX_ROOT/office" "$TMP/$pkg"
    chown -R builder:builder "$TMP/$pkg"
  elif [ "$pkg" = "flux-files" ]; then
    cp -a "$FLUX_ROOT/files" "$TMP/$pkg"
    chown -R builder:builder "$TMP/$pkg"
  elif [ "$pkg" = "flux-ai" ]; then
    cp -a "$FLUX_ROOT/ai" "$TMP/$pkg"
    chown -R builder:builder "$TMP/$pkg"
  elif [ "$pkg" = "flux-red" ]; then
    cp -a "$FLUX_ROOT/red" "$TMP/$pkg"
    chown -R builder:builder "$TMP/$pkg"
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

  runuser -u builder -- env HOME=/home/builder bash -lc \
    "cd '$TMP/$pkg' && makepkg --syncdeps --noconfirm --needed --cleanbuild --nocolor --sign --key '$BUILD_FPR'"
  shopt -s nullglob
  built=("$TMP/$pkg"/*.pkg.tar.*)
  shopt -u nullglob
  [ "${#built[@]}" -gt 0 ] || die "makepkg produced no package for $pkg"
  cp -f "${built[@]}" "$AUR_REPO/"
  # Remove debug packages if the AUR PKGBUILD produced any.
  rm -f "$AUR_REPO"/*-debug-*.pkg.tar.* 2>/dev/null || true
done

log "publishing local repository at $AUR_REPO"
rm -f "$AUR_REPO"/flux-aur.db "$AUR_REPO"/flux-aur.files
shopt -s nullglob
repo_pkgs=("$AUR_REPO"/*.pkg.tar.*)
[ "${#repo_pkgs[@]}" -gt 0 ] || die "no built AUR packages found"
runuser -u builder -- env HOME=/home/builder repo-add --sign --key "$BUILD_FPR" "$AUR_REPO/flux-aur.db.tar.gz" "${repo_pkgs[@]}"
shopt -u nullglob

ls -lh "$AUR_REPO"
log "AUR build complete"
