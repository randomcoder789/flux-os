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
pacman -Sy --noconfirm --needed base-devel git archiso sudo python ldc liblphobos cmake ninja pkgconf qt6-base qt6-webengine qt6-multimedia libzip libxml2 sqlite gnupg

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
  elif [ "$pkg" = "flux-camera" ]; then
    stage_local camera
  elif [ "$pkg" = "flux-monitor" ]; then
    stage_local monitor
  elif [ "$pkg" = "flux-code" ]; then
    stage_local code
  else
    runuser -u builder -- git clone --depth 1 "https://aur.archlinux.org/$pkg.git" "$TMP/$pkg"
  fi

  # The AUR python-aiomultiprocess is still 0.9.0, whose old flit metadata
  # no longer builds with flit_core 4. Use upstream 0.9.1 and allow flit_core 4.
  if [ "$pkg" = "python-aiomultiprocess" ]; then
    python - "$TMP/$pkg/PKGBUILD" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
for old, new in (
    ("pkgver=0.9.0", "pkgver=0.9.1"),
    ("git+$url.git#tag=abaf2dbafa5582d80645eb0e40da4bc8a1c751a1?signed", "git+$url.git#tag=v$pkgver?signed"),
    ("9A24B14A6239AA5A450708B671FCFA26C45D960E", "C70030BE32120055ADDDB54A92832FAD4EE51BC2"),
):
    if old not in text:
        raise SystemExit("python-aiomultiprocess PKGBUILD changed; update the Flux 0.9.1 patch")
    text = text.replace(old, new, 1)
needle = "\tgit -C $_pkgname clean -dfx\n"
if needle not in text:
    raise SystemExit("python-aiomultiprocess prepare() changed; update the Flux 0.9.1 patch")
text = text.replace(
    needle,
    needle + "\tsed -i 's/flit_core >=2,<4/flit_core >=2/' \"$_pkgname/pyproject.toml\"\n",
    1,
)
open(path, "w", encoding="utf-8", newline="\n").write(text)
PY
  fi

  # The AUR ffuf package is still on 2.1.0. Use the current upstream 2.3.0.
  if [ "$pkg" = "ffuf" ]; then
    python - "$TMP/$pkg/PKGBUILD" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
for old, new in (
    ("pkgver=2.1.0", "pkgver=2.3.0"),
    ("52d3daf5b97528a74b7b3305decd4bb01a553a8f18d39fc107ebc15dc3113de7", "cdb2e58259f380862850eba587f71a9dc1738fb5edc1ea60414fae30fd0ed4f2"),
):
    if old not in text:
        raise SystemExit("ffuf PKGBUILD changed; update the Flux 2.3.0 patch")
    text = text.replace(old, new, 1)
open(path, "w", encoding="utf-8", newline="\n").write(text)
PY
  fi

  # theHarvester needs flit_core 4 support and the flit backend at build time.
  if [ "$pkg" = "theharvester-git" ]; then
    python - "$TMP/$pkg/PKGBUILD" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old_deps = "makedepends=(git python-{build,installer,wheel} python-setuptools)"
new_deps = "makedepends=(git python-{build,installer,wheel} python-setuptools python-flit-core)"
old_build = "\tcd $pkgname\n\tpython -m build -wn\n"
new_build = "\tcd $pkgname\n\tsed -i '/flit_core/s/,<4//' pyproject.toml\n\tpython -m build -wn\n"
for old, new in ((old_deps, new_deps), (old_build, new_build)):
    if old not in text:
        raise SystemExit("theharvester-git PKGBUILD changed; update the Flux flit patch")
    text = text.replace(old, new, 1)
open(path, "w", encoding="utf-8", newline="\n").write(text)
PY
  fi

  # Codeberg's release download endpoint often answers with HTTP 504. Build
  # from the Codeberg archive of the same tag instead: it has the same files,
  # but a different checksum and the top directory has no version suffix.
  if [ "$pkg" = "calamares" ]; then
    python - "$TMP/$pkg/PKGBUILD" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
for old, new in (
    ('"$_pkgname-$pkgver.$_pkgext"::"$url/releases/download/v$pkgver/$_pkgname-$pkgver.$_pkgext"',
     '"$_pkgname-$pkgver.$_pkgext"::"$url/archive/v$pkgver.tar.gz"'),
    ("733bbbb00dc9f84874bd5c22960952f317ea2537565431179fa2152b2fbfdccc",
     "4e9bfa5e6fe50cb302d665bca98f9bdae71ff354ec8841f115773b386734fdc1"),
    ('local _pkgsrc_dir="$srcdir/$_pkgname-$pkgver"', 'local _pkgsrc_dir="$srcdir/$_pkgname"'),
):
    if old not in text:
        raise SystemExit("calamares PKGBUILD changed; update the Flux archive source patch")
    text = text.replace(old, new, 1)
open(path, "w", encoding="utf-8", newline="\n").write(text)
PY
  fi

  # Flux safety patch: Calamares must never touch Windows or EFI partitions.
  if [ "$pkg" = "calamares" ]; then
    if grep -qE '^prepare\(\)' "$TMP/$pkg/PKGBUILD"; then
      die "calamares PKGBUILD already has a prepare() function; update the Flux safety patch"
    fi
    cat >> "$TMP/$pkg/PKGBUILD" <<EOF

prepare() {
  cd "\$srcdir/\${_pkgname}"
  python3 "$FLUX_ROOT/installer/calamares/flux-calamares-safety.py"
}
EOF
  fi

  if [ -f "$TMP/$pkg/PKGBUILD" ]; then
    import_aur_pgp_keys "$TMP/$pkg/PKGBUILD"
  fi

  # Retry makepkg up to 3 times: source downloads (for example from
  # Codeberg) sometimes fail with a transient HTTP error. Sources that
  # were already downloaded are reused on the next attempt.
  attempt=1
  until runuser -u builder -- env HOME=/home/builder bash -lc \
    "cd '$TMP/$pkg' && makepkg --syncdeps --noconfirm --needed --cleanbuild --nocolor --sign --key '$BUILD_FPR'"; do
    [ "$attempt" -lt 3 ] || die "makepkg failed for $pkg after $attempt attempts"
    warn "makepkg failed for $pkg (attempt $attempt), retrying in 10s"
    attempt=$((attempt + 1))
    sleep 10
  done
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
