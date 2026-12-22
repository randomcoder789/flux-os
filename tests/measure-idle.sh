#!/usr/bin/env bash
# Measure idle memory and boot timings on a real installed Flux system.
# Run as the desktop user after login, with no extra apps open:
#   bash tests/measure-idle.sh
set -euo pipefail
TARGET_MIB="${TARGET_MIB:-600}"
STRETCH_MIB=450
SAMPLE=30
if [ "${1:-}" = "--no-sleep" ]; then SAMPLE=0; fi

if [ "$SAMPLE" -gt 0 ]; then
  echo "Waiting $SAMPLE seconds for the desktop to settle..."
  sleep "$SAMPLE"
fi

# Memory used excludes page cache and buffers, so the number shows real app use.
meminfo_kb() { awk -v k="$1:" '$1 == k {print $2; exit}' /proc/meminfo; }
total_kb="$(meminfo_kb MemTotal)"
free_kb="$(meminfo_kb MemFree)"
buffers_kb="$(meminfo_kb Buffers)"
cached_kb="$(meminfo_kb Cached)"
avail_kb="$(meminfo_kb MemAvailable)"
used_mib="$(( (total_kb - free_kb - buffers_kb - cached_kb) / 1024 ))"
avail_mib="$(( avail_kb / 1024 ))"
total_mib="$(( total_kb / 1024 ))"
cache_mib="$(( (buffers_kb + cached_kb) / 1024 ))"
zram="$(swapon --show=NAME,SIZE --noheadings 2>/dev/null | tr '\n' ' ' || true)"

echo "Memory used: ${used_mib} MiB of ${total_mib} MiB (free $(( free_kb / 1024 )) MiB, cache ${cache_mib} MiB, available ${avail_mib} MiB)"
echo "FLUX_IDLE_USED_MIB=${used_mib}"
echo "Swap devices: ${zram:-none}"

status=0
if [ "$used_mib" -le "$STRETCH_MIB" ]; then
  echo "RESULT: PASS (stretch target <= ${STRETCH_MIB} MiB)"
elif [ "$used_mib" -le "$TARGET_MIB" ]; then
  echo "RESULT: PASS (target <= ${TARGET_MIB} MiB)"
else
  echo "RESULT: FAIL (target <= ${TARGET_MIB} MiB, stretch <= ${STRETCH_MIB} MiB)" >&2
  status=1
fi

echo
echo "Top memory users:"
ps -eo rss,comm --sort=-rss | head -12 | awk '{printf "  %6d KiB  %s\n", $1, $2}'

echo
echo "Boot timings:"
systemd-analyze 2>/dev/null || true
echo "Time from greetd start to shell (journal, if available):"
journalctl -b -u greetd --no-pager 2>/dev/null | tail -8 || true
echo
echo "Greeter target: installed -> greeter <= 20 s; login -> shell <= 5 s."
echo "Check with: systemd-analyze; journalctl -b -u greetd; loginctl show-session \$(loginctl | awk '/tty|seat/ {print \$1; exit}')"
exit "$status"
