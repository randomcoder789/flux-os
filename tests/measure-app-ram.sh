#!/usr/bin/env bash
# Per-app memory report for an installed Flux system.
# Run as the desktop user:  bash /usr/share/flux/tests/measure-app-ram.sh
#
# Prints total memory, zram swap, and the top memory users with RSS in MiB.
# RSS counts shared pages in every process, so it is a ranking, not a sum.
set -euo pipefail

used="$(free -m | awk '/^Mem:/ {print $3}')"
total="$(free -m | awk '/^Mem:/ {print $2}')"
avail="$(free -m | awk '/^Mem:/ {print $7}')"
swapon --show=NAME,TYPE,SIZE,USED --noheadings 2>/dev/null | sed 's/^/  /' || true

echo "Memory used: ${used} MiB of ${total} MiB (available ${avail} MiB)"
echo
echo "Top memory processes (RSS in MiB):"
printf '  %-8s %-8s %-10s %s\n' "PID" "RSS_MIB" "USER" "COMMAND"
ps -eo pid=,rss=,user=,comm= --sort=-rss | head -20 | \
  awk '{printf "  %-8s %-8.1f %-10s %s\n", $1, $2/1024, $3, $4}'
echo
echo "Per-application total (same command name summed):"
ps -eo rss=,comm= --sort=-rss | \
  awk '{sum[$2]+=$1; n[$2]++} END {for (k in sum) printf "%.1f %s %d\n", sum[k]/1024, k, n[k]}' | \
  sort -rn | head -10 | \
  while read -r mib comm procs; do
    printf '  %-28s %8s MiB  (%s processes)\n' "$comm" "$mib" "$procs"
  done
echo
echo "For a settled idle number, run: bash /usr/share/flux/tests/measure-idle.sh"
echo "For a snapshot with boot time and zram details, run: flux perf"
