# Flux Code

Flux Code is Flux's light native code editor. It is a Qt 6 Widgets app in
`code/`, built as the local package `flux-code` by `tools/build-aur.sh`. It
uses Qt6::Widgets and Qt6::Gui only: no Electron, no Chromium, no embedded
browser and no Node runtime for the editor itself.

## What it does

- file tree (`QFileSystemModel`), double-click to open;
- tabs, split view (open a second editor pane beside the first);
- find and replace, quick open (Ctrl+P), search across files (Ctrl+Shift+F);
- syntax highlighting for Python, JavaScript/TypeScript, C/C++, Rust, Go,
  shell, Markdown and JSON, line numbers, auto-indent, comment toggle and
  duplicate line;
- integrated terminal (runs commands in the open folder);
- Git panel: status, diff, branches, commit and push (`git` on PATH);
- Problems panel: syntax check for Python, shell, JSON and JavaScript;
- command palette (Ctrl+Shift+P) and VS Code-like shortcuts;
- Extensions marketplace, language packs and LSP;
- GitHub Copilot through the user's own GitHub sign-in (OAuth device flow);
- local AI, OpenRouter and Freebuff through the shared `flux-ai-pick` picker.

## Extensions and VS Code

`flux-code-tools extensions list|install|remove` manages the built-in
extension set, saved in `~/.config/flux/code/extensions.json`. Language packs
(`languages list|install`) record the LSP server and debugger for Python,
JS/TS, C/C++, Rust, Go, shell and Markdown. The helper tells you the package
to install when the server binary is missing (`pylsp`, `clangd`,
`rust-analyzer`, `gopls`, ...).

VS Code compatibility is a practical slice: the metadata in a VS Code
extension's `package.json` (grammars and language contributions) can be
imported with `flux-code-tools extensions import --path DIR`. Arbitrary
extension activation code that needs the Node runtime is not run; the helper
says so plainly.

## GitHub Copilot sign-in

`flux-code-tools copilot login` starts the GitHub OAuth device flow
(`github.com/login/device`). You type the short code on GitHub in your browser.
Flux Code never asks for your GitHub password. The token is stored in the
system keyring through `secret-tool` (service `flux-code-copilot`). If no
token is signed in or a Copilot request fails, completion falls back to the
shared Flux AI picker (local model first, then OpenRouter, then Freebuff). No
key is hardcoded.

## Themes and touch

Flux Code calls `flux::theme::apply(app, "code")`, so it follows the six theme
presets live and supports a per-app override in Settings (`code = "system"`
or one of the preset names in `theme.toml` `[apps]`). Buttons are large enough
for touch and the app works with mouse and keyboard.

## Memory target

Target idle memory is under 150 MB. It is a single Qt Widgets process with no
web engine. This figure is a target and must be measured on a real build with
`/usr/bin/time -v` or `tests/measure-app-ram.sh`; it has not been measured in
the cloud workspace (no Qt compiler or Linux display there).

## Tests

`bash tests/test-flux-code.sh` checks the sources, packaging, helper engine
(extensions, language packs, search, problems check, Copilot state, AI
fallback) and documentation. The C++ has not been compiled in the cloud
workspace.
