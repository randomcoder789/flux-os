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
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/etc/sudoers.d/10-flux-live"]="0:0:440"
  ["/root"]="0:0:750"
  ["/usr/local/bin/flux-install-boot"]="0:0:755"
  ["/usr/local/bin/flux-boot-install"]="0:0:755"
  ["/etc/flux/live/xinitrc"]="0:0:755"
)
