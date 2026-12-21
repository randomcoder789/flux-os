# OneDrive

## What Flux uses

Microsoft does not publish an official OneDrive desktop app for Linux. Flux uses the free, open-source **OneDrive Client for Linux** by abraunegg.

- Arch package: `onedrive-abraunegg` (AUR, version 2.5.12 at the time of writing).
- It is built by `tools/build-aur.sh` and installed in the default image.
- Command: `onedrive` (from the package).
- User service: `onedrive.service` (`systemctl --user`).

The client signs in to a Microsoft account, keeps a local folder synced both ways, and runs in monitor mode. It is not a file manager and it has no tray icon.

## Set it up

Run:

```bash
flux onedrive setup
```

It asks three things:

1. **Sync folder.** Press Enter for `~/OneDrive`, or type another folder. A relative path is placed inside your home folder.
2. **Microsoft sign-in.** On the first run, `onedrive` prints a URL and a code. Open the URL in a browser, sign in, and follow the prompts. It may ask you to press Enter in the terminal to finish.
3. **Service.** Flux enables and starts `onedrive.service` for your user. It starts again after every login, as long as you have not paused it.

The first sync can take a long time if your OneDrive holds many files. Leave the tablet on Wi-Fi until `flux onedrive status` shows the service active and the sync finishes. Check progress with:

```bash
journalctl --user -u onedrive -f
```

## Check, pause and resume

```bash
flux onedrive status      # sign-in state, sync folder, service state, excludes
flux onedrive pause       # stop syncing now; it stays paused after login
flux onedrive resume      # allow syncing again and start the service
```

`status` never prints your sign-in token. It only says whether the token file exists.

`flux-autostart` starts `onedrive.service` after login when `~/.config/onedrive/config` exists and the pause marker `~/.config/flux/onedrive-paused` does not exist. Pause also stops the service right away.

To sign in again (for example after changing your Microsoft password):

```bash
flux onedrive pause
rm ~/.config/onedrive/refresh_token
flux onedrive setup
```

## What syncs and what does not

**Syncs:**

- Files and folders in OneDrive Personal and OneDrive for Business that the client supports, both ways.
- Renames, edits and deletes. A delete on one side is applied on the other side after the client sees it.
- OneDrive shared folders can be enabled in the client configuration, but they are off by default. `flux onedrive setup` leaves them off.

**Does not sync or is not included:**

- **Files marked "online only"** (OneDrive Files On-Demand placeholders). Linux does not have the Windows cloud-files driver. The client does not read such a placeholder as a normal file. **Files marked "online only" must sync down before you open them.** To make sure a folder is available offline, open it in OneDrive on Windows and choose **Always keep on this device**, wait for the sync to finish, and then use it in Flux. If a file is missing locally, check `journalctl --user -u onedrive` and sync it from another device first.
- **OneDrive cloud-only features:** version history, the recycle bin UI, sharing links, Office co-authoring, and "Files Restore" are not part of this client. Use the OneDrive website for those.
- **Windows desktop folders that are not in OneDrive:** Desktop, Documents and Pictures stay local to each system unless you add them to OneDrive in Windows. OneDrive does not sync application settings, the Windows registry, or program files.
- **SharePoint site libraries and Teams files** are not synced unless they appear as normal folders in your OneDrive. Some business tenants block third-party clients or need an administrator to allow the app.
- **Symlinks** are skipped (`skip_symlinks = "true"`).
- **Running as root.** Do not run `onedrive` with `sudo`. It uses your user service and your own configuration.

## Default exclude list

`flux onedrive setup` writes `~/.config/onedrive/config` with mode `600`. It excludes small junk files so they do not fill OneDrive or the local disk:

| Setting | Value | What it excludes |
|---|---|---|
| `skip_file` | `~*`, `.~*`, `*.tmp`, `*.swp`, `*.partial`, `Thumbs.db`, `desktop.ini`, `.DS_Store` | Office lock/temp files, editor swap and partial downloads, Windows and macOS folder junk |
| `skip_dir` | `node_modules`, `__pycache__`, `venv` | Node.js dependency trees, Python bytecode caches, Python virtual environments |
| `skip_dotfiles` | `true` | Every file and folder whose name starts with `.` (including `.git`, `.cache`, `.config`) |
| `skip_symlinks` | `true` | Symbolic links that point outside the sync folder |

The config also sets `monitor_interval = "300"` seconds and `monitor_fullscan_frequency = "12"` (one full scan every 12 monitor cycles, about one hour). This cuts disk scanning on a tablet.

To change the list, edit `~/.config/onedrive/config` and restart the service:

```bash
systemctl --user restart onedrive.service
```

Patterns are case-insensitive and use `|` between entries. Do not add a slash to a directory name unless you want to match a path.

## Where the login is kept

The Microsoft sign-in token is stored only in:

```text
~/.config/onedrive/refresh_token
~/.config/onedrive/items.sqlite3
```

Both files are created by `onedrive` in Matt's home folder. They are **not** in the image, not under `/etc`, and not in this repository. The image only contains the package, the `flux` commands, and the excludes template inside `flux`.

To remove all OneDrive state from the tablet:

```bash
systemctl --user disable --now onedrive.service
rm -rf ~/.config/onedrive ~/.config/flux/onedrive-paused
```

Your local synced folder is not deleted by that command. Delete it yourself if you also want the local copy gone.

## Limits and untested items

- The AUR package compiles with `ldc` and `liblphobos`. `tools/build-aur.sh` installs both. The build has not run on this Windows host.
- Sign-in, two-way sync, pause/resume, and the Files On-Demand limit were **not** tested on a real Microsoft account here.
- The `flux onedrive` logic was tested with stub tools only. See `docs/test-plan.md`.
- OneDrive support can stop working if Microsoft changes its sign-in flow. Update the AUR package with `pacman -Syu` through `flux update`, or check the abraunegg project for news.
