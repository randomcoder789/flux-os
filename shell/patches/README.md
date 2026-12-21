# Flux shell patches

`shell/upstream/` is an unmodified copy of Rime Shell at commit
`242ecd15663cadb9be3a15197084eaffdbbac28b`. Flux does not edit it in place.

`shell/patches/apply.sh <destination>` copies upstream to a build or staging
directory and applies these changes there:

| File | Change |
|---|---|
| `src/assets/wallpapers/rime-shell-default-0.png` | Replace the first bundled wallpaper with the Flux default wallpaper |
| `src/components/FluxOnScreenKeyboard.qml` | Add the in-surface touch keyboard |
| `src/windows/Lockscreen.qml` | Add the keyboard to the session-lock surface, with show/hide and reset on each lock |
| `src/state/IpcManager.qml` | Add the `keyboard-toggle` IPC target |
| `src/windows/Border.qml` | Add right-edge network swipe, left-edge power tap/swipe, bottom-left power tap, and bottom-centre keyboard swipe |
| `src/modules/Center/CenterContent.qml` | Add swipe-down on the centre notch for the dashboard |
| `src/services/ReleaseService.qml` | Disable the Rime OS release page check at login (Flux has no rpm-ostree) |
| `src/services/UpdateStateService.qml` | Disable the 30 s update-checker re-arm poll; keep file watches |

The original Rime Shell MIT licence stays in `LICENSE`. The patched copy is
installed at `/usr/share/rime-shell`. Rime Shell's internal config directory
stays `~/.config/rime-shell` so upstream behaviour and migrations still work.

To check that the patch applies without building:

```bash
tmp="$(mktemp -d)"
shell/patches/apply.sh "$tmp/rime-shell"
rm -rf "$tmp"
```

The QML is checked with `qmllint` when it is available in the build container.
It has not been run in a live Quickshell session in this environment.
