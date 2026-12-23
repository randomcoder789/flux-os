#!/usr/bin/env bash
# Flux RAM under real loads (run in the QEMU test as root, after idle measure).
#
# Scenarios:
#   browser5      Flux Browser with 5 local tabs
#   office_files  Flux Office (essay) and Flux Files open
#   mixed         Browser with 3 tabs + Flux Office + Flux Files + Flux Camera
#
# Before each measurement the page cache is dropped and memory used is
# counted as MemTotal - MemFree - Buffers - Cached (real app use).
set -uo pipefail

USER_NAME="${FLUX_LOAD_USER:-matt}"
HOME_DIR="/home/$USER_NAME"
RUNTIME="${FLUX_LOAD_RUNTIME:-/run/user/$(id -u "$USER_NAME" 2>/dev/null || echo 1000)}"
WORK="${FLUX_LOAD_DIR:-/tmp/flux-load}"
APPS="flux-browser|flux-office|flux-files|flux-camera|quickshell|niri|foot"

mkdir -p "$WORK"
for i in 1 2 3 4 5; do
  cat > "$WORK/tab$i.html" <<EOF
<!doctype html><html><head><title>Flux load tab $i</title></head>
<body><h1>Flux Browser tab $i</h1>
<p>Local test page for the RAM load check. Paragraph $i of five.</p>
$(printf '<p>Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua.</p>\n%.0s' 1 2 3 4 5 6 7 8)
</body></html>
EOF
done
ESSAY="$WORK/essay.docx"
if [ ! -f "$ESSAY" ]; then
  runuser -u "$USER_NAME" -- env HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" \
    /usr/local/bin/flux-decoy make-essay "$ESSAY" >/dev/null 2>&1 || true
fi

as_user() {
  runuser -u "$USER_NAME" -- env HOME="$HOME_DIR" XDG_RUNTIME_DIR="$RUNTIME" \
    XDG_CONFIG_HOME="$HOME_DIR/.config" XDG_CACHE_HOME="$HOME_DIR/.cache" \
    XDG_DATA_HOME="$HOME_DIR/.local/share" WAYLAND_DISPLAY=wayland-1 \
    XDG_SESSION_TYPE=wayland QT_QPA_PLATFORM=wayland "$@" >/dev/null 2>&1 &
}

stop_apps() {
  for p in flux-browser flux-office flux-files flux-camera; do
    pkill -u "$USER_NAME" -x "$p" >/dev/null 2>&1 || true
  done
  sleep 2
}

measure() {
  local label="$1"
  sync
  echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
  local total free buffers cached used
  total="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
  free="$(awk '/^MemFree:/ {print $2}' /proc/meminfo)"
  buffers="$(awk '/^Buffers:/ {print $2}' /proc/meminfo)"
  cached="$(awk '/^Cached:/ {print $2}' /proc/meminfo)"
  used="$(( (total - free - buffers - cached) / 1024 ))"
  echo "=== load: $label ==="
  echo "Memory used: ${used} MiB of $(( total / 1024 )) MiB (cache dropped before reading)"
  echo "Swap: $(swapon --show=NAME,SIZE,USED --noheadings 2>/dev/null | tr '\n' ' ' || true)"
  echo "Top processes (RSS in MiB):"
  ps -eo rss=,comm= --sort=-rss | head -12 | awk '{printf "  %7.1f MiB  %s\n", $1/1024, $2}'
  echo "Key apps (summed by command):"
  ps -eo rss=,comm= | awk '{sum[$2]+=$1} END {for (k in sum) print sum[k]/1024, k}' | sort -rn | \
    awk -v pat="^($APPS)$" '$2 ~ pat {printf "  %-16s %7.1f MiB\n", $2, $1}'
  echo
}

echo "Flux RAM load report (8 GiB VM, no network, page cache dropped before each read)"
echo "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

# 1. Browser with 5 tabs.
as_user /usr/bin/flux-browser "file://$WORK/tab1.html" "file://$WORK/tab2.html" \
  "file://$WORK/tab3.html" "file://$WORK/tab4.html" "file://$WORK/tab5.html"
sleep 12
measure "Flux Browser with 5 tabs"
stop_apps

# 2. Flux Office and Flux Files open.
as_user /usr/bin/flux-office "$ESSAY"
as_user /usr/bin/flux-files "$HOME_DIR"
sleep 8
measure "Flux Office (essay) + Flux Files"
stop_apps

# 3. Mixed load.
as_user /usr/bin/flux-browser "file://$WORK/tab1.html" "file://$WORK/tab2.html" "file://$WORK/tab3.html"
as_user /usr/bin/flux-office "$ESSAY"
as_user /usr/bin/flux-files "$WORK"
as_user /usr/bin/flux-camera
sleep 10
measure "Mixed: Browser 3 tabs + Flux Office + Flux Files + Flux Camera"
stop_apps
echo "FLUX_LOAD_DONE"
