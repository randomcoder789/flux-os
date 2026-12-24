#!/usr/bin/env python3
"""Check packages/aur.list before the long AUR package build starts.

For every AUR package it checks that the package exists, that its build and
runtime dependencies exist, and that dependencies listed in aur.list are built
first. Every problem is printed before the script exits.
"""
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

AUR_RPC = "https://aur.archlinux.org/rpc/v5/info"
ARCH_SEARCH = "https://archlinux.org/packages/search/json/"
LOCAL_DIRS = {
    "flux-browser": "browser",
    "flux-office": "office",
    "flux-files": "files",
    "flux-ai": "ai",
    "flux-red": "red",
    "flux-camera": "camera",
    "flux-monitor": "monitor",
    "flux-code": "code",
}


def fetch_json(url, retries=3):
    last = None
    for attempt in range(retries):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "flux-os-build-check/1"})
            with urllib.request.urlopen(req, timeout=25) as response:
                return json.load(response)
        except Exception as exc:  # noqa: BLE001 - report network failure later
            last = exc
            time.sleep(1 + attempt)
    raise last


def dep_name(dep):
    return re.split(r"[<>=:]", dep, maxsplit=1)[0].strip()


def official_has(name, cache):
    if name in cache:
        return cache[name]
    data = fetch_json(ARCH_SEARCH + "?" + urllib.parse.urlencode({"q": name}))
    found = False
    for pkg in data.get("results", []):
        if pkg.get("pkgname") == name:
            found = True
            break
        for provided in pkg.get("provides") or []:
            if dep_name(provided) == name:
                found = True
                break
        if found:
            break
    cache[name] = found
    return found


def main():
    root = Path(__file__).resolve().parent.parent
    list_path = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "packages" / "aur.list"
    lines = []
    for line in list_path.read_text(encoding="utf-8").splitlines():
        name = line.split("#", 1)[0].strip()
        if name:
            lines.append(name)

    errors = []
    seen = set()
    for name in lines:
        if name in seen:
            errors.append(f"duplicate package in {list_path.name}: {name}")
        seen.add(name)
    for name, directory in LOCAL_DIRS.items():
        if name in seen and not (root / directory / "PKGBUILD").is_file():
            errors.append(f"local package source is missing: {name} ({directory}/PKGBUILD)")

    index = {name: i for i, name in enumerate(lines)}
    aur_names = [name for name in lines if name not in LOCAL_DIRS]
    if aur_names:
        query = urllib.parse.urlencode([("arg[]", name) for name in aur_names])
        try:
            data = fetch_json(AUR_RPC + "?" + query)
        except Exception as exc:  # noqa: BLE001
            print(f"FAIL  cannot query the AUR: {exc}", file=sys.stderr)
            return 1
        found = {pkg.get("Name"): pkg for pkg in data.get("results", [])}
    else:
        found = {}

    for name in aur_names:
        if name not in found:
            errors.append(f"AUR package not found: {name}")

    dependencies = {}
    for name in aur_names:
        pkg = found.get(name)
        if not pkg:
            continue
        for field in ("Depends", "MakeDepends", "CheckDepends"):
            for dep in pkg.get(field) or []:
                base = dep_name(dep)
                if not base or base == name:
                    continue
                dependencies.setdefault(base, set()).add(name)
                if base in index and index[base] >= index[name]:
                    errors.append(f"build order: {name} needs {base}, but {base} is not earlier in {list_path.name}")

    official_cache = {}
    for name in sorted(dependencies):
        users = ", ".join(sorted(dependencies[name]))
        if name in index:
            continue
        try:
            if official_has(name, official_cache):
                continue
        except Exception as exc:  # noqa: BLE001
            errors.append(f"cannot check Arch repository for {name} (needed by {users}): {exc}")
            continue
        aur_query = urllib.parse.urlencode([("arg[]", name)])
        try:
            aur = fetch_json(AUR_RPC + "?" + aur_query)
        except Exception as exc:  # noqa: BLE001
            errors.append(f"cannot check AUR for {name} (needed by {users}): {exc}")
            continue
        if aur.get("resultcount", 0):
            errors.append(f"AUR dependency not listed in {list_path.name}: {name} (needed by {users})")
        else:
            errors.append(f"dependency not found in Arch repos or AUR: {name} (needed by {users})")

    if errors:
        print("AUR package check failed:", file=sys.stderr)
        for error in errors:
            print(f"FAIL  {error}", file=sys.stderr)
        return 1
    print(f"PASS  {len(aur_names)} AUR packages exist, are ordered, and all dependencies resolve")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
