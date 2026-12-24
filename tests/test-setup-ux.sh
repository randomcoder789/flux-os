#!/usr/bin/env bash
# Tests for the setup and ease-of-use wave: Flux touch keyboard (detector,
# switch), local dictation, AI model picker, backup/restore, help handbook,
# welcome tour, battery check, Flux Link (QR, discovery, trusted devices,
# clipboard, inbox, resumable transfers, outbox) and the setup wiring.
# Runs on Linux and on Windows Git Bash with Python 3.11+.
# No pipefail here: many checks pipe a script into `grep -q`, which closes the pipe early.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PY="${PYTHON:-}"
if [ -z "$PY" ]; then
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys' >/dev/null 2>&1; then PY="$(command -v python3)"; else PY="$(command -v python)"; fi
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
pass() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*" >&2; fail=1; }

mkdir -p "$TMP/bin" "$TMP/home" "$TMP/input"
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$PY" > "$TMP/bin/python3"
chmod +x "$TMP/bin/python3"
BIN="$ROOT/rootfs/usr/local/bin"
export PATH="$TMP/bin:$BIN:$PATH"
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_RUNTIME_DIR="$TMP/run"
mkdir -p "$XDG_CONFIG_HOME/flux" "$XDG_CONFIG_HOME/niri" "$XDG_RUNTIME_DIR"
export FLUX_PREFS_BIN="$BIN/flux-prefs"
export FLUX_PREFS_FILE="$XDG_CONFIG_HOME/flux/prefs.json"
export FLUX_THEME_NO_APPLY=1
unset WAYLAND_DISPLAY DISPLAY FLUX_AI_PROVIDER FLUX_KEYBOARD_BACKEND FLUX_TOUR_PLAIN

# ── flux-kbd-detect: attached keyboards and the auto policy ────────────────
export FLUX_KBD_STATE_DIR="$TMP/kbd"
export FLUX_INPUT_DIR="$TMP/input"
cat > "$TMP/bin/kb-log" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$KBD_CALLS"
EOF
chmod +x "$TMP/bin/kb-log"
touch "$TMP/kbd-calls"
export KBD_CALLS="$TMP/kbd-calls"
export FLUX_KEYBOARD_BIN="$TMP/bin/kb-log"

FLUX_KBD_NO_BT=1 "$BIN/flux-kbd-detect" list | grep -q '^\[\]$' && pass "kbd-detect: no physical or virtual keyboard in an empty input dir" || bad "kbd-detect empty list"
FLUX_KBD_NO_BT=1 "$BIN/flux-kbd-detect" status | grep -q '^none:' && pass "kbd-detect status says none and keyboard on" || bad "kbd-detect status none"
FLUX_BT_CONNECTED=$'Logitech K380\nFlux AI Keyboard' "$BIN/flux-kbd-detect" list > "$TMP/kbd-list.json"
"$PY" - "$TMP/kbd-list.json" <<'PY' && pass "kbd-detect counts a connected Bluetooth keyboard and ignores the virtual Flux AI Keyboard" || bad "kbd-detect bluetooth list"
import json, sys
items = json.load(open(sys.argv[1]))
assert len(items) == 1, items
assert items[0]["kind"] == "bluetooth" and items[0]["name"] == "Logitech K380", items
PY
FLUX_BT_CONNECTED="Logitech K380" "$BIN/flux-kbd-detect" status | grep -qi 'attached: 1 keyboard(s): logitech k380 (bluetooth)' && pass "kbd-detect status lists the Bluetooth keyboard" || bad "kbd-detect status bluetooth"

: > "$KBD_CALLS"
FLUX_KBD_NO_BT=1 FLUX_KBD_NO_POLICY=1 "$BIN/flux-kbd-detect" watch --once
grep -q '"attached": false' "$FLUX_KBD_STATE_DIR/kbd-state.json" && pass "kbd-detect watch --once writes kbd-state.json (no keyboard)" || bad "kbd-detect state file"
# First run after a keyboard was attached (or a fresh boot) shows the keyboard.
rm -f "$FLUX_KBD_STATE_DIR/kbd-state.json"
: > "$KBD_CALLS"
FLUX_KBD_NO_BT=1 "$BIN/flux-kbd-detect" watch --once
grep -q 'show --auto' "$KBD_CALLS" && pass "kbd-detect auto policy asks for the keyboard when none is attached" || bad "kbd-detect policy show"
rm -f "$FLUX_KBD_STATE_DIR/kbd-state.json"
: > "$KBD_CALLS"
FLUX_BT_CONNECTED="Logitech K380" "$BIN/flux-kbd-detect" watch --once
grep -q 'hide --auto' "$KBD_CALLS" && pass "kbd-detect auto policy hides the keyboard when a Bluetooth keyboard connects" || bad "kbd-detect policy hide"
: > "$KBD_CALLS"
FLUX_BT_CONNECTED="Logitech K380" "$BIN/flux-prefs" set keyboard.mode never >/dev/null
FLUX_KBD_NO_BT=1 "$BIN/flux-kbd-detect" watch --once
grep -q 'hide --auto' "$KBD_CALLS" && pass "kbd-detect mode 'never' hides the keyboard" || bad "kbd-detect mode never"
FLUX_BT_CONNECTED="Logitech K380" "$BIN/flux-prefs" set keyboard.mode auto >/dev/null
rm -f "$FLUX_KBD_STATE_DIR/kbd-state.json"
: > "$KBD_CALLS"
FLUX_BT_CONNECTED="Logitech K380" "$BIN/flux-prefs" set keyboard.auto false >/dev/null
FLUX_KBD_NO_BT=1 "$BIN/flux-kbd-detect" watch --once
[ ! -s "$KBD_CALLS" ] && pass "kbd-detect keyboard.auto off does nothing" || bad "kbd-detect keyboard.auto off"
"$BIN/flux-prefs" set keyboard.auto true >/dev/null

# ── flux-keyboard: shell IPC backend, fallback and state ───────────────────
cat > "$TMP/bin/quickshell" <<'EOF'
#!/usr/bin/env bash
printf 'quickshell %s\n' "$*" >> "$QS_CALLS"
EOF
chmod +x "$TMP/bin/quickshell"
export QS_CALLS="$TMP/qs-calls"
touch "$QS_CALLS"
export FLUX_KEYBOARD_BACKEND=shell
"$BIN/flux-keyboard" show
grep -q 'ipc call keyboard-overlay show' "$QS_CALLS" && [ "$(cat "$XDG_RUNTIME_DIR/flux/kbd-visible")" = "1" ] && pass "flux-keyboard show calls the shell keyboard-overlay IPC" || bad "flux-keyboard show"
"$BIN/flux-keyboard" status | grep -q 'backend=shell visible=yes' && pass "flux-keyboard status shows backend and visible state" || bad "flux-keyboard status"
"$BIN/flux-keyboard" toggle
grep -q 'ipc call keyboard-overlay hide' "$QS_CALLS" && [ "$(cat "$XDG_RUNTIME_DIR/flux/kbd-visible")" = "0" ] && pass "flux-keyboard toggle hides a visible keyboard" || bad "flux-keyboard toggle"
"$BIN/flux-keyboard" auto off && [ "$("$BIN/flux-prefs" get keyboard.auto)" = "false" ] && pass "flux-keyboard auto off saves the preference" || bad "flux-keyboard auto off"
"$BIN/flux-keyboard" auto on >/dev/null
[ "$("$BIN/flux-prefs" get keyboard.mode)" = "auto" ] && [ "$("$BIN/flux-prefs" get keyboard.size)" = "medium" ] && [ "$("$BIN/flux-prefs" get keyboard.sound)" = "false" ] && pass "prefs carry the keyboard mode, size and sound defaults" || bad "prefs keyboard defaults"
unset FLUX_KEYBOARD_BACKEND

# ── flux-dictate: whisper.cpp small model first, vosk fallback ─────────────
mkdir -p "$HOME/.local/share/flux/models/whisper"
printf 'model' > "$HOME/.local/share/flux/models/whisper/ggml-small.bin"
printf 'wav' > "$TMP/audio.wav"
cat > "$TMP/bin/fake-whisper" <<'EOF'
#!/usr/bin/env bash
printf 'hello from the small model\n\n'
EOF
cat > "$TMP/bin/fake-vosk" <<'EOF'
#!/usr/bin/env bash
echo "hello from vosk"
EOF
chmod +x "$TMP/bin/fake-whisper" "$TMP/bin/fake-vosk"
FLUX_WHISPER_BIN="$TMP/bin/fake-whisper" "$BIN/flux-dictate" status | grep -q 'backend: whisper.cpp' && pass "dictate uses whisper.cpp when the binary and small model exist" || bad "dictate whisper status"
out="$(FLUX_WHISPER_BIN="$TMP/bin/fake-whisper" "$BIN/flux-dictate" transcribe "$TMP/audio.wav")"
[ "$out" = "hello from the small model" ] && pass "dictate transcribe uses whisper.cpp" || bad "dictate transcribe whisper ($out)"
FLUX_WHISPER_BIN="$TMP/bin/fake-whisper" "$BIN/flux-dictate" status | grep -q 'ggml-small.bin' && pass "dictate default model is whisper small (ggml-small.bin)" || bad "dictate small model path"
FLUX_WHISPER_BIN=/nonexistent FLUX_VOSK_BIN="$TMP/bin/fake-vosk" "$BIN/flux-dictate" status | grep -q 'backend: vosk' && pass "dictate falls back to vosk" || bad "dictate vosk status"
FLUX_WHISPER_BIN=/nonexistent FLUX_VOSK_BIN="$TMP/bin/fake-vosk" "$BIN/flux-dictate" transcribe "$TMP/audio.wav" | grep -q 'hello from vosk' && pass "dictate transcribe falls back to vosk" || bad "dictate transcribe vosk"
( FLUX_WHISPER_MODEL=/nonexistent FLUX_WHISPER_BIN=/nonexistent FLUX_VOSK_BIN=/nonexistent "$BIN/flux-dictate" transcribe "$TMP/audio.wav" ) 2>"$TMP/dictate.err"
grep -q 'Next step:' "$TMP/dictate.err" && pass "dictate error names the next step when no model is installed" || bad "dictate error message"

# ── flux-ai-pick: local first, then OpenRouter, then Freebuff ──────────────
cat > "$TMP/bin/fake-local-ai" <<'EOF'
#!/usr/bin/env bash
echo "local answer: $1"
EOF
cat > "$TMP/bin/fake-client" <<'EOF'
#!/usr/bin/env bash
echo "openrouter answer: $*"
EOF
chmod +x "$TMP/bin/fake-local-ai" "$TMP/bin/fake-client"
out="$(FLUX_AI_LOCAL_CMD="$TMP/bin/fake-local-ai" FLUX_AI_LOCAL_MODEL=llama3.2 FLUX_AI_CLIENT="$TMP/bin/fake-client" "$BIN/flux-ai-pick" ask "hi")"
[ "$out" = "local answer: hi" ] && pass "ai-pick asks the local model first" || bad "ai-pick local ask ($out)"
out="$(FLUX_AI_PROVIDER=openrouter FLUX_AI_CLIENT="$TMP/bin/fake-client" "$BIN/flux-ai-pick" ask "hi")"
printf '%s' "$out" | grep -q 'openrouter answer: ask --action ask --prompt hi --model' && pass "ai-pick can use OpenRouter through flux-ai-client" || bad "ai-pick openrouter ask ($out)"
FLUX_AI_LOCAL_CMD="$TMP/bin/fake-local-ai" FLUX_AI_LOCAL_MODEL=llama3.2 "$BIN/flux-ai-pick" status | grep -q 'local: llama3.2 (ready)' && pass "ai-pick status shows a ready local model" || bad "ai-pick status local"
"$BIN/flux-ai-pick" model set openrouter "openai/gpt-4o-mini" >/dev/null && grep -q 'openai/gpt-4o-mini' "$XDG_CONFIG_HOME/flux/ai.toml" && pass "ai-pick model set openrouter saves the model" || bad "ai-pick model set openrouter"
"$BIN/flux-ai-pick" model set local llama3.2 >/dev/null && FLUX_AI_LOCAL_CMD="$TMP/bin/fake-local-ai" "$BIN/flux-ai-pick" model show | grep -q 'provider now: local' && pass "ai-pick model set local makes local the pick" || bad "ai-pick model set local"
"$BIN/flux-ai-pick" model reset >/dev/null && grep -q 'provider = "auto"' "$XDG_CONFIG_HOME/flux/ai.toml" && pass "ai-pick model reset returns to auto" || bad "ai-pick model reset"

# ── flux-backup: export, import, refuse a bad archive ──────────────────────
printf 'preset = "midnight-blue"\n' > "$XDG_CONFIG_HOME/flux/theme.toml"
printf '{"keyboard.auto": true}\n' > "$XDG_CONFIG_HOME/flux/prefs.json"
printf 'x = 1\n' > "$XDG_CONFIG_HOME/niri/flux-keys.kdl"
"$BIN/flux-backup" export "$TMP/backup.tar.gz" >/dev/null && [ -s "$TMP/backup.tar.gz" ] && pass "backup export writes a tar.gz" || bad "backup export"
"$BIN/flux-backup" status | grep -E -q 'theme\.toml +present' && pass "backup status lists the saved files" || bad "backup status"
printf 'preset = "forest-night"\n' > "$XDG_CONFIG_HOME/flux/theme.toml"
"$BIN/flux-backup" import "$TMP/backup.tar.gz" >/dev/null && grep -q 'midnight-blue' "$XDG_CONFIG_HOME/flux/theme.toml" && pass "backup import restores the theme file" || bad "backup import"
ls "$XDG_STATE_HOME/flux/"before-restore-*.tar.gz >/dev/null 2>&1 && pass "backup import keeps the current setup as before-restore" || bad "backup before-restore"
printf 'not a tar' > "$TMP/bad.tar.gz"
if "$BIN/flux-backup" import "$TMP/bad.tar.gz" >/dev/null 2>&1; then bad "backup import accepted a bad archive"; else pass "backup import refuses a file that is not a tar.gz"; fi
mkdir -p "$TMP/evil/flux" && printf 'x' > "$TMP/evil/flux/theme.toml" && printf 'y' > "$TMP/evil/passwd" && printf 'v=1\n' > "$TMP/evil/MANIFEST"
tar -czf "$TMP/evil.tar.gz" -C "$TMP/evil" flux passwd MANIFEST 2>/dev/null
if "$BIN/flux-backup" import "$TMP/evil.tar.gz" >/dev/null 2>&1; then bad "backup import accepted unexpected entries"; else grep -q 'unexpected file' <("$BIN/flux-backup" import "$TMP/evil.tar.gz" 2>&1) && pass "backup import refuses archives with unexpected entries" || bad "backup import unexpected message"; fi
"$BIN/flux-backup" check 2>&1 | grep -q 'only checks' && pass "backup check only checks updates and never installs" || bad "backup check note"

# ── flux-help: offline handbook with search and fix steps ──────────────────
"$BIN/flux-help" list | grep -q 'keyboard' && "$BIN/flux-help" list | grep -q 'troubleshooting' && pass "help lists handbook topics" || bad "help list"
"$BIN/flux-help" search keyboard | grep -q 'keyboard' && pass "help search finds the keyboard topic" || bad "help search"
"$BIN/flux-help" fix wifi | grep -qi 'fix\|network' && "$BIN/flux-help" fix keyboard | grep -qi 'fix\|flux-keyboard' && pass "help fix gives steps for a problem" || bad "help fix"
"$BIN/flux-help" shortcuts | grep -q 'SUPER' && "$BIN/flux-help" gestures | grep -qi 'swipe\|three-finger' && pass "help shows shortcuts and gestures" || bad "help shortcuts/gestures"
if "$BIN/flux-help" search zzznothingmatches >/dev/null 2>&1; then bad "help search matched nothing but returned 0"; else pass "help search returns an error for no match"; fi

# ── flux-tour: steps, check, first step, marker ────────────────────────────
"$BIN/flux-tour" --steps | grep -q 'Pick a Flux theme' && pass "tour lists its steps" || bad "tour steps"
cat > "$TMP/bin/fake-theme" <<'EOF'
#!/usr/bin/env bash
printf 'theme %s\n' "$*" >> "$THEME_CALLS"
EOF
chmod +x "$TMP/bin/fake-theme"
export THEME_CALLS="$TMP/theme-calls"; touch "$THEME_CALLS"
out="$(printf '\n' | FLUX_THEME_BIN="$TMP/bin/fake-theme" "$BIN/flux-tour" --plain --step 1)"
grep -q 'theme preset midnight-blue' "$THEME_CALLS" && printf '%s' "$out" | grep -q 'theme: midnight-blue' && pass "tour step 1 picks the theme" || bad "tour step 1 ($out)"
FLUX_TOUR_PLAIN=1 "$BIN/flux-tour" --check >/dev/null 2>&1; [ $? -le 1 ] && pass "tour --check runs a system report" || bad "tour --check"
"$BIN/flux-tour" status | grep -q 'not done' && "$BIN/flux-tour" --reset | grep -q 'reset' && pass "tour tracks and resets its done marker" || bad "tour status/reset"

# ── flux-battery-check and flux-keytype ────────────────────────────────────
FLUX_BATTERY_LEVEL=12 FLUX_BATTERY_QUIET=1 "$BIN/flux-battery-check" | grep -q '12% LOW' && pass "battery check warns below 30%" || bad "battery low"
FLUX_BATTERY_LEVEL=80 "$BIN/flux-battery-check" | grep -q '80% (ok)' && pass "battery check is quiet at 80%" || bad "battery ok"
cat > "$TMP/bin/fake-keytype" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$KEYTYPE_CALLS"
EOF
chmod +x "$TMP/bin/fake-keytype"
export KEYTYPE_CALLS="$TMP/keytype-calls"; touch "$KEYTYPE_CALLS"
FLUX_KEYTYPE_CMD="$TMP/bin/fake-keytype" "$BIN/flux-keytype" "hello world"
FLUX_KEYTYPE_CMD="$TMP/bin/fake-keytype" "$BIN/flux-keytype" --key BackSpace
grep -q '^hello world$' "$KEYTYPE_CALLS" && grep -q -- '--key BackSpace' "$KEYTYPE_CALLS" && pass "flux-keytype sends text and named keys through the backend" || bad "flux-keytype"

# ── flux reset-app keeps a backup of the moved config ──────────────────────
mkdir -p "$XDG_CONFIG_HOME/flux/studio" && printf 'x' > "$XDG_CONFIG_HOME/flux/studio/settings.json"
# (the studio folder lives under flux/, so reset moves it out of the way)
"$BIN/flux" reset-app studio >/dev/null 2>&1
[ ! -d "$XDG_CONFIG_HOME/flux/studio" ] && ls -d "$XDG_CONFIG_HOME/flux/studio.reset-"* >/dev/null 2>&1 && pass "reset-app moves an app's config aside as a .reset backup" || bad "reset-app studio"

# ── flux-link: pairing, discovery, trusted devices, clipboard, inbox, outbox
export FLUX_LINK_STATE="$TMP/link-state"
export FLUX_LINK_INBOX="$TMP/link-inbox"
export FLUX_LINK_DISCOVER_PORT=18792
export FLUX_LINK_DISCOVER_HOST=127.0.0.1
pair_out="$("$BIN/flux-link" pair iPad1)"
code="$(printf '%s\n' "$pair_out" | sed -n 's/^Pairing code: \([0-9]*\).*/\1/p')"
printf '%s' "$pair_out" | grep -q 'QR text: fluxlink://.*/pair?code=' && [ -n "$code" ] && pass "flux-link pair prints a code and a fluxlink:// QR text" || bad "flux-link pair"
cat > "$TMP/link-client.py" <<'PY'
import json, sys, urllib.request
base = "http://127.0.0.1:18791"
def get(path):
    with urllib.request.urlopen(base + path, timeout=5) as r:
        return json.load(r)
def post(path, data, raw=None):
    req = urllib.request.Request(base + path, data=raw if raw is not None else json.dumps(data).encode(),
                                 headers={"Content-Type": "application/octet-stream" if raw is not None else "application/json"})
    with urllib.request.urlopen(req, timeout=5) as r:
        return json.load(r)
mode, code, state = sys.argv[1], sys.argv[2], {}
if mode == "pair":
    r = post("/pair", {"code": code, "name": "iPad1", "ios": "16.7"})
    bad = None
    try:
        post("/pair", {"code": code, "name": "iPad2", "ios": "16.7"})
    except Exception as exc:
        bad = str(exc)
    print(json.dumps({"token": r["token"], "reuse_ok": bad is None}))
elif mode == "run":
    tok = sys.argv[3]
    state.update({"device": "iPad1", "token": tok})
    out = {}
    assert get("/devices?device=iPad1&token=" + tok)["devices"][0]["online"] is True
    post("/devices/heartbeat", state)
    out["clipboard_set"] = post("/clipboard", dict(state, text="from ipad"))["ok"]
    out["clipboard_get"] = get("/clipboard?device=iPad1&token=" + tok)["text"]
    out["notify"] = post("/notify", dict(state, app="Mail", summary="New mail"))["ok"]
    out["inbox_text"] = post("/inbox", dict(state, kind="link", text="https://example.com"))["ok"]
    out["items"] = get("/outbox?device=iPad1&token=" + tok)["items"]
    begin = post("/transfers/begin", dict(state, name="note.txt", size=10))
    tid = begin["id"]
    r1 = post("/transfers/chunk?id=%s&offset=0&device=iPad1&token=%s" % (tid, tok), {}, raw=b"hello")
    r2 = post("/transfers/chunk?id=%s&offset=3&device=iPad1&token=%s" % (tid, tok), {}, raw=b"world!")
    out["resume_offset"] = r2.get("offset")
    r3 = post("/transfers/chunk?id=%s&offset=5&device=iPad1&token=%s" % (tid, tok), {}, raw=b"world")
    out["done"] = r3["done"]
    out["renamed"] = post("/devices/rename", dict(state, new_name="iPad-Matt"))["new_name"]
    tok2 = tok
    st2 = {"device": "iPad-Matt", "token": tok2}
    out["devices"] = [d["name"] for d in get("/devices?device=iPad-Matt&token=" + tok2)["devices"]]
    out["revoke"] = post("/devices/revoke", dict(st2, target="Other"))["error"] if False else None
    print(json.dumps(out))
elif mode == "revoked":
    try:
        get("/outbox?device=iPad-Matt&token=" + sys.argv[2])
        print(json.dumps({"denied": False}))
    except urllib.error.HTTPError as exc:
        print(json.dumps({"denied": exc.code == 403}))
PY
"$BIN/flux-link" serve --port 18791 --host 127.0.0.1 > "$TMP/link-serve.log" 2>&1 &
serve_pid=$!
sleep 1
"$BIN/flux-link" discover --timeout 1 > "$TMP/discover.out" 2>&1
grep -q ':18791$' "$TMP/discover.out" && pass "flux-link discover finds the LAN service by UDP beacon" || bad "flux-link discover ($(cat "$TMP/discover.out"))"
"$PY" "$TMP/link-client.py" pair "$code" > "$TMP/pair.json"
token="$("$PY" -c 'import json,sys; print(json.load(open(sys.argv[1]))["token"])' "$TMP/pair.json")"
[ -n "$token" ] && grep -q '"reuse_ok": false' "$TMP/pair.json" && pass "flux-link pairing code gives a token once" || bad "flux-link pair token ($(cat "$TMP/pair.json"))"
printf 'a file from the PC' > "$TMP/holiday.txt"
"$BIN/flux-link" send --to iPad1 --file "$TMP/holiday.txt" >/dev/null
"$BIN/flux-link" send --to iPad1 --link "https://example.com/page" >/dev/null
"$PY" "$TMP/link-client.py" run "$code" "$token" > "$TMP/run.json"
"$PY" - "$TMP/run.json" <<'PY' && pass "flux-link clipboard, notifications, inbox text and outbox list work over HTTP" || bad "flux-link HTTP endpoints"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["clipboard_set"] and r["clipboard_get"] == "from ipad", r
assert r["notify"] and r["inbox_text"], r
kinds = sorted(i["kind"] for i in r["items"])
assert kinds == ["file", "link"], r["items"]
file_item = [i for i in r["items"] if i["kind"] == "file"][0]
assert file_item["name"] == "holiday.txt" and file_item["size"] == 18, file_item
PY
"$PY" - "$TMP/run.json" <<'PY' && pass "flux-link upload resumes from the PC's offset and finishes" || bad "flux-link resumable upload"
import json, sys
r = json.load(open(sys.argv[1]))
assert r["resume_offset"] == 5 and r["done"] is True, r
PY
[ "$(cat "$TMP/link-inbox/note.txt" 2>/dev/null)" = "helloworld" ] && pass "flux-link device upload lands in the inbox folder with the right bytes" || bad "flux-link inbox file"
"$BIN/flux-link" inbox list | grep -q 'note.txt' && "$BIN/flux-link" inbox list | grep -q 'example.com' && pass "flux-link inbox lists uploaded files and sent links" || bad "flux-link inbox list"
"$BIN/flux-link" queue list | grep -q 'holiday.txt .*pending' && pass "flux-link queue shows the waiting file" || bad "flux-link queue list"
oid="$("$BIN/flux-link" queue list | awk '/holiday.txt/ {print $1}')"
curl -s -o "$TMP/fetched.txt" -H "Range: bytes=5-" "http://127.0.0.1:18791/outbox/file?id=$oid&device=iPad-Matt&token=$token"
[ "$(cat "$TMP/fetched.txt")" = "e from the PC" ] && pass "flux-link outbox file supports Range for resume" || bad "flux-link outbox file range"
outbox_id="$("$BIN/flux-link" queue list | awk '/holiday.txt/ {print $1}')"
"$PY" - "$outbox_id" "$token" <<'PY'
import json, sys, urllib.request
req = urllib.request.Request("http://127.0.0.1:18791/outbox/ack", data=json.dumps({"device": "iPad-Matt", "token": sys.argv[2], "id": sys.argv[1]}).encode(), headers={"Content-Type": "application/json"})
urllib.request.urlopen(req, timeout=5).read()
PY
"$BIN/flux-link" queue list | grep -q 'holiday.txt .*done' && pass "flux-link outbox ack marks the file delivered" || bad "flux-link outbox ack"
"$BIN/flux-link" send --to iPad-Matt --text "while away" >/dev/null
"$BIN/flux-link" queue cancel "$("$BIN/flux-link" queue list | awk '/text.txt/ {print $1}')" | grep -q cancelled && pass "flux-link queue cancel removes a waiting item" || bad "flux-link queue cancel"
"$BIN/flux-link" devices | grep -q 'iPad-Matt: class=light' && "$BIN/flux-link" device iPad-Matt rename iPad-Back >/dev/null && "$BIN/flux-link" devices | grep -q 'iPad-Back:' && pass "flux-link rename keeps the trusted device" || bad "flux-link rename"
"$BIN/flux-link" device iPad-Back revoke >/dev/null
"$PY" "$TMP/link-client.py" revoked "$token" | grep -q '"denied": true' && pass "flux-link revoked device token gets 403" || bad "flux-link revoke"
kill "$serve_pid" 2>/dev/null || true
wait "$serve_pid" 2>/dev/null || true

# ── Wiring: live image, installer, shell and packages ──────────────────────
if grep -q 'surface_aggregator_registry' profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf && grep -q 'surface_hid' profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf && grep -q 'ipts' profiles/flux/airootfs/etc/mkinitcpio.conf.d/archiso.conf; then
  pass "live initramfs loads Surface touch, HID and ipts modules"
else bad "live initramfs Surface modules"; fi
grep -q 'flux-kbd-detect watch' profiles/flux/airootfs/etc/xdg/openbox/autostart && grep -q 'flux-battery-check' profiles/flux/airootfs/etc/xdg/openbox/autostart && pass "live session starts the keyboard detector and battery check" || bad "live autostart keyboard detector"
grep -q 'flux-kbd-detect' tools/build-iso.sh && grep -q 'flux-keyboard' tools/build-iso.sh && pass "build-iso copies the keyboard scripts into the live image" || bad "build-iso keyboard scripts"
[ -f installer/calamares/branding/flux/stylesheet.qss ] && grep -q 'min-height: 48px' installer/calamares/branding/flux/stylesheet.qss && grep -q '#101624' installer/calamares/branding/flux/stylesheet.qss && grep -q '#6ea8ff' installer/calamares/branding/flux/stylesheet.qss && pass "Calamares stylesheet is touch-first and uses the Flux palette" || bad "Calamares stylesheet"
grep -q '^qrencode$' packages/base.list && grep -q '^qrencode$' profiles/flux/packages.x86_64 && pass "qrencode is in base and profile package lists" || bad "qrencode packages"
grep -q 'flux-kbd-detect watch' rootfs/usr/local/bin/flux-autostart && pass "installed desktop autostart starts the keyboard detector" || bad "flux-autostart detector"
grep -q 'flux-tour' rootfs/usr/local/bin/flux-firstlogin && pass "first login runs the welcome tour first" || bad "firstlogin tour"
grep -q 'keyboard.mode' shell/patches/overlays/FluxKeyboardOverlay.qml && grep -q 'keyboardFocus' shell/patches/overlays/FluxKeyboardOverlay.qml && grep -q 'active: Popups.keyboardOpen' shell/patches/apply.sh && grep -q 'keyboard-overlay' shell/patches/apply.sh && pass "shell overlay and IPC are wired through apply.sh" || bad "shell overlay wiring"
for f in link/ios/FluxLink/FluxLinkApp.swift link/ios/FluxLink/LinkState.swift link/ios/FluxLink/FluxLinkAPI.swift link/ios/FluxLink/Discovery.swift link/ios/FluxLink/Views.swift link/ios/FluxLink/QRScannerView.swift link/ios/FluxLink/Info.plist link/ios/FluxLink.xcodeproj/project.pbxproj; do
  [ -f "$f" ] || bad "missing iOS file $f"
done
grep -q 'AVCaptureSession' link/ios/FluxLink/QRScannerView.swift && grep -q 'PhotosPicker' link/ios/FluxLink/Views.swift && grep -q 'transfers/chunk' link/ios/FluxLink/FluxLinkAPI.swift && grep -q 'NSLocalNetworkUsageDescription' link/ios/FluxLink/Info.plist && pass "iOS app has QR scan, photo send, resumable upload and permission strings" || bad "iOS app files"
grep -q 'FLUXLINK_DISCOVER' link/ios/FluxLink/Discovery.swift && grep -q 'fluxlink://' link/ios/FluxLink/QRScannerView.swift && pass "iOS app has UDP discovery and QR URL parsing" || bad "iOS discovery"
for f in rootfs/usr/local/bin/flux-kbd-detect rootfs/usr/local/bin/flux-dictate rootfs/usr/local/bin/flux-ai-pick rootfs/usr/local/bin/flux-backup rootfs/usr/local/bin/flux-help rootfs/usr/local/bin/flux-tour rootfs/usr/local/bin/flux-keytype rootfs/usr/local/bin/flux-battery-check rootfs/usr/share/flux/applications/flux-help.desktop rootfs/usr/share/flux/applications/flux-tour.desktop docs/setup-ux.md; do
  [ -f "$f" ] || bad "missing new file $f"
done
pass "setup-ux new files present"

if [ "$fail" -eq 0 ]; then echo "ALL PASS"; else echo "SOME FAILED" >&2; fi
exit "$fail"
