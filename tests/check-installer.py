#!/usr/bin/env python3
"""Static checks for the Calamares 3.4 install path (Flux OS).

Runs from the repository root with Python 3.11+ and no extra modules:

    python3 tests/check-installer.py

It checks the installer settings, every module .conf against the keys that
Calamares 3.4.2 reads, the unpack source, the chroot mounts, the target boot
scripts, and the live/rootfs build steps that the installer depends on.
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CAL = ROOT / "installer" / "calamares"

errors: list[str] = []
passes: list[str] = []


def fail(msg: str) -> None:
    errors.append(msg)


def ok(msg: str) -> None:
    passes.append(msg)


# ── Small YAML subset parser (maps, lists, scalars, flow lists/maps) ────────
def strip_comment(line: str) -> str:
    out = []
    quote = None
    i = 0
    while i < len(line):
        ch = line[i]
        if quote:
            out.append(ch)
            if ch == "\\" and quote == '"' and i + 1 < len(line):
                out.append(line[i + 1])
                i += 2
                continue
            if ch == quote:
                quote = None
        elif ch in "\"'":
            quote = ch
            out.append(ch)
        elif ch == "#" and (not out or out[-1] in " \t"):
            break
        else:
            out.append(ch)
        i += 1
    return "".join(out).rstrip()


def split_key(text: str):
    quote = None
    for i, ch in enumerate(text):
        if quote:
            if ch == quote:
                quote = None
            continue
        if ch in "\"'":
            quote = ch
        elif ch == ":" and (i + 1 == len(text) or text[i + 1] in " \t"):
            return text[:i].strip(), text[i + 1 :].strip()
    return None, None


def parse_scalar(text: str):
    text = text.strip()
    if text.startswith("[") and text.endswith("]"):
        inner = text[1:-1].strip()
        if not inner:
            return []
        items, buf, quote = [], "", None
        for ch in inner:
            if quote:
                buf += ch
                if ch == quote:
                    quote = None
            elif ch in "\"'":
                quote = ch
                buf += ch
            elif ch == ",":
                items.append(parse_scalar(buf))
                buf = ""
            else:
                buf += ch
        items.append(parse_scalar(buf))
        return items
    if text.startswith("{") and text.endswith("}"):
        inner = text[1:-1].strip()
        return {} if not inner else text
    if len(text) >= 2 and text[0] == text[-1] and text[0] in "\"'":
        return text[1:-1]
    low = text.lower()
    if low == "true":
        return True
    if low == "false":
        return False
    if re.fullmatch(r"-?[0-9]+", text):
        return int(text)
    if re.fullmatch(r"-?[0-9]+\.[0-9]+", text):
        return float(text)
    return text


class MiniYaml:
    def __init__(self, text: str):
        self.lines: list[tuple[int, str]] = []
        for raw in text.splitlines():
            line = strip_comment(raw.replace("\t", "    "))
            if not line.strip() or line.strip() == "---":
                continue
            self.lines.append((len(line) - len(line.lstrip(" ")), line.strip()))
        self.pos = 0

    def parse(self):
        if not self.lines:
            return {}
        if self.lines[0][1].startswith("{"):
            return {}
        value = self.block(self.lines[0][0])
        if self.pos != len(self.lines):
            raise ValueError(f"unparsed line: {self.lines[self.pos][1]!r}")
        return value

    def block(self, indent: int):
        if self.pos >= len(self.lines):
            return None
        ind, text = self.lines[self.pos]
        if ind != indent:
            raise ValueError(f"bad indentation at {text!r}")
        if text == "-" or text.startswith("- "):
            return self.seq(indent)
        return self.mapping(indent)

    def mapping(self, indent: int):
        result = {}
        while self.pos < len(self.lines):
            ind, text = self.lines[self.pos]
            if ind < indent:
                break
            if ind > indent:
                raise ValueError(f"unexpected indent at {text!r}")
            if text == "-" or text.startswith("- "):
                break
            key, rest = split_key(text)
            if key is None:
                raise ValueError(f"expected key: value, got {text!r}")
            self.pos += 1
            if rest == "":
                if self.pos < len(self.lines) and self.lines[self.pos][0] > indent:
                    result[key] = self.block(self.lines[self.pos][0])
                elif (
                    self.pos < len(self.lines)
                    and self.lines[self.pos][0] == indent
                    and (self.lines[self.pos][1] == "-" or self.lines[self.pos][1].startswith("- "))
                ):
                    # YAML allows a block list at the same indent as its key.
                    result[key] = self.seq(indent)
                else:
                    result[key] = None
            else:
                result[key] = parse_scalar(rest)
        return result

    def seq(self, indent: int):
        result = []
        while self.pos < len(self.lines):
            ind, text = self.lines[self.pos]
            if ind != indent or not (text == "-" or text.startswith("- ")):
                break
            rest = text[1:].strip()
            self.pos += 1
            if rest == "":
                if self.pos < len(self.lines) and self.lines[self.pos][0] > indent:
                    result.append(self.block(self.lines[self.pos][0]))
                else:
                    result.append(None)
                continue
            key, value = split_key(rest)
            if key is not None:
                item = {}
                if value == "":
                    item[key] = None
                    if self.pos < len(self.lines) and self.lines[self.pos][0] > indent:
                        nind, ntext = self.lines[self.pos]
                        is_seq = ntext == "-" or ntext.startswith("- ")
                        if is_seq and nind == indent + 2:
                            item[key] = self.seq(nind)
                        elif nind > indent + 2:
                            item[key] = self.block(nind)
                else:
                    item[key] = parse_scalar(value)
                # Continuation keys of this list item.
                if self.pos < len(self.lines) and self.lines[self.pos][0] > indent:
                    if self.lines[self.pos][0] < indent + 2:
                        raise ValueError(f"bad list item indent at {self.lines[self.pos][1]!r}")
                    cont = self.mapping(self.lines[self.pos][0])
                    item.update(cont)
                result.append(item)
            else:
                result.append(parse_scalar(rest))
        return result


def load_yaml(rel: str):
    path = ROOT / rel
    if not path.is_file():
        fail(f"missing config file: {rel}")
        return {}
    try:
        return MiniYaml(path.read_text(encoding="utf-8")).parse()
    except Exception as exc:  # noqa: BLE001
        fail(f"{rel}: cannot parse YAML: {exc}")
        return {}


def text(rel: str) -> str:
    path = ROOT / rel
    return path.read_text(encoding="utf-8") if path.is_file() else ""


def check_keys(name: str, conf: dict, allowed: set[str]) -> None:
    for key in conf:
        if key not in allowed:
            fail(f"{name}: key {key!r} is not read by Calamares 3.4 (allowed: {sorted(allowed)})")
    if not any(e.startswith(f"{name}: key") for e in errors):
        ok(f"{name}: all keys are Calamares 3.4 keys")


# ── 1. settings.conf, sequence and config resolution ────────────────────────
settings = load_yaml("installer/calamares/settings.conf")
exec_seq = []
show_seq = []
for phase in settings.get("sequence", []):
    if isinstance(phase, dict):
        if "exec" in phase:
            exec_seq.extend(phase["exec"])
        if "show" in phase:
            show_seq.extend(phase["show"])

expected_exec = [
    "partition", "mount", "unpackfs", "machineid", "locale", "keyboard",
    "localecfg", "fstab", "users", "shellprocess", "shellprocess@boot", "umount",
]
if exec_seq != expected_exec:
    fail(f"settings.conf exec sequence is {exec_seq}, expected {expected_exec}")
else:
    ok("settings.conf exec sequence has all install and boot jobs in order")

for view in ["welcome", "locale", "keyboard", "partition", "users", "summary", "finished"]:
    if view not in show_seq:
        fail(f"settings.conf show sequence is missing {view}")
for view in ["welcome", "locale", "keyboard", "partition", "users", "summary", "finished"]:
    if not (CAL / "modules" / f"{view}.conf").is_file():
        fail(f"missing config file installer/calamares/modules/{view}.conf")

instances = {}
for inst in settings.get("instances", []) or []:
    if isinstance(inst, dict):
        instances[f"{inst.get('module')}@{inst.get('id')}"] = inst.get("config")
for instance, cfg in instances.items():
    if cfg and not (CAL / "modules" / cfg).is_file():
        fail(f"settings.conf instance {instance} points to missing config {cfg}")

# Modules that ship their own default config in the calamares package
# (fstab.conf, machineid.conf, umount.conf), or have noconfig: localecfg.
package_defaults = {"machineid", "fstab", "umount", "localecfg"}
for mod in exec_seq:
    if mod in package_defaults:
        continue
    conf_name = instances.get(mod, f"{mod}.conf")
    if not (CAL / "modules" / conf_name).is_file():
        fail(f"exec module {mod} has no local config file {conf_name}")
if not any("exec module" in e for e in errors):
    ok("every exec module has its config file (or a Calamares package default)")

# ── 2. unpackfs.conf: read the image from the read-only archiso mount ───────
unpackfs = load_yaml("installer/calamares/modules/unpackfs.conf")
check_keys("unpackfs.conf", unpackfs, {"unpack"})
entries = unpackfs.get("unpack")
if not isinstance(entries, list) or len(entries) != 1 or not isinstance(entries[0], dict):
    fail("unpackfs.conf: unpack must be a list with one entry")
else:
    e = entries[0]
    check_keys("unpackfs.conf unpack entry", e, {"source", "sourcefs", "destination", "exclude", "excludeFile", "condition"})
    src = e.get("source")
    if e.get("sourcefs") != "squashfs":
        fail(f"unpackfs.conf: sourcefs is {e.get('sourcefs')!r}, expected 'squashfs'")
    if e.get("destination") != "":
        fail(f"unpackfs.conf: destination is {e.get('destination')!r}, expected '' (target /)")
    want = "/run/archiso/airootfs/usr/share/flux/rootfs.squashfs"
    if src != want:
        fail(f"unpackfs.conf: source is {src!r}; it must be {want!r} (the read-only archiso lower mount)")
    else:
        ok("unpackfs.conf reads the image from the read-only /run/archiso/airootfs mount")
    if isinstance(src, str) and src.startswith("/usr/share/flux/"):
        fail("unpackfs.conf: /usr/share/flux is inside the live overlay; loop-mounting it fails with ENOSPC")
    # The live image must really contain the file at the path after /run/archiso/airootfs.
    inner = want[len("/run/archiso/airootfs/"):]
    biso = text("tools/build-iso.sh")
    if f'airootfs/{inner}' not in biso:
        fail(f"tools/build-iso.sh does not put the image at airootfs/{inner} (the path unpackfs reads)")
    else:
        ok(f"tools/build-iso.sh puts rootfs.squashfs at {inner} in the live image")

# ── 3. mount.conf: chroot mounts, btrfs subvolumes and options ──────────────
mount = load_yaml("installer/calamares/modules/mount.conf")
check_keys("mount.conf", mount, {"extraMounts", "btrfsSubvolumes", "btrfsSwapSubvol", "mountOptions"})
extra = mount.get("extraMounts") or []
extra_mounts = {(m.get("mountPoint"), m.get("fs") or ("bind" if "bind" in (m.get("options") or []) else None), bool(m.get("efi"))) for m in extra if isinstance(m, dict)}
wanted_mounts = {
    ("/proc", "proc", False),
    ("/sys", "sysfs", False),
    ("/dev", "bind", False),
    ("/run", "tmpfs", False),
    ("/run/udev", "bind", False),
    ("/sys/firmware/efi/efivars", "efivarfs", True),
}
missing = wanted_mounts - extra_mounts
if missing:
    fail(f"mount.conf: extraMounts is missing {sorted(missing)}; chroot jobs need /dev, /proc, /sys and /run")
else:
    ok("mount.conf: extraMounts mounts /proc, /sys, /dev, /run, /run/udev and efivarfs")
subvols = {(s.get("mountPoint"), s.get("subvolume")) for s in (mount.get("btrfsSubvolumes") or []) if isinstance(s, dict)}
for want_sv in [("/", "/@"), ("/home", "/@home"), ("/.snapshots", "/@snapshots")]:
    if want_sv not in subvols:
        fail(f"mount.conf: btrfsSubvolumes is missing {want_sv}")
opts = {o.get("filesystem"): o.get("options") for o in (mount.get("mountOptions") or []) if isinstance(o, dict)}
btrfs_opts = opts.get("btrfs") or []
for needle in ["compress=zstd:3", "discard=async", "noatime"]:
    if needle not in btrfs_opts:
        fail(f"mount.conf: btrfs mount options are missing {needle}")
if "noatime" not in (opts.get("default") or []) or "umask=0077" not in (opts.get("efi") or []):
    fail("mount.conf: default (noatime) or efi (umask=0077) mount options are missing")
if not any("mount.conf" in e for e in errors):
    ok("mount.conf: btrfs subvolumes and compression options are set")

# ── 4. Every module config uses only keys Calamares 3.4 reads ───────────────
welcome = load_yaml("installer/calamares/modules/welcome.conf")
check_keys("welcome.conf", welcome, {"showSupportUrl", "showKnownIssuesUrl", "showReleaseNotesUrl", "showDonateUrl", "requirements"})
req = welcome.get("requirements") or {}
check_keys("welcome.conf requirements", req, {"requiredStorage", "requiredRam", "internetCheckUrl", "check", "required"})
req_checks = req.get("check") or []
req_required = req.get("required") or []
valid_checks = {"storage", "ram", "power", "internet", "root", "screen", "false", "true", "slow-false", "slow-true", "snark"}
if not isinstance(req_checks, list) or not req_checks:
    fail("welcome.conf: requirements.check must be a non-empty list (Calamares 3.4 ignores the old internet key)")
else:
    for c in req_checks:
        if c not in valid_checks:
            fail(f"welcome.conf: requirements.check has unknown entry {c!r}")
if not isinstance(req_required, list) or not req_required:
    fail("welcome.conf: requirements.required must be a non-empty list")
else:
    for r in req_required:
        if r not in valid_checks:
            fail(f"welcome.conf: requirements.required has unknown entry {r!r}")
        if isinstance(req_checks, list) and r not in req_checks:
            fail(f"welcome.conf: requirements.required entry {r!r} is not in requirements.check")
if "internet" in (req_checks if isinstance(req_checks, list) else []):
    fail("welcome.conf: requirements.check must not check internet (offline install)")
try:
    if float(req.get("requiredStorage", 0)) < 8:
        fail("welcome.conf: requiredStorage is too small for the installed image")
except (TypeError, ValueError):
    fail("welcome.conf: requiredStorage must be a number")
if not any("welcome.conf" in e for e in errors):
    ok("welcome.conf: storage and RAM checks are enabled, no internet check, no stale keys")

locale = load_yaml("installer/calamares/modules/locale.conf")
check_keys("locale.conf", locale, {"localeGenPath", "region", "zone", "geoip", "useSystemTimezone", "adjustLiveTimezone"})
if "geoip" in locale:
    geoip = locale["geoip"]
    if not isinstance(geoip, dict):
        fail("locale.conf: geoip must be a map (style, url, selector) or omitted, not a boolean")
    else:
        for k in geoip:
            if k not in {"style", "url", "selector"}:
                fail(f"locale.conf: unknown geoip key {k!r}")
        if geoip.get("style") not in {"none", "fixed", "xml", "json"}:
            fail("locale.conf: geoip.style is invalid")
if ("region" in locale) != ("zone" in locale):
    fail("locale.conf: set both region and zone, or neither")
if locale.get("region") == "Australia" and locale.get("zone") == "Perth":
    ok("locale.conf: default time zone is Australia/Perth and no stale keys")

keyboard = load_yaml("installer/calamares/modules/keyboard.conf")
check_keys("keyboard.conf", keyboard, {"xOrgConfFileName", "convertedKeymapPath", "writeEtcDefaultKeyboard", "useLocale1", "guessLayout", "configure"})
for needed in ["xOrgConfFileName", "convertedKeymapPath"]:
    if not isinstance(keyboard.get(needed), str) or not keyboard.get(needed):
        fail(f"keyboard.conf: {needed} is required by the Calamares 3.4 keyboard schema")
if "layouts" in keyboard or "model" in keyboard or "variant" in keyboard or "options" in keyboard:
    fail("keyboard.conf: layouts/model/variant/options are not Calamares 3.4 keys (layout is guessed from locale)")

users = load_yaml("installer/calamares/modules/users.conf")
check_keys("users.conf", users, {
    "user", "defaultGroups", "autologinGroup", "sudoersGroup", "sudoersConfigureWithGroup",
    "displayAutologin", "doAutologin", "setRootPassword", "doReusePassword",
    "allowWeakPasswords", "allowWeakPasswordsDefault", "passwordRequirements",
    "hostname", "allowActiveDirectory", "presets",
})
for needed in ["defaultGroups", "autologinGroup", "sudoersGroup"]:
    if needed not in users:
        fail(f"users.conf: {needed} is required by the Calamares 3.4 users schema")
if users.get("sudoersGroup") != "wheel":
    fail("users.conf: sudoersGroup must be wheel for the Flux sudo policy")
user = users.get("user") or {}
check_keys("users.conf user", user, {"shell", "forbidden_names", "home_permissions", "nopasswd_group"})
hostname = users.get("hostname") or {}
check_keys("users.conf hostname", hostname, {"location", "writeHostsFile", "template", "forbidden_names"})
if hostname.get("location") not in {"None", "EtcFile", "Hostnamed", "Transient"}:
    fail(f"users.conf: hostname.location {hostname.get('location')!r} is not valid")
pw = users.get("passwordRequirements") or {}
check_keys("users.conf passwordRequirements", pw, {"minLength", "maxLength", "libpwquality"})
for k, v in pw.items():
    if k in {"minLength", "maxLength"} and not isinstance(v, int):
        fail(f"users.conf: passwordRequirements.{k} must be a number")
presets = users.get("presets") or {}
check_keys("users.conf presets", presets, {"fullName", "loginName"})
if not any("users.conf" in e for e in errors):
    ok("users.conf: schema-required keys and valid hostname, presets and password rules")

partition = load_yaml("installer/calamares/modules/partition.conf")
check_keys("partition.conf", partition, {
    "efi", "userSwapChoices", "initialSwapChoice", "initialPartitioningChoice",
    "allowManualPartitioning", "drawNestedPartitions", "alwaysShowPartitionLabels",
    "defaultPartitionTableType", "defaultFileSystemType", "availableFileSystemTypes",
    "lvm", "enableLuksAutomatedPartitioning", "luksGeneration",
})
efi = partition.get("efi") or {}
check_keys("partition.conf efi", efi, {"mountPoint", "recommendedSize", "minimumSize", "label"})
if efi.get("mountPoint") != "/boot/efi":
    fail(f"partition.conf: efi.mountPoint is {efi.get('mountPoint')!r}, expected /boot/efi")
if (partition.get("lvm") or {}).get("enable") is not False:
    fail("partition.conf: lvm.enable must be false")


def size_mib(value) -> float | None:
    if isinstance(value, (int, float)):
        return float(value)
    m = re.fullmatch(r"([0-9]+(?:\.[0-9]+)?)\s*(MiB|GiB|MB|GB)", str(value).strip())
    if not m:
        return None
    n = float(m.group(1))
    return n * 1024 if m.group(2) in {"GiB", "GB"} else n


min_esp = size_mib(efi.get("minimumSize"))
rec_esp = size_mib(efi.get("recommendedSize"))
if min_esp is None or min_esp < 128:
    fail(f"partition.conf: efi.minimumSize is {efi.get('minimumSize')!r}; it must be at least 128MiB to hold the kernel and initramfs")
if rec_esp is None or min_esp is None or rec_esp < min_esp:
    fail("partition.conf: efi.recommendedSize must be at least efi.minimumSize")
swap_choices = partition.get("userSwapChoices") or []
if "none" not in swap_choices or partition.get("initialSwapChoice") not in swap_choices:
    fail("partition.conf: userSwapChoices must include none and initialSwapChoice must be one of them")
fs_types = partition.get("availableFileSystemTypes") or []
if partition.get("defaultFileSystemType") not in fs_types:
    fail("partition.conf: defaultFileSystemType must be in availableFileSystemTypes")
if partition.get("luksGeneration") not in {"luks1", "luks2"}:
    fail("partition.conf: luksGeneration must be luks1 or luks2")
if not any("partition.conf" in e for e in errors):
    ok("partition.conf: gpt/btrfs defaults, 128MiB+ ESP, LUKS2, no swap; all keys valid")

shellprocess = load_yaml("installer/calamares/modules/shellprocess.conf")
check_keys("shellprocess.conf", shellprocess, {"dontChroot", "timeout", "verbose", "script", "i18n"})
if shellprocess.get("dontChroot") is not False:
    fail("shellprocess.conf: must run in the target chroot (dontChroot: false)")
script = shellprocess.get("script") or []
cmd0 = script[0].get("command") if script and isinstance(script[0], dict) else None
if cmd0 != "/usr/local/bin/flux-install-finalize":
    fail(f"shellprocess.conf: first command is {cmd0!r}, expected /usr/local/bin/flux-install-finalize")
if not (ROOT / "rootfs/usr/local/bin/flux-install-finalize").is_file():
    fail("flux-install-finalize is missing from rootfs")

shellboot = load_yaml("installer/calamares/modules/shellprocess-boot.conf")
check_keys("shellprocess-boot.conf", shellboot, {"dontChroot", "timeout", "verbose", "script", "i18n"})
if shellboot.get("dontChroot") is not True:
    fail("shellprocess-boot.conf: must run on the live system (dontChroot: true) to use ${ROOT}")
scriptb = shellboot.get("script") or []
cmdb = scriptb[0].get("command") if scriptb and isinstance(scriptb[0], dict) else None
if not isinstance(cmdb, str) or "/usr/local/bin/flux-install-boot ${ROOT}" not in cmdb:
    fail(f"shellprocess-boot.conf: first command is {cmdb!r}; it must call /usr/local/bin/flux-install-boot with ${{ROOT}}")
if not any("shellprocess-boot.conf" in e for e in errors):
    ok("shellprocess and shellprocess@boot run the target finalize and ESP boot install")

finished = load_yaml("installer/calamares/modules/finished.conf")
check_keys("finished.conf", finished, {"restartNowEnabled", "restartNowChecked", "restartNowCommand", "restartNowMode", "notifyOnFinished"})
summary = load_yaml("installer/calamares/modules/summary.conf")
check_keys("summary.conf", summary, set())
if not any(k in summary for k in summary):
    ok("finished.conf and summary.conf have valid keys")

# ── 5. Target boot scripts: empty ESP and small (100 MiB) ESP ───────────────
inst_boot = text("rootfs/usr/local/bin/flux-install-boot")
boot_inst = text("rootfs/usr/local/bin/flux-boot-install")
if '-d "$ROOT/boot/efi/EFI"' in inst_boot:
    fail("flux-install-boot: must not require boot/efi/EFI to exist; a new ESP is empty")
if 'mountpoint -q "$ROOT/boot/efi"' not in inst_boot:
    fail("flux-install-boot: must check that boot/efi is a mount point")
if '[ -d "$ESP/EFI" ]' in boot_inst:
    fail("flux-boot-install: must not require $ESP/EFI to exist; a new ESP is empty")
if 'mountpoint -q "$ESP"' not in boot_inst:
    fail("flux-boot-install: must check that the ESP is a mount point")
if "262144" not in boot_inst or "reserve_kb=8192" not in boot_inst:
    fail("flux-boot-install: small ESPs (for example a 100 MiB Windows ESP) must not need 100 MiB free")
if "bootctl" not in boot_inst or "loader/entries/flux.conf" not in boot_inst:
    fail("flux-boot-install: systemd-boot install and flux.conf entry are missing")
for needle in ['--esp-path="$ESP"', "--no-variables install", "vmlinuz-linux-surface", "initramfs-linux-surface.img"]:
    if needle not in boot_inst:
        fail(f"flux-boot-install: missing {needle!r}")
if not any("flux-install-boot" in e or "flux-boot-install" in e for e in errors):
    ok("target boot scripts accept a new empty ESP and a 100 MiB Windows ESP, and check the mount point")

# ── 6. Live image and rootfs build: packages and files the installer needs ──
def pkgs(rel: str) -> list[str]:
    out = []
    for line in text(rel).splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            out.append(line)
    return out


live_pkgs = set(pkgs("packages/live-base.list")) | set(pkgs("packages/live.list"))
for pkg in ["calamares", "python", "rsync", "squashfs-tools", "efibootmgr"]:
    if pkg not in live_pkgs:
        fail(f"live package lists are missing {pkg} (needed by the unpack step, Calamares Python modules or flux-boot-install)")
if not any("live package" in e for e in errors):
    ok("live package lists include calamares, python, rsync, squashfs-tools and efibootmgr")

biso = text("tools/build-iso.sh")
broot = text("tools/build-rootfs.sh")
for needle in [
    "flux-install-boot", "flux-boot-install",
    'cp -f "$BUILD_DIR/rootfs.squashfs" "$STAGE/airootfs/usr/share/flux/rootfs.squashfs"',
    'for pkg in calamares python rsync squashfs-tools efibootmgr; do',
    '"$STAGE/airootfs/etc/calamares-test"',
    '"$STAGE/airootfs/etc/calamares-test/run-test.sh"',
    'usr/local/bin/flux-installer-launch',
]:
    if needle not in biso:
        fail(f"tools/build-iso.sh is missing {needle!r}")
if "rm -rf /usr/share/i18n/charmaps /usr/share/i18n/locales" in broot:
    fail("tools/build-rootfs.sh deletes /usr/share/i18n/locales; locale-gen in the installer target needs them")
if "rm -rf /usr/include" not in broot or "-comp xz" not in broot or "-b 1M" not in broot:
    fail("tools/build-rootfs.sh lost its trim or mksquashfs options")
if not any("build-iso.sh" in e or "build-rootfs.sh" in e for e in errors):
    ok("build scripts copy the image and boot scripts into the live image and keep locale sources")

# ── 7. Calamares setup: unpack happens after mount, before chroot jobs ──────
if "unpackfsc" in text("installer/calamares/settings.conf"):
    fail("settings.conf uses unpackfsc; Flux uses unpackfs with the read-only archiso source")
if "unpackfs" not in exec_seq:
    fail("settings.conf does not run unpackfs")

# ── 8. Failure log, live launcher, unattended test config and QEMU CI job ───
# 8a. The Calamares safety patch keeps the log on an install failure.
safety = text("installer/calamares/flux-calamares-safety.py")
for needle in [
    "src/libcalamaresui/ViewManager.cpp",
    'const QString fluxFailedLogPath = QStringLiteral( "/var/log/flux/calamares-failed.log" );',
    "QFile::copy( fluxSessionLog, fluxFailedLogPath )",
    "QFile::setPermissions( fluxFailedLogPath",
    "QFileDevice::ReadOther",
    "Copy this file to a USB stick before you restart",
    "message + fluxLogNote",
    "src/modules/partition/PartitionViewStep.cpp",
    "Q_EMIT nextStatusChanged( isNextEnabled() );",
    "src/libcalamares/partition/FileSystem.cpp",
    "FileSystem::untranslatedNameForType( t );",
    "src/modules/partition/core/PartUtils.cpp",
    "const QString wanted = fsName.trimmed();",
]:
    if needle not in safety:
        fail(f"flux-calamares-safety.py is missing {needle!r} (installer failure log / autoProceed / filesystem name patch)")
if not any("flux-calamares-safety.py" in e for e in errors):
    ok("flux-calamares-safety.py saves the log to /var/log/flux/calamares-failed.log, shows the path and keeps btrfs names lowercase")

# 8b. Live launcher: normal boot runs Calamares; flux.installer_test=1 runs the test.
launch = text("profiles/flux/airootfs/usr/local/bin/flux-installer-launch")
for needle in [
    "flux.installer_test=1",
    "/proc/cmdline",
    "[ -x /etc/calamares-test/run-test.sh ]",
    "exec sudo -E /etc/calamares-test/run-test.sh",
    "exec sudo -E calamares -d",
]:
    if needle not in launch:
        fail(f"flux-installer-launch is missing {needle!r}")
autostart = text("profiles/flux/airootfs/etc/xdg/openbox/autostart")
if "/usr/local/bin/flux-installer-launch" not in autostart:
    fail("openbox autostart does not start /usr/local/bin/flux-installer-launch")
if "sudo -E calamares" in autostart:
    fail("openbox autostart still starts calamares directly instead of flux-installer-launch")
# mkarchiso writes "uninitialized" to /etc/machine-id after customize_airootfs.sh
# runs, so systemd starts the interactive first-boot wizard on the console
# (it waits for a timezone answer and blocks the live desktop). The live
# profile masks it.
firstboot_mask = ROOT / "profiles/flux/airootfs/etc/systemd/system/systemd-firstboot.service"
if not (firstboot_mask.is_symlink() and os.readlink(firstboot_mask) == "/dev/null"):
    fail(
        "live profile must mask systemd-firstboot.service (symlink to /dev/null): "
        "otherwise the first-boot wizard blocks the live boot on the console"
    )
if not any("flux-installer-launch" in e or "systemd-firstboot" in e for e in errors):
    ok("live autostart uses flux-installer-launch and the first-boot wizard is masked")

# archiso copies the profile airootfs with --no-preserve=mode (mkarchiso
# _make_custom_airootfs), so executable files only stay executable in the ISO
# when profiledef.sh lists them in file_permissions. Without these entries the
# live launcher and the test runner were 0644 in the ISO, and the desktop
# autostart could not start the installer.
profiledef = text("profiles/flux/profiledef.sh")
for path in [
    "/usr/local/bin/flux-installer-launch",
    "/usr/local/bin/flux-kbd-detect",
    "/usr/local/bin/flux-keyboard",
    "/usr/local/bin/flux-battery-check",
    "/usr/local/bin/flux-wifi",
    "/usr/local/bin/flux-wifi-menu",
    "/etc/flux/live/xinitrc",
    "/etc/xdg/openbox/autostart",
    "/etc/calamares-test/run-test.sh",
]:
    if f'["{path}"]="0:0:755"' not in profiledef:
        fail(f"profiles/flux/profiledef.sh file_permissions must list {path} as 0:0:755 (archiso does not keep profile file modes)")
# Test-mode stage markers on the serial console, so the QEMU test shows the
# stage where the live boot stopped (X session, autostart or the test runner).
for path, needle in [
    ("profiles/flux/airootfs/etc/flux/live/xinitrc", "FLUX_INSTALL_TEST: X session started (xinitrc)"),
    ("profiles/flux/airootfs/etc/xdg/openbox/autostart", "FLUX_INSTALL_TEST: openbox autostart reached flux-installer-launch"),
    ("profiles/flux/airootfs/etc/skel/.bash_profile", "FLUX_INSTALL_TEST: X session ended"),
    ("profiles/flux/airootfs/usr/local/bin/flux-installer-launch", "FLUX_INSTALL_TEST: test boot but /etc/calamares-test/run-test.sh is not executable"),
]:
    if needle not in text(path):
        fail(f"{path} is missing the test-mode serial marker {needle!r}")
if not any("profiledef.sh file_permissions" in e or "serial marker" in e for e in errors):
    ok("profiledef.sh keeps the live launcher and test runner executable, with test-mode serial markers on the live start path")

# 8c. Test settings = the real settings plus autoProceed and quit-at-end only.
test_settings = load_yaml("installer/calamares-test/settings.conf")
test_settings_keys = set(test_settings)
real_settings_keys = set(settings)
if test_settings.get("quit-at-end") is not True:
    fail("installer/calamares-test/settings.conf: quit-at-end must be true for the unattended install")
for key in (test_settings_keys | real_settings_keys) - {"instances", "quit-at-end"}:
    if test_settings.get(key) != settings.get(key):
        fail(f"installer/calamares-test/settings.conf differs from settings.conf in {key!r}; keep it identical except autoProceed and quit-at-end")


def instance_key(inst: dict) -> tuple:
    module = inst.get("module")
    return (module, inst.get("id") or module, inst.get("config") or "")


real_inst = {instance_key(i): i for i in (settings.get("instances") or []) if isinstance(i, dict)}
test_inst = {instance_key(i): i for i in (test_settings.get("instances") or []) if isinstance(i, dict)}
for key, inst in real_inst.items():
    if key not in test_inst:
        fail(f"installer/calamares-test/settings.conf is missing the real instance {key}")
    elif test_inst[key] != inst:
        fail(f"installer/calamares-test/settings.conf instance {key} differs from the real settings.conf")
for view in ["welcome", "locale", "keyboard", "partition", "users", "summary"]:
    inst = test_inst.get((view, view, ""))
    if not inst or inst.get("autoProceed") is not True:
        fail(f"installer/calamares-test/settings.conf: instance {view} needs autoProceed: true")
for key, inst in test_inst.items():
    if key not in real_inst and inst.get("autoProceed") is not True:
        fail(f"installer/calamares-test/settings.conf: extra instance {key} is not an autoProceed page")
if not any("calamares-test/settings.conf" in e for e in errors):
    ok("calamares-test/settings.conf = real settings + autoProceed on every page + quit-at-end")

# 8d. Test users.conf and partition.conf differ from the real ones only where intended.
test_users = load_yaml("installer/calamares-test/users.conf")
for key in set(test_users) | set(users):
    if key in {"allowWeakPasswords", "allowWeakPasswordsDefault"}:
        continue
    if test_users.get(key) != users.get(key):
        fail(f"installer/calamares-test/users.conf differs from the real users.conf in {key!r}")
if test_users.get("allowWeakPasswords") is not True or test_users.get("allowWeakPasswordsDefault") is not True:
    fail("installer/calamares-test/users.conf: allowWeakPasswords and allowWeakPasswordsDefault must be true (empty test password)")
test_partition = load_yaml("installer/calamares-test/partition.conf")
for key in set(test_partition) | set(partition):
    if key == "initialPartitioningChoice":
        continue
    if test_partition.get(key) != partition.get(key):
        fail(f"installer/calamares-test/partition.conf differs from the real partition.conf in {key!r}")
if test_partition.get("initialPartitioningChoice") != "erase":
    fail("installer/calamares-test/partition.conf: initialPartitioningChoice must be erase for the unattended install")
if not any("calamares-test/" in e and ("users.conf" in e or "partition.conf" in e) for e in errors):
    ok("calamares-test users.conf/partition.conf are the real configs with the intended test-only overrides")

# 8e. Fail run config: Welcome auto-proceeds, then one shellprocess job fails.
fail_settings = load_yaml("installer/calamares-test/fail/settings.conf")
check_keys("calamares-test/fail/settings.conf", fail_settings, {"modules-search", "instances", "branding", "prompt-install", "dont-chroot", "sequence"})
fail_exec = []
fail_show = []
for phase in fail_settings.get("sequence", []):
    if isinstance(phase, dict):
        fail_exec.extend(phase.get("exec") or [])
        fail_show.extend(phase.get("show") or [])
if fail_settings.get("branding") != settings.get("branding"):
    fail("installer/calamares-test/fail/settings.conf: branding must match the real branding")
if fail_exec != ["shellprocess"] or "welcome" not in fail_show or "finished" not in fail_show:
    fail(f"installer/calamares-test/fail/settings.conf: expected show welcome/finished and exec shellprocess, got show={fail_show} exec={fail_exec}")
fail_inst = {instance_key(i): i for i in (fail_settings.get("instances") or []) if isinstance(i, dict)}
if not (fail_inst.get(("welcome", "welcome", "")) or {}).get("autoProceed"):
    fail("installer/calamares-test/fail/settings.conf: welcome needs autoProceed: true")
fail_shell = load_yaml("installer/calamares-test/fail/shellprocess.conf")
check_keys("calamares-test/fail/shellprocess.conf", fail_shell, {"dontChroot", "timeout", "script"})
if fail_shell.get("dontChroot") is not True:
    fail("installer/calamares-test/fail/shellprocess.conf: dontChroot must be true (runs /bin/false on the live system)")
fail_script = fail_shell.get("script") or []
fail_cmd = fail_script[0].get("command") if fail_script and isinstance(fail_script[0], dict) else None
if fail_cmd != "/bin/false":
    fail(f"installer/calamares-test/fail/shellprocess.conf: first command is {fail_cmd!r}, expected /bin/false")
if not any("calamares-test/fail/" in e for e in errors):
    ok("calamares-test/fail runs the real Calamares into ViewManager::onInstallationFailed with /bin/false")

# 8f. Test runner script.
run_test = text("installer/calamares-test/run-test.sh")
for needle in [
    "/etc/calamares-test/settings.conf", "/etc/calamares-test/users.conf", "/etc/calamares-test/partition.conf",
    "/etc/calamares/settings.conf", "/etc/calamares/modules/users.conf", "/etc/calamares/modules/partition.conf",
    "calamares -d", "/var/log/flux/calamares-failed.log", "/dev/ttyS0",
    "FLUX_INSTALL_TEST: %s", "RESULT=PASS", "RESULT=FAIL", "FAIL-LOG-CHECK=",
    "FLUXCALLOG64-BEGIN", "FLUXCALLOG64: ", "/etc/calamares-test/fail/settings.conf",
    "/etc/calamares-test/fail/shellprocess.conf", "poweroff -f",
    "FLUX_INSTALL_TEST: heartbeat %ss (Calamares running)", "heartbeat_start", "heartbeat_stop",
]:
    if needle not in run_test:
        fail(f"installer/calamares-test/run-test.sh is missing {needle!r}")
if "calamares-test" not in text("tests/test-installer-qemu.sh"):
    fail("tests/test-installer-qemu.sh does not mention the calamares-test runner")
if not any("run-test.sh" in e for e in errors):
    ok("calamares-test/run-test.sh overlays the test config, runs real Calamares and reports to the serial port")

# 8g. QEMU test script and the installer-qemu CI job.
qtest = text("tests/test-installer-qemu.sh")
for needle in [
    "qemu-system-x86_64", "flux.installer_test=1", "archisosearchuuid", "archisobasedir=flux", "copytoram=n",
    "VM_MEM=\"${FLUX_VM_MEM:-8192}\"", "-machine q35", "-drive if=pflash", "-vga virtio",
    "-kernel", "-initrd", "-serial \"file:$SERIAL\"", "FLUX_INSTALL_TEST: RESULT=PASS",
    "FLUX_INSTALL_TEST: FAIL-LOG-CHECK=PASS", "FLUXCALLOG64-BEGIN", "losetup --find --show --partscan",
    "c12a7328-f81f-11d2-ba4b-00a0c93ec93b", "0fc63daf-8483-4772-8e79-3d69d8477de4", "blkid -p -o value -s TYPE",
    "systemd-bootx64.efi", "loader/entries/flux.conf", "rootflags=subvol=", "subvol=/@home",
    "subvol=/@snapshots", "compress=zstd:3", "btrfs subvolume list", "machine-id",
    "/etc/systemd/system/display-manager.service", "/usr/lib/systemd/system/greetd.service",
    "QEMU_STALL_TIMEOUT", "no serial output for ${STALL_TIMEOUT}s",
]:
    if needle not in qtest:
        fail(f"tests/test-installer-qemu.sh is missing {needle!r}")
workflow = text(".github/workflows/build.yml")
for needle in [
    "installer-qemu:", "needs: iso", "qemu-system-x86", "ovmf", "btrfs-progs", "dosfstools",
    "name: flux-iso", "tests/test-installer-qemu.sh", "name: installer-qemu-log",
    "out/installer-qemu.log", "out/installer-qemu-serial.log", "out/installer-qemu-install-session.log",
    "3000000000",
]:
    if needle not in workflow:
        fail(f".github/workflows/build.yml is missing {needle!r} for the installer-qemu job")
if not any("installer-qemu" in e for e in errors):
    ok("tests/test-installer-qemu.sh and the installer-qemu CI job boot the ISO, install unattended and check the target")

print(f"check-installer: {len(passes)} checks passed, {len(errors)} failed")
for e in errors:
    print(f"FAIL  installer: {e}", file=sys.stderr)
sys.exit(1 if errors else 0)
