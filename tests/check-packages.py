#!/usr/bin/env python3
"""Check every Flux package name against the official Arch repos and the AUR.

Usage: python tests/check-packages.py [--official-only] [--json out.json]

- packages/aur.list must exist in the AUR and must NOT be in the official repos
  (if an AUR package becomes official, that is reported as a warning, not a failure).
- Every other list must exist in an official Arch repository (core or extra).
- Network failures are reported as errors and make the script exit nonzero.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UA = "flux-package-check/0.1 (+https://archlinux.org)"
TIMEOUT = 25
WORKERS = 3

def read_list(path: Path) -> list[str]:
    out: list[str] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if line and line not in out:
            out.append(line)
    return out

def http_json(url: str, retries: int = 5) -> dict:
    last: Exception | None = None
    for attempt in range(retries + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json", "Connection": "close"})
            with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except Exception as exc:  # noqa: BLE001 - report any network/parse error
            last = exc
            if attempt < retries:
                # archlinux.org resets connections when hit too fast.
                time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"{url}: {last}")

def official(name: str) -> dict:
    """Return {'repo': ...} if the package exists in an official repo, else {}."""
    url = "https://archlinux.org/packages/search/json/?" + urllib.parse.urlencode({"name": name})
    data = http_json(url)
    for hit in data.get("results", []):
        if hit.get("pkgname") == name:
            return {"repo": hit.get("repo"), "version": hit.get("pkgver"), "rel": hit.get("pkgrel")}
    return {}

def aur_batch(names: list[str]) -> dict[str, dict]:
    """Query the AUR RPC in batches. Returns name -> info."""
    out: dict[str, dict] = {}
    for i in range(0, len(names), 50):
        batch = names[i:i + 50]
        qs = "&".join("arg[]=" + urllib.parse.quote(n) for n in batch)
        data = http_json("https://aur.archlinux.org/rpc/v5/info?" + qs)
        for hit in data.get("results", []):
            out[hit.get("Name", "")] = hit
    return out

def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--official-only", action="store_true", help="skip AUR queries")
    ap.add_argument("--json", help="write full results to this JSON file")
    args = ap.parse_args()

    lists: dict[str, tuple[list[str], str]] = {}
    for rel in ["packages/base.list", "packages/default.list", "packages/live.list",
                "packages/aur.list", "packages/groups/coding.list", "packages/groups/engineering.list",
                "packages/groups/schoolwork.list", "packages/groups/hacking.list"]:
        lists[rel] = (read_list(ROOT / rel), "aur" if rel == "packages/aur.list" else "official")

    # These come from the linux-surface repository, which has no JSON API we
    # can query here. The build container resolves them with pacman instead.
    SURFACE_PACKAGES = {"linux-surface", "linux-surface-headers", "iptsd"}
    LOCAL_SOURCES = {"flux-browser": "browser/", "flux-office": "office/", "flux-files": "files/", "flux-ai": "ai/", "flux-red": "red/", "flux-camera": "camera/", "flux-monitor": "monitor/", "flux-code": "code/"}  # built by tools/build-aur.sh
    LOCAL_PACKAGES = set(LOCAL_SOURCES)
    aur_set = set(lists["packages/aur.list"][0])

    all_names: list[str] = []
    for names, _ in lists.values():
        for n in names:
            if n not in all_names:
                all_names.append(n)
    query_names = [n for n in all_names if n not in SURFACE_PACKAGES and n not in LOCAL_PACKAGES]
    print(f"Checking {len(query_names)} unique package names against archlinux.org and aur.archlinux.org ...", flush=True)

    official_res: dict[str, dict] = {}
    errors: list[str] = []
    failed_official: set[str] = set()
    with concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS) as ex:
        futs = {ex.submit(official, n): n for n in query_names}
        for fut in concurrent.futures.as_completed(futs):
            n = futs[fut]
            try:
                r = fut.result()
                if r:
                    official_res[n] = r
            except Exception as exc:  # noqa: BLE001
                failed_official.add(n)
                errors.append(f"official {n}: {exc}")

    # Do not query the AUR for packages whose official lookup failed: an error
    # is not proof that the package is missing.
    aur_names = [n for n in query_names if n not in official_res and n not in failed_official]
    aur_res: dict[str, dict] = {}
    if not args.official_only and aur_names:
        try:
            aur_res = aur_batch(aur_names)
        except Exception as exc:  # noqa: BLE001
            errors.append(f"AUR batch: {exc}")

    missing: list[tuple[str, str]] = []
    wrong_aur: list[tuple[str, str]] = []
    rows: list[dict] = []
    for rel, (names, _list_want) in lists.items():
        for n in names:
            if n in SURFACE_PACKAGES:
                where = "linux-surface repo"
                version = "not checked online"
                status = "OK"
            elif n in LOCAL_PACKAGES:
                where = "local source"
                version = LOCAL_SOURCES.get(n, "local/")
                status = "OK"
                want = "local"
            else:
                # A package may be used by base/live and still be built from
                # the AUR (for example wvkbd). Only packages outside the AUR
                # list must be official.
                if rel == "packages/aur.list":
                    want = "aur"
                elif n in aur_set:
                    want = "aur-ok"
                else:
                    want = "official"
                if n in official_res:
                    where = "official:" + str(official_res[n].get("repo"))
                    version = f"{official_res[n].get('version')}-{official_res[n].get('rel')}"
                    status = "OK"
                    if want == "aur":
                        status = "WARN"
                        wrong_aur.append((rel, n))
                elif n in aur_res:
                    where = "aur"
                    version = aur_res[n].get("Version", "?")
                    status = "OK" if want in ("aur", "aur-ok") else "WRONG"
                    if want == "official":
                        missing.append((rel, n))
                elif n in failed_official:
                    where = "query error"
                    version = ""
                    status = "ERROR"
                else:
                    where = "not found"
                    version = ""
                    status = "MISSING"
                    if not args.official_only or want == "official":
                        missing.append((rel, n))
            rows.append({"list": rel, "package": n, "expected": want, "found": where, "version": version, "status": status})
            print(f"  {status:7} {n:28} {where:16} {version:18} ({rel})")

    print()
    print(f"Official packages found: {len(official_res)}")
    print(f"AUR packages found:      {len(aur_res)}")
    if wrong_aur:
        print("Note: these packages are now official (update packages/aur.list):")
        for rel, n in wrong_aur:
            print(f"  - {n} ({rel})")
    if missing:
        print("Missing or wrong repository:", file=sys.stderr)
        for rel, n in sorted(set(missing)):
            print(f"  - {n} ({rel})", file=sys.stderr)
    if errors:
        print("Query errors:", file=sys.stderr)
        for e in errors:
            print("  - " + e, file=sys.stderr)

    if args.json:
        out = Path(args.json)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps({"rows": rows, "missing": missing, "wrong_aur": wrong_aur, "errors": errors}, indent=2), encoding="utf-8")

    if missing or errors:
        print("PACKAGE CHECK FAILED", file=sys.stderr)
        return 1
    print("PACKAGE CHECK PASSED")
    return 0

if __name__ == "__main__":
    sys.exit(main())
