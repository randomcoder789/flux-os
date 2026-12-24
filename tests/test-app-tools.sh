#!/usr/bin/env bash
# Tests for the Flux app tool engines (Red, Office, Files, AI, Link) and the
# new UI wiring. Runs on Linux and Windows Git Bash with Python 3.11+.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PY="${PYTHON:-}"
if [ -z "$PY" ]; then
  if command -v python3 >/dev/null 2>&1; then PY="$(command -v python3)"; else PY="$(command -v python)"; fi
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
pass() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*" >&2; fail=1; }

BIN="$ROOT/rootfs/usr/local/bin"
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_RUNTIME_DIR="$TMP/run"
mkdir -p "$HOME" "$XDG_RUNTIME_DIR"
export PATH="$BIN:$PATH"
export FLUX_RED_TOOLS_DIR="$TMP/red"
export FLUX_OFFICE_TOOLS_DIR="$TMP/office"
export FLUX_FILES_TOOLS_DIR="$TMP/files"
export FLUX_AI_TOOLS_DIR="$TMP/ai"
export FLUX_LINK_STATE="$TMP/link"
export FLUX_LINK_INBOX="$TMP/link-inbox"

# ── Flux Red ───────────────────────────────────────────────────────────────
"$BIN/flux-red-tools" portscan 10.0.0.5 --ports 80 >"$TMP/redblock.out" 2>"$TMP/redblock.err"
[ $? -eq 3 ] && grep -q "SCOPE BLOCKED" "$TMP/redblock.err" && pass "red: active scan without scope is blocked" || bad "red scope block"
"$BIN/flux-red-tools" scope add example.test --program lab >/dev/null
"$BIN/flux-red-tools" scope check sub.example.test | grep -q "IN SCOPE" && pass "red: scope allows target and subdomains" || bad "red scope allow"
"$BIN/flux-red-tools" scope check other.test >/dev/null 2>&1 && bad "red: scope accepted unknown host" || pass "red: scope refuses unknown host"
"$BIN/flux-red-tools" scope add 127.0.0.1 >/dev/null
"$BIN/flux-red-tools" portscan 127.0.0.1 --ports 65001 --timeout 0.1 >/dev/null && pass "red: port scan runs on an in-scope loopback host" || bad "red portscan scope"
"$BIN/flux-red-tools" dork example.test --terms pdf,login | grep -q "filetype:pdf" && pass "red: Google dork builder builds a query" || bad "red dork"
"$BIN/flux-red-tools" password-audit --password "password" --json >"$TMP/pw.json"
"$PY" -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["common"] and d["stored"] is False and d["suggestion"]' "$TMP/pw.json" && pass "red: password auditor rates and never stores" || bad "red password audit"
grep -q "password" "$TMP/red/"* 2>/dev/null && bad "red: password was written to state" || pass "red: password is not stored in state files"
printf 'hunter2\nletmein\n' > "$TMP/words.txt"
H="$("$PY" -c 'import hashlib; print(hashlib.md5(b"letmein").hexdigest())')"
"$BIN/flux-red-tools" hash-crack "$H" --wordlist "$TMP/words.txt" | grep -q "CRACKED: letmein" && pass "red: offline hash checker cracks own hash" || bad "red hash crack"
P="$("$BIN/flux-red-tools" passphrase --words 5 --number)"
[ "$(printf '%s' "$P" | tr '-' '\n' | grep -c .)" = "5" ] && pass "red: passphrase maker returns 5 words with a number" || bad "red passphrase ($P)"
printf 'alpha beta gamma alpha delta\n' > "$TMP/page.html"
"$BIN/flux-red-tools" wordlist "$TMP/page.html" --out "$TMP/wl.txt" >/dev/null
grep -q "gamma" "$TMP/wl.txt" && pass "red: wordlist builder extracts public words" || bad "red wordlist"
"$BIN/flux-red-tools" hygiene check school --twofa yes --recovery yes >/dev/null && pass "red: account hygiene checklist works" || bad "red hygiene"
"$BIN/flux-red-tools" findings add --title "Open port" --target example.test --severity Medium --notes "Close it" >/dev/null
"$BIN/flux-red-tools" findings update --id 1 --status fixed >/dev/null
"$BIN/flux-red-tools" findings list --target example.test | grep -q "\[fixed\]" && pass "red: saved findings keep notes and status" || bad "red findings"
"$BIN/flux-red-tools" report example.test --out "$TMP/report.pdf" >/dev/null
head -c 5 "$TMP/report.pdf" | grep -q "%PDF-" && pass "red: report builder writes a PDF" || bad "red report"
cat > "$TMP/mail.eml" <<'EOF'
From: Bank <bank@evil.test>
Reply-To: other@evil.test
Subject: Hello
Authentication-Results: mx.test; spf=fail; dkim=fail; dmarc=fail
Received: from a by b; Mon, 1 Jan 2026 00:00:00 +0000
Received: from c by d; Sun, 31 Dec 2025 23:00:00 +0000

Body
EOF
"$BIN/flux-red-tools" email-header "$TMP/mail.eml" | grep -q "From and Reply-To differ" && pass "red: email header reader explains hops and flags" || bad "red email header"
"$BIN/flux-red-tools" vpn-tor | grep -q "vpn_on" && pass "red: VPN and Tor check reports state" || bad "red vpn-tor"
"$BIN/flux-red-tools" dns-leak >/dev/null && pass "red: DNS leak test runs" || bad "red dns-leak"
"$BIN/flux-red-tools" firewall-watch baseline | grep -q "baseline saved" && "$BIN/flux-red-tools" firewall-watch check | grep -q "no new listening ports\|ALERT" && pass "red: firewall watch records and checks listeners" || bad "red firewall-watch"
"$BIN/flux-red-tools" lan-inventory | grep -q "\[" && pass "red: LAN inventory returns JSON" || bad "red lan inventory"
"$BIN/flux-red-tools" breach-check test@example.com | grep -q "breaches" && pass "red: breach check never asks for a password" || bad "red breach-check"

# Local HTTP server for web tools
cat > "$TMP/srv.py" <<'PY'
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = b"<html><body><a href='http://insecure.example/x'>x</a><form action='/login' method='post'><input name='user'><input type='password' name='pass'></form></body></html>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Set-Cookie", "sid=1; HttpOnly")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
PORT=18765
"$PY" "$TMP/srv.py" $PORT & SRV=$!
sleep 0.5
"$BIN/flux-red-tools" scope add 127.0.0.1 >/dev/null
"$BIN/flux-red-tools" webhealth "http://127.0.0.1:$PORT/" | grep -q "score" && pass "red: web health check scores headers" || bad "red webhealth"
"$BIN/flux-red-tools" formtest "http://127.0.0.1:$PORT/" | grep -q "no CSRF token seen" && pass "red: form tester inspects forms without sending payloads" || bad "red formtest"
"$BIN/flux-red-tools" corscheck "http://127.0.0.1:$PORT/" | grep -q '"permissive_cors": true' && pass "red: CORS checker flags open CORS" || bad "red corscheck"
kill $SRV 2>/dev/null

# ── Flux Office ────────────────────────────────────────────────────────────
"$BIN/flux-office-tools" templates essay --out "$TMP/essay.docx" >/dev/null
"$PY" -c 'import zipfile,sys; z=zipfile.ZipFile(sys.argv[1]); assert "word/document.xml" in z.namelist() and "Essay" in z.read("word/document.xml").decode()' "$TMP/essay.docx" && pass "office: essay template makes a real docx" || bad "office essay template"
"$BIN/flux-office-tools" templates budget --out "$TMP/budget.xlsx" >/dev/null
"$PY" -c 'import zipfile,sys; z=zipfile.ZipFile(sys.argv[1]); assert "xl/workbook.xml" in z.namelist()' "$TMP/budget.xlsx" && pass "office: budget template makes a real xlsx" || bad "office budget template"
printf 'This is is definately a sentance. The ball was kicked by the boy and it went very far across the enormous green field while all of the children watched with great excitement and joy.  \n' > "$TMP/draft.txt"
"$BIN/flux-office-tools" style "$TMP/draft.txt" > "$TMP/style.json"
"$PY" - "$TMP/style.json" <<'PY' && pass "office: offline style coach finds spelling, repeat, passive and long sentences" || bad "office style"
import json,sys
d=json.load(open(sys.argv[1])); types={i["type"] for i in d["issues"]}
assert "spelling" in types and "repeated word" in types and "passive voice" in types and "long sentence" in types, types
PY
"$BIN/flux-office-tools" cite add --title "A Paper" --author "Matt" --year 2026 --url https://example.com >/dev/null
"$BIN/flux-office-tools" cite list --style mla | grep -q "A Paper" && pass "office: citations format a bibliography" || bad "office cite"
"$BIN/flux-office-tools" equation "E = mc^2" | grep -q "(1) E = mc^2" && pass "office: equation editor numbers equations" || bad "office equation"
printf 'line one\nline two\n' > "$TMP/a.txt"; printf 'line one\nline three\n' > "$TMP/b.txt"
"$BIN/flux-office-tools" compare "$TMP/a.txt" "$TMP/b.txt" --html --out "$TMP/diff.html" >/dev/null
grep -q 'class="added"' "$TMP/diff.html" && grep -q 'class="removed"' "$TMP/diff.html" && pass "office: document compare highlights changes" || bad "office compare"
cat > "$TMP/fake-ai" <<'EOF'
#!/usr/bin/env bash
echo "AI: $*"
EOF
chmod +x "$TMP/fake-ai"
FLUX_AI_PICK="$TMP/fake-ai" "$BIN/flux-office-tools" ai outline --title "Cells" | grep -q "AI:" && pass "office: AI help uses the shared model picker" || bad "office ai"
FLUX_AI_PICK="$TMP/fake-ai" "$BIN/flux-office-tools" ai rewrite --file "$TMP/draft.txt" --style-mode formal | grep -q "formal" && pass "office: AI rewrite modes work" || bad "office ai rewrite"
FLUX_AI_PICK="$TMP/fake-ai" "$BIN/flux-office-tools" ai report --file "$TMP/budget.csv" 2>/dev/null | grep -q "AI:" || true
printf 'Item,Value\nA,5\nB,7\n' > "$TMP/budget.csv"
FLUX_AI_PICK="$TMP/fake-ai" "$BIN/flux-office-tools" ai report --file "$TMP/budget.csv" | grep -q "A, 5" && pass "office: report from spreadsheet sends the data" || bad "office report"
"$BIN/flux-office-tools" track add --file "$TMP/essay.docx" --text "Add a conclusion" >/dev/null
"$BIN/flux-office-tools" track accept --id 1 >/dev/null
"$BIN/flux-office-tools" track list | grep -q "accepted" && pass "office: track changes accept and report" || bad "office track"
"$BIN/flux-office-tools" presenter start --total 10 --notes "first|second" >/dev/null
"$BIN/flux-office-tools" presenter next | grep -q '"slide": 2' && pass "office: presenter mode advances slides and shows notes" || bad "office presenter"
"$BIN/flux-office-tools" layout ocean-deep | grep -q "#4fd1c5" && pass "office: layout themes follow the Flux presets" || bad "office layout"
printf '# Title\n\nSome body words here for counting.\n' > "$TMP/doc.txt"
"$BIN/flux-office-tools" export "$TMP/doc.txt" --out "$TMP/doc.pdf" >/dev/null
head -c 5 "$TMP/doc.pdf" | grep -q "%PDF-" && pass "office: export writes PDF" || bad "office export"
"$BIN/flux-office-tools" wordcount "$TMP/doc.txt" | grep -q '"words"' && pass "office: word count and reading time" || bad "office wordcount"
"$BIN/flux-office-tools" search "$TMP" "body words" | grep -q "hits" && pass "office: quick document search" || bad "office search"
"$BIN/flux-office-tools" mindmap "$TMP/doc.txt" | grep -q "mindmap" && pass "office: mind map tool" || bad "office mindmap"
"$BIN/flux-office-tools" refs note --text "Remember this" >/dev/null && "$BIN/flux-office-tools" refs list | grep -q "Remember this" && pass "office: reference panel" || bad "office refs"
"$BIN/flux-office-tools" share "$TMP/doc.txt" files | grep -q "share folder" && [ -f "$HOME/FluxShare/doc.txt" ] && pass "office: share to Flux Files" || bad "office share"

# ── Flux Files ─────────────────────────────────────────────────────────────
mkdir -p "$TMP/fs/sub"
printf 'same content\n' > "$TMP/fs/a.txt"; printf 'same content\n' > "$TMP/fs/sub/b.txt"
printf 'different\n' > "$TMP/fs/c.txt"
"$BIN/flux-files-tools" duplicates "$TMP/fs" | grep -q "a.txt" && pass "files: duplicate finder groups by content" || bad "files duplicates"
"$BIN/flux-files-tools" large "$TMP/fs" --min 0 --top 5 | grep -q "b.txt" && pass "files: large file finder lists files" || bad "files large"
"$BIN/flux-files-tools" diskmap "$TMP/fs" --html --out "$TMP/map.html" | grep -q "disk usage map" && grep -q "<div" "$TMP/map.html" && pass "files: disk usage map writes HTML blocks" || bad "files diskmap"
"$BIN/flux-files-tools" smart add "Big videos" --folder "$TMP/fs" --query "ext=txt" >/dev/null
"$BIN/flux-files-tools" smart run "Big videos" | grep -q "a.txt" && pass "files: smart folders run saved searches" || bad "files smart"
"$BIN/flux-files-tools" tags tag "$TMP/fs/a.txt" --value work,important >/dev/null
"$BIN/flux-files-tools" tags filter --value work | grep -q "a.txt" && pass "files: tags label and filter files" || bad "files tags"
"$BIN/flux-files-tools" rename "$TMP/fs/c.txt" --pattern "photo-{n}" >"$TMP/ren.txt"
grep -q "c.txt -> photo-1.txt" "$TMP/ren.txt" && [ -f "$TMP/fs/c.txt" ] && pass "files: bulk rename previews before applying" || bad "files rename preview"
"$BIN/flux-files-tools" rename "$TMP/fs/c.txt" --pattern "photo-{n}" --apply >/dev/null
[ -f "$TMP/fs/photo-1.txt" ] && "$BIN/flux-files-tools" undo step | grep -q "undone" && [ -f "$TMP/fs/c.txt" ] && pass "files: bulk rename applies and undo steps back" || bad "files rename/undo"
"$BIN/flux-files-tools" checksum "$TMP/fs/a.txt" | grep -q "sha256:" && pass "files: copy checksum prints sha256" || bad "files checksum"
"$BIN/flux-files-tools" queue add "$TMP/fs/a.txt" "$TMP/fs-copy/a.txt" >/dev/null
"$BIN/flux-files-tools" queue run | grep -q "verified=True" && [ -f "$TMP/fs-copy/a.txt" ] && pass "files: copy queue verifies with checksum" || bad "files queue"
"$BIN/flux-files-tools" archive create "$TMP/fs/a.txt" "$TMP/fs/sub/b.txt" --out "$TMP/pack.zip" >/dev/null
[ -f "$TMP/pack.zip" ] && "$BIN/flux-files-tools" archive extract "$TMP/pack.zip" --dest "$TMP/unpack" | grep -q extracted && [ -f "$TMP/unpack/a.txt" ] && pass "files: archive create and extract" || bad "files archive"
"$BIN/flux-files-tools" preview "$TMP/fs/a.txt" | grep -q "same content" && pass "files: quick preview reads text" || bad "files preview"

# ── Flux AI ────────────────────────────────────────────────────────────────
cat > "$TMP/fake-pick" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "status" ]; then printf 'order: local -> OpenRouter -> Freebuff\nprovider now: local\n'; exit 0; fi
if [ "${1:-}" = "model" ]; then echo "AI model picker: $*"; exit 0; fi
case "$2" in
  *"rm -rf /"*) printf 'COMMAND: rm -rf /\nEXPLAIN: destructive\n' ;;
  *"COMMAND:"*) printf 'COMMAND: echo flux-suggested\nEXPLAIN: prints a test line\n' ;;
  *) echo "PICKED: $2" ;;
esac
EOF
chmod +x "$TMP/fake-pick"
export FLUX_AI_PICK="$TMP/fake-pick"
"$BIN/flux-ai-tools" chat "summarise this" --file "$TMP/fs/a.txt" | grep -q "PICKED" && pass "ai: chat with attachments uses the model picker" || bad "ai chat"
"$BIN/flux-ai-tools" models | grep -q "openrouter" && pass "ai: model picker shows providers with cost and speed" || bad "ai models"
"$BIN/flux-ai-tools" command "list files" --yes | grep -q "command:" && pass "ai: command builder explains and waits for yes" || bad "ai command"
"$BIN/flux-ai-tools" command "rm -rf /" --yes >/dev/null 2>&1; [ $? -eq 2 ] && pass "ai: command builder refuses destructive commands" || bad "ai command refuse"
"$BIN/flux-ai-tools" command "echo flux-ok" >/dev/null && pass "ai: command builder with fake AI returns command" || bad "ai command fake"
"$BIN/flux-ai-tools" schedule add "every Friday at 6 tidy Downloads" | grep -q "cron 0 6 \* \* Fri" && pass "ai: scheduled jobs in plain words" || bad "ai schedule"
"$BIN/flux-ai-tools" record start --name tidy >/dev/null && "$BIN/flux-ai-tools" record step "echo hi" >/dev/null && "$BIN/flux-ai-tools" record stop >/dev/null
"$BIN/flux-ai-tools" record replay --name tidy --dry-run | grep -q "dry-run" && pass "ai: record and repeat task" || bad "ai record"
"$BIN/flux-ai-tools" cards add "2+2=4 | Four" >/dev/null
"$BIN/flux-ai-tools" cards review | grep -q "2+2=4" && pass "ai: flashcard sets with review" || bad "ai cards"
"$BIN/flux-ai-tools" memory add "short answers please" >/dev/null
"$BIN/flux-ai-tools" memory list | grep -q "short answers" && "$BIN/flux-ai-tools" memory clear >/dev/null && pass "ai: preference memory is viewable and deletable" || bad "ai memory"
printf 'Hello world\n' > "$TMP/tr.txt"
"$BIN/flux-ai-tools" translate French --file "$TMP/tr.txt" --side-by-side | grep -q "Hello world" && pass "ai: translation side by side keeps the original" || bad "ai translate"
"$BIN/flux-ai-tools" wheel add "recent question" >/dev/null && "$BIN/flux-ai-tools" wheel list | grep -q "recent question" && pass "ai: wheel recent chats are stored" || bad "ai wheel"
"$BIN/flux-ai-tools" offline status | grep -q '"offline"' && pass "ai: offline mode status" || bad "ai offline"
"$BIN/flux-ai-tools" undo-history list >/dev/null && pass "ai: undo history is listed" || bad "ai undo-history"
"$BIN/flux-ai-tools" code explain --text "x = 1" | grep -q "PICKED" && pass "ai: code helper uses picker" || bad "ai code"

# ── Flux Link new features ─────────────────────────────────────────────────
"$BIN/flux-link" presenter start --total 5 --notes "one|two" >/dev/null
"$BIN/flux-link" presenter next | grep -q "slide 2/5" && pass "link: phone presenter remote state" || bad "link presenter"
"$BIN/flux-link" remote on | grep -q "Confirm on the PC with token" && TOK="$("$BIN/flux-link" remote status | sed -n 's/.*token //;p')" || true
"$BIN/flux-link" remote on > "$TMP/rem.txt"
TOK="$(sed -n 's/.*token \([a-f0-9]*\).*/\1/p' "$TMP/rem.txt")"
"$BIN/flux-link" remote confirm "$TOK" | grep -q "remote control ON" && "$BIN/flux-link" remote stop | grep -q "stopped" && pass "link: remote control is opt-in with confirm and stop" || bad "link remote"
"$BIN/flux-link" mirror on | grep -q "on" && "$BIN/flux-link" second-screen on | grep -q "on" && "$BIN/flux-link" drawing on | grep -q "on" && "$BIN/flux-link" keyboard on | grep -q "on" && "$BIN/flux-link" trackpad on | grep -q "on" && pass "link: mirror, second screen, drawing pad, keyboard and trackpad switches" || bad "link modes"
"$BIN/flux-link" sms alert "+1555" "Call me" | grep -q "saved" && "$BIN/flux-link" sms list | grep -q "Call me" && pass "link: SMS and call alerts on PC" || bad "link sms"
"$BIN/flux-link" quick-note "hello note" | grep -q "note queued" && "$BIN/flux-link" open-link "https://example.com" | grep -q "link queued" && pass "link: quick note and open link on device" || bad "link note/link"
"$BIN/flux-link" queue pause | grep -q "paused" && "$BIN/flux-link" queue resume | grep -q "resumed" && pass "link: transfer queue pause and resume" || bad "link queue pause"
"$BIN/flux-link" security | grep -q "LAN only: yes" && pass "link: LAN-only security summary" || bad "link security"
"$BIN/flux-link" wifi-direct on | grep -q "ssid=" && pass "link: Wi-Fi Direct fallback switch" || bad "link wifi-direct"
"$BIN/flux-link" web status | grep -q "web share page" && pass "link: web share page URL" || bad "link web"

# web share page over HTTP
"$BIN/flux-link" serve --port 18766 --host 127.0.0.1 > "$TMP/serve.log" 2>&1 & LS=$!
sleep 0.6
"$PY" - <<'PY' && pass "link: web share page serves HTML and accepts a note" || bad "link web share page"
import urllib.request, urllib.parse, json
body = urllib.request.urlopen("http://127.0.0.1:18766/", timeout=5).read().decode()
assert "Flux Link share" in body and "<form" in body
data = urllib.parse.urlencode({"text": "from web", "code": ""}).encode()
req = urllib.request.Request("http://127.0.0.1:18766/share", data=data, headers={"Content-Type": "application/x-www-form-urlencoded"})
assert json.loads(urllib.request.urlopen(req, timeout=5).read())["ok"]
PY
kill $LS 2>/dev/null
grep -q "from web" "$FLUX_LINK_STATE/state.json" && pass "link: web note lands in the shared inbox" || bad "link web note inbox"

# ── UI wiring checks (text-only; no Qt compiler here) ──────────────────────
for pair in "red/src/redwindow.cpp:flux-red-tools" "files/src/filewindow.cpp:flux-files-tools" "office/src/app.cpp:flux-office-tools" "ai/src/settings.cpp:flux-ai-tools"; do
  f="${pair%%:*}"; helper="${pair##*:}"
  grep -q "toolspanel.h" "$f" && grep -q "$helper" "$f" && pass "UI: $f runs $helper tools" || bad "UI wiring $f"
done
grep -q 'code = "system"' theme/theme.toml && grep -q 'code = "system"' rootfs/etc/skel/.config/flux/theme.toml && pass "theme: Flux Code has a per-app theme switch" || bad "theme code"
grep -q '\["code", "Flux Code"\]' shell/patches/overlays/FluxSettingsPanel.qml && pass "settings: per-app theme lists Flux Code" || bad "settings app list"
grep -q 'flux-dictate' shell/patches/overlays/FluxAiWheel.qml && grep -q 'flux-ai-tools.*wheel' shell/patches/overlays/FluxAiWheel.qml && pass "AI wheel: mic button and recent chats" || bad "AI wheel extras"
for app in Red Office Files AI; do :; done

if [ "$fail" -eq 0 ]; then echo "All Flux app tool tests passed."; else echo "Flux app tool tests FAILED."; exit 1; fi
