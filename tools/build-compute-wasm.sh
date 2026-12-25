#!/usr/bin/env bash
# Rebuild the small WASM modules used by Flux Compute workers.
# The built .wasm files are committed in rootfs/usr/share/flux/compute/web/.
#
# Needs one of: zig (or python-zig from `pip install ziglang`) or clang with
# wasm-ld. Example: pip install ziglang && tools/build-compute-wasm.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/rootfs/usr/share/flux/compute/wasm"
OUT="$ROOT/rootfs/usr/share/flux/compute/web"

CC=""
if command -v zig >/dev/null 2>&1; then CC="zig cc"; fi
if [ -z "$CC" ] && command -v python-zig >/dev/null 2>&1; then CC="python-zig cc"; fi
if [ -z "$CC" ] && command -v clang >/dev/null 2>&1 && command -v wasm-ld >/dev/null 2>&1; then CC="clang"; fi
if [ -z "$CC" ]; then
  echo "build-compute-wasm.sh: need zig (pip install ziglang) or clang with wasm-ld" >&2
  exit 1
fi

mkdir -p "$OUT"
for name in deflate infer; do
  $CC -target wasm32-freestanding -nostdlib -O2 -Wl,--no-entry \
    -o "$OUT/$name.wasm" "$SRC/$name.c"
  echo "built $OUT/$name.wasm ($(wc -c < "$OUT/$name.wasm") bytes)"
done
