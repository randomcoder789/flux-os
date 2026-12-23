#!/usr/bin/env bash
# Source and script checks for Flux AI, keyring, panel, context and control.
# No compiler, keyring daemon or Linux kernel is needed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "test-ai: FAIL: $*" >&2; exit 1; }
ok()   { echo "test-ai: ok: $*"; }
need() { grep -Fq -- "$2" "$ROOT/$1" || fail "$1: missing: $2"; }

# 1. Helper reads the key from the system keyring, never from a plain file.
need ai/src/helper.cpp 'secret-tool'
need ai/src/helper.cpp 'flux-ai'
need ai/src/helper.cpp 'openrouter'
need ai/src/helper.cpp 'The finished handler owns buf and done'
need ai/src/client.cpp '--context-text'
need rootfs/usr/share/flux/applications/flux-ai.desktop 'Super+Alt+A'
! grep -q 'OPENROUTER_API_KEY' "$ROOT/ai/src/helper.cpp" || fail "helper reads the key from an environment variable"
! grep -Rq 'ai\.env' "$ROOT/rootfs/usr/local/bin/flux-session" "$ROOT/rootfs/usr/local/bin/flux-autostart" "$ROOT/rootfs/etc/profile.d/flux-ai.sh" 2>/dev/null \
  || fail "session scripts still load a plain ai.env file"
need rootfs/usr/local/bin/flux 'secret-tool store'
need rootfs/etc/pam.d/greetd 'pam_gnome_keyring.so'
ok "AI key is stored in and read from the system keyring, not plain files or environment"

# 2. Side panel is opt-in with preview, indicator and lazy loading.
need shell/patches/overlays/FluxAiPanel.qml 'Read window'
need shell/patches/overlays/FluxAiPanel.qml 'SCREEN READING ON'
need shell/patches/overlays/FluxAiPanel.qml '"Send"'
need shell/patches/overlays/FluxAiPanel.qml 'Send to OpenRouter only when you press Send'
need shell/patches/overlays/FluxAiPanel.qml 'No window read yet. Reading is opt-in.'
need shell/patches/apply.sh 'active: Popups.aiPanelOpen'
need shell/patches/apply.sh 'LazyLoader {'
need shell/patches/apply.sh 'target: "ai-panel"'
need shell/patches/overlays/FluxAiBadge.qml 'AI CTRL'
need rootfs/etc/skel/.config/niri/config.kdl 'Mod+Shift+A'
need rootfs/etc/skel/.config/niri/config.kdl 'Mod+Shift+X'
need rootfs/etc/skel/.config/niri/config.kdl 'Mod+Ctrl+Shift+X'
need rootfs/usr/local/bin/flux-ai-panic 'flux-ai-inputd'
need rootfs/usr/local/bin/flux-ai-panic 'flux-ai-helper'
ok "panel reads only on Read window, previews before Send, and has a lazy loader, badge and kill switch"

# 3. Context sources and privacy rules.
need browser/src/browserwindow.cpp 'g_privateWindows > 0'
need browser/src/browserwindow.cpp 'sensitive_kind'
need ai/src/context.cpp 'A %1 field has focus'
need browser/src/main.cpp '--test-third-party-cookie-phaseout'
! grep -q -- '--no-sandbox' "$ROOT/browser/src/main.cpp" || fail "browser disables the WebEngine sandbox"
need browser/src/fluxwebpage.cpp 'setScheme(QStringLiteral("https"))'
need browser/src/fluxwebpage.cpp 'isLoopbackHost'
need browser/src/browserwindow.cpp 'Download file?'
need browser/src/browserwindow.cpp 'will NOT open automatically'
need office/src/app.cpp 'flux-office'
need ai/src/context.cpp 'window-only'
need ai/src/termbridge.cpp 'It never records typed input'
need files/src/filewindow.cpp 'text_omitted'
ok "browser, Office, Red, Files and terminal context rules are present"

# 4. AI control safety: off by default, Matt confirmation, password refusal, one-time approval.
need ai/src/inputd.cpp 'The AI cannot turn control on or approve its own actions. Matt must do it.'
need ai/src/inputd.cpp 'Confirmation missing. Type ENABLE.'
need ai/src/inputd.cpp 'This looks like a password field. Matt must type passwords himself.'
need ai/src/inputd.cpp 'one action only'
need ai/src/inputd.cpp 'Session locked. AI control is now off.'
need ai/src/inputd.cpp 'SUPER+SHIFT+X'
need ai/src/inputd.cpp 'Flux AI Mouse 1'
need ai/src/inputd.cpp 'Flux AI Keyboard 1'
need ai/src/inputd.cpp 'audit(QStringLiteral("action")'
need ai/src/control.cpp 'ENABLE'
need ai/src/control.cpp 'YES'
need ai/src/control.cpp 'AI control is off. Matt must turn it on'
need rootfs/usr/local/bin/flux-ai-panic 'flux-ai-helper'
ok "control broker starts off, requires Matt, refuses password typing, gates payment and logs actions"

# 5. Kill switch script runs and clears control state.
RUNTIME="$TMP/run"; STATE="$TMP/state"
mkdir -p "$RUNTIME/flux/ai" "$STATE/flux/ai"
: > "$RUNTIME/flux/ai/control.on"
printf '999999\n' > "$STATE/flux/ai/inputd.pid"
XDG_RUNTIME_DIR="$RUNTIME" XDG_STATE_HOME="$STATE" bash "$ROOT/rootfs/usr/local/bin/flux-ai-panic" > "$TMP/panic.log" 2>&1 || { cat "$TMP/panic.log" >&2; fail "panic script failed"; }
[ ! -e "$RUNTIME/flux/ai/control.on" ] || fail "panic did not remove control.on"
grep -q 'AI control stopped' "$TMP/panic.log" || fail "panic message missing"
ok "kill switch clears control state and reports"

echo "test-ai: all tests passed"
