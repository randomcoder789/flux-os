# Flux security

Flux is a single-user tablet system. The controls below lower common risks. They do not make Flux a hardened server, and none of them replace supervised use.

## Quick audit

```bash
flux security
```

It prints plain results for the firewall, listening ports, SSH, auto lock, root encryption, updates, root login, keyring use, `/tmp` and `/dev/shm` flags, signed packages, Secure Boot, DNS over TLS and random Wi-Fi MAC. Flux Settings has the same audit plus Firewall, Connections, Vault, Updates and AI tabs.

## Firewall and ports

- `nftables` starts at boot through `flux-firewall.service` and loads `/etc/nftables.conf`.
- Incoming traffic is dropped. Loopback, established/related traffic, ICMP, ICMPv6 and DHCP replies are allowed.
- Forwarding is dropped. Outgoing traffic is allowed.
- No service is allowed through the firewall. SSH is **not installed** and is not in any package list.
- `flux firewall status|on|off` shows or changes it. `ss -tuln` confirms whether anything listens. The Connections page lists open sockets and the owning process.
- **Limit:** a locally started server is reachable on loopback, and an app can change nftables only with admin rights.

## Root encryption (optional LUKS2)

Calamares offers **Encrypt system** for an erase-disk install or manual partitioning. LUKS2 protects the Flux root. The EFI System Partition stays unencrypted so systemd-boot, Windows and firmware updates keep working. Windows and dual boot are not changed by this option. Flux does not turn encryption on by default. `flux security` reports whether the running root is encrypted. `cryptsetup` is installed for the installer and initramfs. **This path has not been tested on real hardware yet.**

## Sandboxing

- **Flux Red tools** run through `flux-red-sandbox` (bubblewrap): private home and `/tmp`, read-only system, network only for tools that need it. Root tools ask through polkit. Risky tools need a fresh on switch for each launch.
- **Flux Office** starts through `flux-office-sandbox`: bubblewrap with no network, private `/tmp`, read-only system files, and a writable home so you can open and save documents. **Limits:** Office still reaches files in your home, and the separate no-home parsing worker is not implemented; parsing runs in the Office process inside this sandbox.
- **Flux Browser** keeps the Qt WebEngine/Chromium renderer sandbox on. Its page class upgrades public `http://` links to HTTPS, blocks third-party cookies with Chromium's phase-out flag, warns before every download and never opens a download automatically. WebEngine is not launched with `--no-sandbox`.
- **Lab and fake network** use separate network namespaces: rootless Podman on an internal network for the lab, and `ip netns` with veth links and no NAT/default route for the fake network.

## Keys and the vault

- The OpenRouter key is stored in the encrypted system keyring using `gnome-keyring` and `libsecret` (`secret-tool`). `flux ai setup` stores it and moves any old `~/.config/flux/ai.env` into the keyring, then removes the plain file.
- Login shells no longer export the key. `/etc/profile.d/flux-ai.sh`, `flux-session` and `flux-autostart` do not load it.
- `/etc/pam.d/greetd` unlocks the keyring with Matt's login. The keyring locks when the session ends.
- The small password vault uses the same keyring: `flux vault set NAME`, `flux vault get NAME`, `flux vault list`, `flux vault delete NAME`. `set` never prints the secret; `get` prints it to your terminal on purpose. Flux Settings has a Vault tab that keeps values masked.
- Keys are never written to `/etc`, `/usr`, the ISO, logs or this repository. `flux security` warns if an old plain key file still exists.

## Updates

- `flux-update-check.timer` runs daily and writes `/var/lib/flux/updates-available`. The shell badge shows when updates wait.
- `flux updates status|check|install` or the Update button in Flux Settings starts a normal update.
- `pacman` requires signatures (`SigLevel = Required DatabaseOptional`). Locally built Flux and AUR packages are signed by a Flux build key, and the build's local repository requires trusted signatures. The public key is installed at `/usr/share/flux/flux-build-key.*` for reference.
- Updates still take a btrfs rollback snapshot first.

## System hardening

`/etc/sysctl.d/99-flux-security.conf` sets:

- `kernel.kptr_restrict = 2`
- `kernel.dmesg_restrict = 1`
- `kernel.yama.ptrace_scope = 1`
- `kernel.unprivileged_bpf_disabled = 1`
- reverse-path filtering and no redirects

Other settings:

- `/tmp` and `/dev/shm` are mounted `nosuid,nodev,noexec`.
- Intel microcode is installed in the base image.
- **Secure Boot is off** in Flux version 1 because the live media and linux-surface kernel are unsigned. The README explains how to boot with it off. Do not turn it back on until signed media exists.
- Root login is disabled on the installed system (`passwd -l root`, shell `nologin`). Matt is in `wheel`; `sudo` always needs Matt's password. Build-time and test NOPASSWD rules are not in the installed OS.
- Auto lock uses `swayidle`: lock after 10 minutes idle, and before suspend or lid close (`loginctl lock-session`). Unlocking needs Matt's password. `SUPER+L` locks at once.

## Network privacy

- systemd-resolved uses DNS-over-TLS to Cloudflare and Quad9 with DNSSEC allowed to downgrade. `/etc/systemd/resolved.conf.d/flux.conf` holds the settings.
- systemd-networkd uses `MACAddressPolicy=random` for Wi-Fi links (`99-flux-wifi-random.link`). Some networks with MAC filtering may need that changed.
- The fake network and Podman lab have no route to your LAN or the internet.
- **Limit:** DoT depends on the network allowing TCP 853; if it does not, DNS fails closed because `DNSOverTLS=yes`.

## Flux Red and AI control limits

- Flux Red is for systems Matt owns or has written permission to test. The keylogger test records every key on one chosen keyboard, cannot detect password fields on a raw device, shows a banner, stops after 10 minutes and never captures while locked. Linux cannot make raw key capture password-aware.
- Wi-Fi monitor mode can drop Wi-Fi. Flux tries to restore it, and warns first. Surface adapter support is untested.
- AI control is off by default and on every login. Only Matt can enable it, after typing `ENABLE`. AI processes are refused on the admin socket.
- niri has **one merged pointer cursor and one keyboard focus**. Two named virtual mice and two named virtual keyboards exist to the kernel, but AI cannot move two cursors at once or target a background window. Simultaneous moves fight.
- AI cannot bypass the lock screen or polkit dialogs. Lock, suspend or logout turns control off.
- Passwords: AI typing into a reported password field is refused; Matt types passwords. Payment clicks need a one-time approval. Detection relies on browser focus reporting and is best effort. Delete and send actions are not detected automatically, so Matt must supervise and approve them; the broker only gates password and payment context today.
- Every broker action and refusal is appended to `~/.local/share/flux/ai/control.log`. Typed text is logged as a length, never as content.
- Kill switch: **SUPER+SHIFT+X** (also **SUPER+CTRL+SHIFT+X**) runs `flux-ai-panic`: turns control off, stops the broker and helper, releases keys and buttons, destroys devices and removes state files.

## What is not protected

- An attacker with Matt's password or an unlocked session has Matt's access.
- Malware running as Matt can read the unlocked keyring, browser data and files unless it is blocked by sandboxing or permissions.
- AI control is supervised automation, not a security boundary.
- LUKS2, keyring unlock, nftables, systemd-resolved DoT, random MAC, Secure Boot and Surface Wi-Fi monitor mode have not yet been tested on the Surface.
- Flux Red's tool sandbox, keylogger, fake network and lab need Linux and polkit tests.
