#!/usr/bin/env bash
# Build the Flux live/installer ISO.
#
# Usage:
#   tools/build-iso.sh              # on an up-to-date Arch host, as root
#   tools/build-iso.sh              # on Windows/macOS with podman or docker
#   FLUX_IN_CONTAINER=1 tools/build-iso.sh   # inside a privileged Arch container
#
# Output: out/flux-os-<version>-x86_64.iso and its .sha256 file.
set -euo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/build-iso.sh"
FLUX_ROOT="$(cd "$(dirname "$SELF")/.." && pwd)"

# -- Host path: start an Arch container when needed --------------------------
if [ "${FLUX_IN_CONTAINER:-0}" != "1" ]; then
  if [ "$(id -u)" -eq 0 ] && command -v pacman >/dev/null 2>&1 && command -v mkarchiso >/dev/null 2>&1; then
    : # Already on an Arch host with archiso installed; run below.
  else
    RT=""
    for c in podman docker; do
      if command -v "$c" >/dev/null 2>&1; then RT="$c"; break; fi
    done
    [ -n "$RT" ] || {
      echo "build-iso.sh: no podman or docker found, and this is not an Arch host with archiso." >&2
      echo "Run this from GitHub Actions or from an Arch Linux machine." >&2
      exit 1
    }
    mkdir -p "$FLUX_ROOT/out" "$FLUX_ROOT/build"
    echo "build-iso.sh: starting Arch build container with $RT (this downloads packages and can take a while)"
    exec "$RT" run --rm --privileged \
      -v "$FLUX_ROOT:/work" -w /work \
      -e FLUX_IN_CONTAINER=1 \
      archlinux:base-devel \
      bash /work/tools/build-iso.sh
  fi
fi

# -- Inside the build environment -------------------------------------------
# shellcheck source=tools/lib.sh
. "$(cd "$(dirname "$SELF")" && pwd)/lib.sh"

need_root
need_cmd pacman

log "installing build tools"
pacman -Sy --noconfirm --needed base-devel git archiso sudo squashfs-tools
need_cmd mkarchiso
need_cmd git
need_cmd sudo

log "step 1/4: AUR packages"
"$FLUX_ROOT/tools/build-aur.sh"

log "step 2/4: installed root filesystem and rootfs.squashfs"
"$FLUX_ROOT/tools/build-rootfs.sh"

log "step 3/4: staging the archiso profile"
STAGE="$BUILD_DIR/iso-profile"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -a "$FLUX_ROOT/profiles/flux/." "$STAGE/"

# Calamares configuration is copied only into the live image.
mkdir -p "$STAGE/airootfs/etc/calamares"
cp -a "$FLUX_ROOT/installer/calamares/." "$STAGE/airootfs/etc/calamares/"
# Calamares 3.4 stops at once if a branding key (for example the top-level
# slideshow) or the slideshow file is missing. Check the staged live copy here.
python3 "$FLUX_ROOT/tests/check-branding.py" "$STAGE/airootfs/etc/calamares/branding/flux"
[ -f "$STAGE/airootfs/etc/calamares/branding/flux/show.qml" ] || die "Calamares slideshow show.qml was not copied into the live image"
# CI-only installer test config: real configs with the unattended overrides.
# Used only when the kernel command line has flux.installer_test=1 (see
# profiles/flux/airootfs/usr/local/bin/flux-installer-launch).
mkdir -p "$STAGE/airootfs/etc/calamares-test"
cp -a "$FLUX_ROOT/installer/calamares-test/." "$STAGE/airootfs/etc/calamares-test/"
[ -x "$STAGE/airootfs/etc/calamares-test/run-test.sh" ] || chmod 0755 "$STAGE/airootfs/etc/calamares-test/run-test.sh"
mkdir -p "$STAGE/airootfs/usr/local/bin"
[ -f "$STAGE/airootfs/usr/local/bin/flux-installer-launch" ] || die "live image is missing usr/local/bin/flux-installer-launch"
cp -f "$FLUX_ROOT/rootfs/usr/local/bin/flux-install-boot" "$STAGE/airootfs/usr/local/bin/"
cp -f "$FLUX_ROOT/rootfs/usr/local/bin/flux-boot-install" "$STAGE/airootfs/usr/local/bin/"
cp -f "$FLUX_ROOT/rootfs/usr/local/bin/flux-wifi" "$STAGE/airootfs/usr/local/bin/"
cp -f "$FLUX_ROOT/rootfs/usr/local/bin/flux-wifi-menu" "$STAGE/airootfs/usr/local/bin/"
# Flux touch keyboard in the live image (detector, switch, battery warning).
cp -f "$FLUX_ROOT/rootfs/usr/local/bin/flux-kbd-detect" "$STAGE/airootfs/usr/local/bin/"
cp -f "$FLUX_ROOT/rootfs/usr/local/bin/flux-keyboard" "$STAGE/airootfs/usr/local/bin/"
cp -f "$FLUX_ROOT/rootfs/usr/local/bin/flux-battery-check" "$STAGE/airootfs/usr/local/bin/"
chmod 0755 "$STAGE/airootfs/usr/local/bin/"* "$STAGE/airootfs/root/customize_airootfs.sh"

mkdir -p "$STAGE/airootfs/usr/share/flux" "$STAGE/airootfs/etc/pacman.d"
cp -f "$BUILD_DIR/rootfs.squashfs" "$STAGE/airootfs/usr/share/flux/rootfs.squashfs"
cp -f "$MIRRORLIST" "$STAGE/airootfs/etc/pacman.d/mirrorlist"

# Live image gets only the minimal live base + live tools, not the full
# installed desktop and Red tool stack (that lives in rootfs.squashfs).
# This keeps the live squashfs small while Calamares still unpacks the
# complete installed system from rootfs.squashfs.
list_packages "$FLUX_ROOT/packages/live-base.list" \
              "$FLUX_ROOT/packages/live.list" \
  | awk '!seen[$0]++' > "$STAGE/packages.x86_64"
[ -s "$STAGE/packages.x86_64" ] || die "live package list is empty"
# The installer needs these in the live image: the image unpack step
# (unsquashfs, rsync), Calamares Python modules (python), Calamares, and
# efibootmgr for flux-boot-install (adds the UEFI boot entry on the live system).
for pkg in calamares python rsync squashfs-tools efibootmgr; do
  grep -qx "$pkg" "$STAGE/packages.x86_64" || die "live package list is missing $pkg"
done
[ -s "$STAGE/airootfs/usr/share/flux/rootfs.squashfs" ] || die "live image is missing usr/share/flux/rootfs.squashfs"

write_build_pacman_conf
cp -f "$PACMAN_CONF" "$STAGE/pacman.conf"

log "step 4/4: building the ISO with mkarchiso (offline install, UEFI only)"
mkdir -p "$FLUX_ROOT/out" "$BUILD_DIR/work"
ISO_NAME="flux-os-${FLUX_VERSION:-0.1.0}-x86_64.iso"
rm -f "$FLUX_ROOT/out/$ISO_NAME" "$FLUX_ROOT/out/$ISO_NAME.sha256" "$FLUX_ROOT/out/flux-os.iso"

mkarchiso -C "$PACMAN_CONF" -D flux -L FLUX_OS -o "$FLUX_ROOT/out" -w "$BUILD_DIR/work" "$STAGE"

built_iso="$(find "$FLUX_ROOT/out" -maxdepth 1 -name 'flux-os-*.iso' -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2-)"
[ -n "$built_iso" ] && [ -f "$built_iso" ] || die "mkarchiso did not produce an ISO"
if [ "$built_iso" != "$FLUX_ROOT/out/$ISO_NAME" ]; then
  mv -f "$built_iso" "$FLUX_ROOT/out/$ISO_NAME"
fi
( cd "$FLUX_ROOT/out" && sha256sum "$ISO_NAME" > "$ISO_NAME.sha256" )
ln -sf "$ISO_NAME" "$FLUX_ROOT/out/flux-os.iso"

log "ISO ready: $FLUX_ROOT/out/$ISO_NAME"
cat "$FLUX_ROOT/out/$ISO_NAME.sha256"
