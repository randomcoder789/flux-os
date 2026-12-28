#!/usr/bin/env bash
# archiso profile for the Flux live USB. UEFI only, linux-surface kernel.
# shellcheck shell=bash disable=SC2034
iso_name="flux-os"
iso_label="FLUX_OS"
iso_publisher="Flux contributors"
iso_application="Flux OS live installer"
iso_version="${FLUX_VERSION:-0.1.0}"
install_dir="flux"
bootmodes=('uefi.systemd-boot')
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'xz' '-Xbcj' 'x86' '-Xdict-size' '100%' '-b' '1M')
# archiso copies the profile airootfs with --no-preserve=mode, so every
# executable file in the live image must be listed here. Without an entry the
# file is 0644 in the ISO and the desktop autostart cannot run it.
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/etc/sudoers.d/10-flux-live"]="0:0:440"
  ["/root"]="0:0:750"
  ["/usr/local/bin/flux-install-boot"]="0:0:755"
  ["/usr/local/bin/flux-boot-install"]="0:0:755"
  ["/usr/local/bin/flux-installer-launch"]="0:0:755"
  ["/usr/local/bin/flux-kbd-detect"]="0:0:755"
  ["/usr/local/bin/flux-keyboard"]="0:0:755"
  ["/usr/local/bin/flux-battery-check"]="0:0:755"
  ["/usr/local/bin/flux-wifi"]="0:0:755"
  ["/usr/local/bin/flux-wifi-menu"]="0:0:755"
  ["/etc/flux/live/xinitrc"]="0:0:755"
  ["/etc/xdg/openbox/autostart"]="0:0:755"
  ["/etc/calamares-test/run-test.sh"]="0:0:755"
)
