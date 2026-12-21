# Flux Browser

## What it is

Flux Browser is Flux's own small web browser. It is a native C++/Qt app in the `browser/` folder. It uses **Qt WebEngine** for the web engine, which is Chromium. It is not a new engine written from scratch.

Why Qt WebEngine:

- Qt is already in Flux for Rime Shell and Quickshell.
- It gives Chromium with tabs, print to PDF, find in page, zoom, private profiles and request blocking in one package (`qt6-webengine`).
- Chromium Embedded Framework is not packaged for Arch and needs a larger custom build. ungoogled-chromium is a separate full browser, so a custom front end would be more work and a second large browser stack.

Flux Browser is built from `browser/` by `tools/build-aur.sh` into the local repository as the package `flux-browser`. It is in the default image through `packages/aur.list`. The package installs `/usr/bin/flux-browser`.

> **Build status on this host:** the source, build files and package recipe are written. This Windows host has no C++ compiler, CMake, Qt or Qt WebEngine, so **Flux Browser has not been compiled or run here**. The Linux build and a real launch are still required. See `docs/test-plan.md`.

## What it does

- Tabs: open, close, move, and add with the large **+** button.
- Address bar: type a web address or search words (DuckDuckGo search when the text is not an address). Back, Forward, Reload/Stop and Home buttons.
- **Large touch buttons** on the toolbar and a **Keyboard** button that toggles the Flux on-screen keyboard (`flux-keyboard toggle`). Text fields also accept the normal Wayland on-screen keyboard.
- **Bookmarks**: bookmark the current page from the Menu, and open saved bookmarks from the Bookmarks submenu.
- **History**: recent pages are saved for normal windows and shown in the History submenu. You can clear it there.
- **Downloads**: downloads go to `~/Downloads`. Progress and the result appear in the status bar. The Downloads submenu lists recent files and opens the folder.
- **Find in page**: a find bar with Next and Previous.
- **Zoom**: zoom in, zoom out, and reset to 100%.
- **Full screen**: the Full screen menu item (F11) and web pages that request full screen.
- **Print to PDF**: saves the current page as a PDF file through a save dialog.
- **Private window**: Menu → New private window uses an off-the-record profile with no saved cookies, cache or history. Bookmarks and downloads are shared with normal windows.
- **Ad blocking on by default** with a shield button. See below.
- **Tab sleeping**: background tabs that are not looked at for the sleep time are discarded to free their memory. Tap the tab to wake it and load it again. The default sleep time is 5 minutes. Set it in `~/.config/flux/flux-browser.conf` (`[General]` / `tabSleepMinutes=<1-240>`) or with `FLUX_BROWSER_SLEEP_MINUTES=1` for a test.
- **Desktop and dock entry**: `/usr/share/applications/flux-browser.desktop` is named **Flux Browser**. `/etc/xdg/mimeapps.list` makes it the default for web pages and `http`/`https` links. The user state file is `~/.config/flux/browser` with `flux-browser` in it.

## What it does not do

These are cut on purpose:

- No session restore.
- No workspaces.
- No calendar.
- No mail.
- No RSS reader.
- No reading list.
- No sync or account.
- No VPN.
- No notes.
- No extra side panel.
- No extensions, no extension gallery, and no extension running in the background.

There is also no PDF editor, no built-in ad-block filter editor, and no 802.1X enterprise Wi-Fi UI (that is separate from the browser; see `docs/surface-pro-9.md`).

## Ad blocking

Flux Browser blocks ads and trackers by default, in the style of Brave: request blocking plus element hiding.

- The starter lists are **EasyList** and **EasyPrivacy** in `/usr/share/flux/browser/filters/`. Both files are shipped in the image.
- A weekly systemd timer (`flux-browser-filters.timer`) runs `/usr/local/bin/flux-browser-update-filters`. It downloads fresh lists from `easylist.to` with `curl` into `/var/lib/flux/browser/filters/`. The browser uses those copies first and falls back to the starter copies. The timer is enabled in the installed image.
- The C++ interceptor in `browser/src/adblock.cpp` blocks matching requests. It supports host rules such as `||example.com^`, pattern rules, `@@` exception rules, `third-party`, `~third-party`, and `domain=` options.
- Element hiding rules (`##selector` and `domain##selector`) are collected and injected as CSS when a page loads.
- The **Shield** button shows the number of blocked requests on the page. Its menu has a per-site on/off switch. The switch is saved in `~/.config/flux/flux-browser.conf` under `adblock/disabledSites`.

Limits, stated plainly:

- This is a small Adblock Plus style engine, not a full Brave engine. It does **not** implement every EasyList/EasyPrivacy option. Rules with unsupported options, procedural cosmetic filters, and cosmetic exceptions are skipped. Some ads may get through; normal page content is preferred over overblocking.
- The starter lists are dated 2026-12-21. The first timer run needs internet access.
- The ad block code has **not been compiled or tested against real pages on this host**.

## How to swap the browser

Flux Browser is built into the OS. `flux browser` can still swap in Firefox, Zen Browser or LibreWolf from Flatpak in one step.

```bash
flux browser current
flux browser set firefox       # install Flatpak Firefox and make it the default
flux browser set zen           # Zen Browser from Flathub
flux browser set librewolf     # LibreWolf from Flathub
flux browser set flux-browser  # go back to the built-in Flux Browser
flux browser remove            # remove the swapped Flatpak and return to Flux Browser
flux browser open [url]        # open the current browser
```

- `flux browser set firefox` installs Firefox and sets it as the default. **Flux Browser stays installed** because it is part of the OS.
- `flux browser set flux-browser` removes the swapped Flatpak browser and makes Flux Browser the default again.
- `flux browser remove` uninstalls the swapped Flatpak browser and returns to Flux Browser. When Flux Browser is already the active browser, it says that Flux Browser is built in and cannot be removed.
- `flux browser current` prints `flux-browser`, `firefox`, `zen`, `librewolf` or `none`.

The **Browse** desktop entry is now **Flux Browser** and runs `/usr/local/bin/flux-browser-open`. If another browser is selected, that launcher opens the selected browser.

## Build and package

| File | Purpose |
|---|---|
| `browser/CMakeLists.txt` | CMake build for the C++/Qt6 app |
| `browser/PKGBUILD` | Local package recipe for `flux-browser` |
| `browser/src/main.cpp` | App start and touch-friendly style |
| `browser/src/browserwindow.cpp/.h` | Tabs, toolbar, menus, tab sleep, private window, downloads, print, find, zoom |
| `browser/src/adblock.cpp/.h` | Filter list loading, request blocking, element hiding, per-site switch |
| `browser/filters/` | Reference copies of the starter filter lists |

`tools/build-aur.sh` copies `browser/` into its build folder and runs `makepkg` for `flux-browser`. It installs `qt6-webengine`, `qt6-base`, `cmake` and `ninja` requirements through the package recipe and base package list.

## Testing it on Linux

After a Linux build or install:

```bash
flux browser current                 # flux-browser
flux-browser                         # launch from a terminal
flux browser set firefox             # Flatpak install, default changes, Flux Browser stays
flux browser set flux-browser        # Flatpak removed, default returns
systemctl status flux-browser-filters.timer
systemctl start flux-browser-filters.service
```

Check tabs, address bar, back/forward/reload/stop/home, bookmarks, history, downloads, find, zoom, full screen, print to PDF, private window, the Keyboard button with the on-screen keyboard, the Shield count and site switch, and tab sleeping with `FLUX_BROWSER_SLEEP_MINUTES=1`. None of these runtime checks were possible on this host.

## Hardening

- Public `http://` navigation upgrades to `https://` (localhost and loopback stay usable).
- Third-party cookies are blocked with Chromium's phase-out flag.
- Every download asks first, with file name and source, and is never opened automatically.
- The Qt WebEngine renderer sandbox stays on.
- The browser writes opt-in AI panel context (URL, title, visible page text) only while active and never when a private window is open. It reports only that a password or payment field has focus, never its value.
