#!/usr/bin/env bash
# Compile all local Flux app sources before package builds.
# Runs inside the Arch build container after Qt6 and the app libraries are installed.
# Ninja keeps going after an error, and every app is checked, so all missing
# includes are reported together.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

failed=()
for entry in "files flux-files" "red flux-red" "ai flux-ai" "browser flux-browser" "office flux-office" "camera flux-camera" "monitor flux-monitor" "code flux-code"; do
  read -r dir name <<<"$entry"
  echo "--- app compile check: $name ---"
  srcroot="$TMP/$name/srcroot"
  build="$TMP/$name/build"
  mkdir -p "$srcroot"
  cp -a "$ROOT/$dir/." "$srcroot/"
  rm -f "$srcroot/PKGBUILD"

  if ! cmake -S "$srcroot" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Debug >"$TMP/$name-config.log" 2>&1; then
    echo "FAIL  $name: CMake configure failed" >&2
    cat "$TMP/$name-config.log" >&2
    failed+=("$name")
    continue
  fi
  if ! cmake --build "$build" -- -k 0 >"$TMP/$name-build.log" 2>&1; then
    echo "FAIL  $name: compile failed" >&2
    cat "$TMP/$name-build.log" >&2
    failed+=("$name")
  else
    echo "PASS  $name"
  fi
done

if [ "${#failed[@]}" -ne 0 ]; then
  echo "App source compile check failed for: ${failed[*]}" >&2
  exit 1
fi
echo "App source compile check passed for all local apps"
