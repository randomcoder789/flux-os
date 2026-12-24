# Flux AI and AI control

Flux has a shared local AI helper, a side panel in the shell, and the existing **AI Start**, **AI Chat** and **Freebuff** entry points.

## Existing entry points

1. **AI Start** opens OpenRouter chat and Freebuff together. Use the **AI Start** launcher, **SUPER + Alt + A**, or `flux ai start`. The AI wheel is on **SUPER + A** and the keyboard emoji key.
2. **AI Chat** opens only OpenRouter's chat page in the current browser.
3. **Freebuff** opens a terminal in `~/Projects` and runs the Freebuff coding agent.

Freebuff installs per user with `flux ai freebuff`: `npm install --global --prefix "$HOME/.local" freebuff@latest`, then `freebuff login`. It needs no OpenRouter key. The **Freebuff** launcher runs `flux-ai-freebuff`; if Freebuff is missing it explains how to install it.

## OpenRouter key in the system keyring

Create a key at https://openrouter.ai/keys, then run:

```bash
flux ai setup
```

The prompt hides the key. Flux stores it in the encrypted system keyring through `gnome-keyring` and `libsecret` (`secret-tool`), under `service flux-ai`, `key openrouter`. It is never written to a plain file, exported by login shells, or printed. If an old `~/.config/flux/ai.env` exists, `flux ai setup` imports its key when you press Enter at the prompt, then removes the old file.

```bash
flux ai status               # key present in keyring, helper state, AI control state, Freebuff
```

`flux ai status` never prints the key. The helper reads the key from the keyring using `secret-tool lookup service flux-ai key openrouter`. If the keyring is locked, setup and chat fail with a clear message instead of falling back to a file.

## Shared helper

- `flux-ai-helper` is one C++/Qt6 helper per user. It starts on the first request over a private Unix socket (`$XDG_RUNTIME_DIR/flux/ai/ai.sock`) and exits after 5 minutes idle.
- It does not start at login. There is no web view and no Electron.
- `flux-ai-client` sends a request; it starts the helper on demand when the socket is missing. It can attach context text and an optional screenshot.
- Data goes to OpenRouter only when Matt presses **Send** in the panel or runs the client.
- Model default: `openai/gpt-4o-mini`; override with `FLUX_AI_MODEL` or `~/.config/flux/ai.toml`.

## Side panel

Press **SUPER+SHIFT+A**, tap **Flux AI Panel** in the launcher, or run `flux ai panel`. The panel is a QML overlay in the patched Rime Shell. It is built only while open and destroyed on close. It is not loaded at login.

- **Read window** is opt-in for each use. It asks `flux-ai-context` for the focused window: niri IPC, app context, terminal output tail and a `grim` screenshot. A red bar shows **SCREEN READING ON - capture in progress** while it works.
- The panel shows a preview of exactly what will be sent, including screenshot notice. **Send** sends that previewed context. Nothing is read in the background.
- Actions: **Explain**, **Summarise**, **Draft**, **Fix**, **Ask**; ask about the open file, copy the answer, and clear history (`~/.local/share/flux/ai/history.json`, local only).
- Target app is the focused window when the panel opens.
- Sources:
  - **Browser**: URL, title, visible page text; never private windows. It reports only that a password or payment field has focus, never the value. The context is suppressed while a private window is open.
  - **Office**: file, mode, selection/slide and warnings.
  - **Red**: active run state, command, fake-network state and output tail.
  - **Files**: folder, selection, and a text preview up to 64 KiB.
  - **Terminal**: `flux-terminal` runs foot through `flux-ai-term-bridge`, a PTY bridge that keeps an output-only 64 KiB tail in the private runtime directory. Typed input is never recorded. Older terminals fall back to a screenshot.
- AI may propose file delete, money, password or send actions. None run without Matt's yes.

## AI control

`flux-ai-inputd` is a small broker that runs only while control is on. It creates two named virtual mice (`Flux AI Mouse 1`, `Flux AI Mouse 2`) and two named virtual keyboards (`Flux AI Keyboard 1`, `Flux AI Keyboard 2`) through Linux uinput, and destroys them on stop.

```bash
flux ai control status
flux ai control on        # prompts for ENABLE
flux ai control off
flux-ai-control approve payment --confirm YES
flux-ai-control move 40 0
flux-ai-control click left
flux-ai-control type "hello"
flux-ai-control key ctrl+l
flux-ai-control scroll -3
flux-ai-control drag 0 0 120 40
flux-ai-control screenshot
```

- Local API: relative move, click, type, key combo, scroll, drag, screenshot.
- Typing uses the current US layout; unsupported characters are refused. Absolute move-to-pixel is not promised as a mouse.
- **On niri:** several named devices exist to the kernel, but niri merges all pointers into one cursor and all keyboards into the focused window. There is one cursor and one keyboard focus. AI cannot target a background window, bypass the lock screen or dialogs, or move two cursors at once. Simultaneous moves fight.
- **Safety:** off by default and on every login. Only Matt can enable it, by typing `ENABLE`. AI processes are refused on the admin socket (`control.sock`). Matt approves a short plan. A red **AI CTRL** badge and panel bar show when it is on; `control.state` records `on:<action>` for the badge.
- **Kill switch:** **SUPER+SHIFT+X** (also **SUPER+CTRL+SHIFT+X**) runs `flux-ai-panic`, which turns control off, stops the helper and broker, releases keys/buttons, destroys devices and removes state files.
- Auto-off on session lock, suspend or logout.
- Delete, money, password and send actions always need Matt's yes. Browser reports only that a password or payment field has focus. Password default: Matt types it (the broker refuses typing into a reported password field). Payment clicks need a one-time approval for 60 seconds; there is no remember option and AI cannot approve. Detection is best effort; delete and send are not detected automatically, so Matt supervises. Every action, including refusals, is logged to `~/.local/share/flux/ai/control.log`.
- `flux security` also checks the firewall, ports, updates, lock and encryption. See `docs/security.md`.

## Launchers

| Entry | File | Action |
|---|---|---|
| AI Start | `/usr/share/flux/applications/flux-ai.desktop` | Open OpenRouter chat and Freebuff together (also **SUPER + Alt + A**, `flux ai start`) |
| AI Chat | `/usr/share/flux/applications/flux-ai-chat.desktop` | Open OpenRouter chat in the current Flux browser |
| Freebuff | `/usr/share/flux/applications/flux-freebuff.desktop` | Open Freebuff in `~/Projects` in `foot` |
| Flux AI Panel | `/usr/share/flux/applications/flux-ai-panel.desktop` | Open the side panel (also **SUPER + SHIFT + A**, `flux ai panel`) |

## Model picker (local first)

`flux-ai-pick` chooses the AI backend in a fixed order: **local** (Ollama, `FLUX_AI_LOCAL_CMD` or `llama-cli`), then **OpenRouter** through `flux-ai-client`, then **Freebuff**. Local is the default, so Flux works offline when a local model is installed. The choice is saved in `~/.config/flux/ai.toml` under `[pick]`.

```
flux ai model show                    # current pick and why
flux ai model status                  # which providers are ready
flux ai model set auto                # local, then OpenRouter, then Freebuff
flux ai model set local NAME          # one local model
flux ai model set openrouter MODEL    # one OpenRouter model (key stays in the keyring)
flux ai model set freebuff            # Freebuff
flux ai model reset                   # back to auto
```

The AI wheel, the Flux Browser side panel, `flux-studio` (Shots AI tools) and `flux-link` `ai` jobs use the picker, so they all follow the same choice. `flux-studio` checks `flux-ai-pick` before it falls back to `flux-ai-client`. If the chosen provider is not ready, the command prints what is missing and the next step.

## Limits

- C++/Qt code and QML here have not been compiled or run on Windows. Keyring unlock through greetd, uinput control and the panel need Linux and Surface tests.
- Password/payment detection is best effort and depends on the browser reporting focus.
- Local mode sends nothing off the tablet. OpenRouter and Freebuff mode: model behaviour and data handling are governed by that provider's terms.

## UI context and theme

The Flux AI context helper tells the model that the UI is Rime-inspired (github.com/AndreNijman/rime-os) with its own cozy, eccentric, futuristic Flux identity. It also says the look is user-customisable through `~/.config/flux/theme.toml` and Flux Settings -> Appearance, so the AI can suggest restyles when asked. The AI wheel (SUPER+A or the emoji key) runs Explain, Fix, Summarise, Rewrite or Screenshot to AI on what is on screen. `ai.wheel_actions` in `theme.toml` picks which actions show. `docs/theme.md` has the full theme details.
