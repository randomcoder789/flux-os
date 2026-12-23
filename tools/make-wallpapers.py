#!/usr/bin/env python3
"""Generate the six Flux UI v2 gradient wallpapers (pure Python, no deps).

Each preset gets a dark gradient with a soft glow, matching the preset colour.
Run from the repo root:  python tools/make-wallpapers.py
"""
from __future__ import annotations

import shutil
import struct
import zlib
from pathlib import Path

W, H = 1024, 640
OUT = Path("rootfs/usr/share/flux/wallpapers")

# (top-left, bottom-right, glow, glow strength)
WALLPAPERS = {
    "midnight-blue": ((16, 22, 38), (22, 18, 48), (60, 78, 150), 0.55),
    "forest-night": ((10, 24, 17), (16, 38, 26), (40, 110, 70), 0.50),
    "ocean-deep": ((6, 22, 32), (8, 40, 54), (24, 120, 140), 0.50),
    "monochrome": ((16, 16, 16), (34, 34, 34), (110, 110, 110), 0.35),
    "nord-frost": ((38, 44, 56), (58, 66, 82), (136, 192, 208), 0.40),
    "terminal-green": ((4, 12, 7), (8, 26, 14), (30, 160, 80), 0.45),
}


def chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def png_bytes(pixels: list[bytes]) -> bytes:
    raw = b"".join(b"\x00" + row for row in pixels)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def make(name: str, top, bottom, glow, strength: float) -> None:
    cx, cy = W * 0.66, H * 0.58
    rad = W * 0.55
    rows: list[bytes] = []
    for y in range(H):
        ty = y / (H - 1)
        # Ease the vertical gradient toward the bottom colour.
        ey = ty * ty * (3 - 2 * ty)
        base = [top[i] + (bottom[i] - top[i]) * ey for i in range(3)]
        row = bytearray(W * 3)
        for x in range(W):
            # Soft vignette at the edges keeps the dark corners calm.
            dx = (x / (W - 1)) - 0.5
            dy = ty - 0.5
            vig = max(0.0, 1.0 - (dx * dx + dy * dy) * 1.15)
            gx, gy = x - cx, y - cy
            g = max(0.0, 1.0 - (gx * gx + gy * gy) / (rad * rad))
            g = g * g * strength
            i = x * 3
            for c in range(3):
                v = base[c] + (glow[c] - base[c]) * g
                v *= 0.55 + 0.45 * vig
                row[i + c] = 0 if v < 0 else (255 if v > 255 else int(v))
        rows.append(bytes(row))
    data = png_bytes(rows)
    (OUT / f"{name}.png").write_bytes(data)
    print(f"wrote {OUT / (name + '.png')} ({len(data)} bytes)")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (top, bottom, glow, strength) in WALLPAPERS.items():
        make(name, top, bottom, glow, strength)
    default = OUT / "midnight-blue.png"
    shutil.copyfile(default, OUT / "flux-default.png")
    overlay = Path("shell/patches/overlays/flux-default.png")
    if overlay.parent.is_dir():
        shutil.copyfile(default, overlay)


if __name__ == "__main__":
    main()
