#!/usr/bin/env bash
# Test the flux-wifi helper with a stub iwctl. No Wi-Fi hardware needed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIFI="$ROOT/rootfs/usr/local/bin/flux-wifi"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "test-wifi: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-wifi: ok: $*"; }

BIN="$TMP/bin"
mkdir -p "$BIN" "$TMP/calls"
printf 'on\n' > "$TMP/powered"
printf 'connected\n' > "$TMP/state"
cat > "$BIN/iwctl" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >> "$TMP/calls/iwctl"
state="\$(cat "$TMP/state")"
powered="\$(cat "$TMP/powered")"
case "\$*" in
  "device list")
    printf 'Devices\\nName Address Powered Adapter Mode\\nwlan0 aa:bb on phy0 station\\n' ;;
  "device wlan0 show")
    printf 'Device: wlan0\\nPowered %s\\n' "\$powered" ;;
  "device wlan0 set-property Powered off")
    printf 'off\\n' > "$TMP/powered" ;;
  "device wlan0 set-property Powered on")
    printf 'on\\n' > "$TMP/powered" ;;
  "station wlan0 show")
    printf 'Station: wlan0\\nState %s\\n' "\$state"
    if [ "\$state" = connected ]; then
      printf 'Connected network HomeNet\\n'
    fi ;;
  "station wlan0 get-networks")
    printf 'Network name Security Signal\\n--------------------------------\\n'
    printf '> HomeNet psk ****\\n  Cafe open ***\\n  School 8021x **\\n' ;;
  "station wlan0 scan")
    : ;;
  *"--passphrase secret station wlan0 connect HomeNet")
    printf 'connected\\n' > "$TMP/state" ;;
  "station wlan0 connect Cafe")
    printf 'connected\\n' > "$TMP/state" ;;
  "station wlan0 disconnect")
    printf 'disconnected\\n' > "$TMP/state" ;;
  *"known-networks Cafe forget")
    printf 'forgot Cafe\\n' >> "$TMP/calls/iwctl" ;;
  *) echo "unknown iwctl args: \$*" >&2; exit 2 ;;
esac
EOF
chmod +x "$BIN/iwctl"

run_wifi() { PATH="$BIN:$PATH" FLUX_WIFI_LIBDIR="$TMP" bash "$WIFI" "$@"; }

run_wifi status | grep -q 'connected to HomeNet' || fail "status connected"
run_wifi list > "$TMP/list.out"
grep -qF '*:HomeNet:100:WPA2' "$TMP/list.out" || { cat "$TMP/list.out" >&2; fail "list connected network"; }
grep -qF ' :Cafe:75:--' "$TMP/list.out" || { cat "$TMP/list.out" >&2; fail "list open network"; }
grep -qF ' :School:50:WPA2 802.1X' "$TMP/list.out" || { cat "$TMP/list.out" >&2; fail "list enterprise network"; }
run_wifi list scan >/dev/null
grep -q 'station wlan0 scan' "$TMP/calls/iwctl" || fail "scan did not call iwctl scan"
ok "status and list parse iwd output"

if run_wifi connect HomeNet > "$TMP/connect.log" 2>&1; then fail "secured network connected with no password"; fi
grep -q 'Password required' "$TMP/connect.log" || fail "missing password message"
run_wifi connect HomeNet secret > /dev/null
grep -q -- '--passphrase secret station wlan0 connect HomeNet' "$TMP/calls/iwctl" || fail "password connect args"
run_wifi disconnect > /dev/null
run_wifi connect Cafe > /dev/null
run_wifi forget Cafe > /dev/null
grep -q 'known-networks Cafe forget' "$TMP/calls/iwctl" || fail "forget args"
if run_wifi enterprise School user pass > "$TMP/ent.log" 2>&1; then fail "enterprise connect should fail clearly"; fi
grep -q 'not supported' "$TMP/ent.log" || fail "enterprise message"
ok "connect, disconnect, forget and enterprise refusal work"

run_wifi radio off > /dev/null
[ "$(cat "$TMP/powered")" = off ] || fail "radio off"
run_wifi radio status | grep -q '^disabled$' || fail "radio status disabled"
run_wifi list | [ ! -s /dev/stdin ] || fail "list should be empty while radio is off"
run_wifi radio on > /dev/null
run_wifi radio status | grep -q '^enabled$' || fail "radio status enabled"
ok "radio on/off/status work"

echo "test-wifi: all tests passed"
