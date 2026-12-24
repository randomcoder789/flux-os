#!/usr/bin/env bash
# Tests for Flux Code: the native editor app and its helper engine.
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
export FLUX_CODE_DIR="$TMP/code"
export XDG_CONFIG_HOME="$TMP/config"
export HOME="$TMP/home"
mkdir -p "$HOME"

# 1. App sources and packaging
for f in code/CMakeLists.txt code/PKGBUILD code/src/main.cpp code/src/flux_theme.h; do
  [ -f "$f" ] && pass "flux-code: $f present" || bad "flux-code missing $f"
done
grep -q "find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Gui)" code/CMakeLists.txt && pass "flux-code: Qt6 Widgets and Gui only" || bad "flux-code qt modules"
! grep -qi "webengine\|electron\|node" code/CMakeLists.txt && pass "flux-code: no WebEngine, Electron or Node runtime linked" || bad "flux-code heavy dependency"
grep -q "flux-code" packages/aur.list && grep -q "^flux-code$" profiles/flux/packages.x86_64 && pass "flux-code: packaged in aur.list and profile" || bad "flux-code packages"
grep -q 'elif \[ "\$pkg" = "flux-code" \]' tools/build-aur.sh && pass "flux-code: build-aur script stages code/" || bad "flux-code build-aur"
grep -q "Exec=/usr/bin/flux-code" rootfs/usr/share/flux/applications/flux-code.desktop && pass "flux-code: desktop entry" || bad "flux-code desktop entry"
grep -q "flux-code.svg" rootfs/usr/share/flux/applications/flux-code.desktop && [ -f rootfs/usr/share/flux/icons/flux-code.svg ] && pass "flux-code: icon" || bad "flux-code icon"

# 2. Editor features in source
for needle in "QFileSystemModel" "setTabsClosable" "toggleSplit" "searchDialog" "Highlighter" "QSyntaxHighlighter" \
              "lineAreaPaint" "auto-indent" "m_termOut" "gitAction" "m_problems" "commandPalette" "Ctrl+P" \
              "Ctrl+Shift+F\|Search across files" "language" "copilotDialog" "aiAsk" "flux::theme::apply(app, QStringLiteral(\"code\"))"; do
  grep -qi -- "$needle" code/src/main.cpp && pass "flux-code: source has $needle" || bad "flux-code source missing $needle"
done
grep -q "openFileFromCli" code/src/main.cpp && grep -q "flux_theme.h" code/src/main.cpp && pass "flux-code: opens files from CLI and follows Flux theme" || bad "flux-code theme/CLI"
grep -q "device sign-in\|github.com/login/device" rootfs/usr/local/bin/flux-code-tools && grep -q "Never asks for a password\|never asks for your GitHub password" rootfs/usr/local/bin/flux-code-tools && pass "flux-code: Copilot uses GitHub OAuth device flow and never asks for a password" || bad "flux-code copilot flow"

# 3. Helper engine
"$BIN/flux-code-tools" extensions list | grep -q "flux.python" && pass "code-tools: extension marketplace list" || bad "code-tools extensions list"
"$BIN/flux-code-tools" extensions install flux.python | grep -q "installed flux.python" && pass "code-tools: install extension" || bad "code-tools install"
grep -q "flux.python" "$FLUX_CODE_DIR/extensions.json" && grep -q '"python"' "$FLUX_CODE_DIR/languages.json" && pass "code-tools: extension and language pack saved locally" || bad "code-tools extension state"
"$BIN/flux-code-tools" extensions remove flux.python | grep -q "removed" && pass "code-tools: remove extension" || bad "code-tools remove"
"$BIN/flux-code-tools" languages list | grep -q "python" && "$BIN/flux-code-tools" languages install rust | grep -q "rust-analyzer" && pass "code-tools: language packs with LSP and debug info" || bad "code-tools languages"
"$BIN/flux-code-tools" extensions import | grep -qi "VS Code compatibility" && pass "code-tools: says what VS Code extension support works" || bad "code-tools vscode compat"
printf 'def add(a, b):\n    return a + b\n' > "$TMP/ok.py"
"$BIN/flux-code-tools" check "$TMP/ok.py" | grep -q "no problems" && pass "code-tools: problems check passes valid Python" || bad "code-tools check ok"
printf 'def broken(:\n' > "$TMP/bad.py"
"$BIN/flux-code-tools" check "$TMP/bad.py" >/dev/null; [ $? -ne 0 ] && pass "code-tools: problems check reports a syntax error" || bad "code-tools check bad"
mkdir -p "$TMP/proj"
printf 'needle here\n' > "$TMP/proj/a.txt"
"$BIN/flux-code-tools" search "$TMP/proj" "needle" | grep -q "a.txt:1" && pass "code-tools: search across files" || bad "code-tools search"
"$BIN/flux-code-tools" copilot status >/dev/null; [ $? -ne 0 ] && pass "code-tools: Copilot status reports signed out" || bad "code-tools copilot status"
cat > "$TMP/fake-ai" <<'EOF'
#!/usr/bin/env bash
echo "AI-REPLY: $2"
EOF
chmod +x "$TMP/fake-ai"
FLUX_AI_PICK="$TMP/fake-ai" "$BIN/flux-code-tools" ai explain --text "print(1)" | grep -q "AI-REPLY" && pass "code-tools: AI helper uses flux-ai-pick" || bad "code-tools ai"
FLUX_AI_PICK="$TMP/fake-ai" "$BIN/flux-code-tools" copilot complete --text "echo 1" | grep -q "AI-REPLY" && pass "code-tools: completion falls back to Flux AI providers" || bad "code-tools completion"
grep -q "secret-tool" rootfs/usr/local/bin/flux-code-tools && ! grep -q "sk-or-v1-" rootfs/usr/local/bin/flux-code-tools && pass "code-tools: Copilot token lives in the system keyring" || bad "code-tools token storage"

# 4. Idle memory target is documented and the app has no heavy runtime
grep -q "150 MB" docs/flux-code.md && grep -qi "no Electron\|no Chromium" docs/flux-code.md && pass "flux-code docs: low-RAM target and no Electron" || bad "flux-code docs"

# 5. Other Flux apps link a light native editor shortcut where useful
grep -q "flux-code" rootfs/etc/skel/.config/mimeapps.list && pass "flux-code: default text editor in mimeapps" || bad "flux-code mimeapps"

if [ "$fail" -eq 0 ]; then echo "All Flux Code tests passed."; else echo "Flux Code tests FAILED."; exit 1; fi
