#!/usr/bin/env python3
"""Generate the 11 Flux app icons as crisp 512 px SVGs.

Look: rounded tile (22% radius), accent gradient, soft top-left light, faint
ring, white glyph with a soft glow. Run from the repo root:
  python tools/make-icons.py
Files: rootfs/usr/share/flux/icons/flux-<name>.svg
"""
from __future__ import annotations

from pathlib import Path

OUT = Path("rootfs/usr/share/flux/icons")


def tile(name: str, accent: str, glyph: str, dark: str = "#101624") -> str:
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <defs>
    <linearGradient id="tile" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="{accent}"/>
      <stop offset="0.55" stop-color="{accent}" stop-opacity="0.78"/>
      <stop offset="1" stop-color="{dark}"/>
    </linearGradient>
    <radialGradient id="light" cx="0.28" cy="0.22" r="0.62">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.42"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </radialGradient>
    <filter id="glow" x="-30%" y="-30%" width="160%" height="160%">
      <feGaussianBlur stdDeviation="7" result="b"/>
      <feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
    </filter>
  </defs>
  <rect x="16" y="16" width="480" height="480" rx="108" fill="url(#tile)"/>
  <rect x="16" y="16" width="480" height="480" rx="108" fill="url(#light)"/>
  <rect x="34" y="34" width="444" height="444" rx="92" fill="none" stroke="#ffffff" stroke-opacity="0.18" stroke-width="4"/>
  <g filter="url(#glow)" fill="#ffffff" stroke="#ffffff" stroke-linejoin="round" stroke-linecap="round">
{glyph}
  </g>
</svg>
'''


ICONS = {
    "browser": ("#6ea8ff", '''    <circle cx="256" cy="256" r="128" fill="none" stroke-width="18"/>
    <ellipse cx="256" cy="256" rx="62" ry="128" fill="none" stroke-width="14"/>
    <path d="M132 256 H380 M150 198 H362 M150 314 H362" fill="none" stroke-width="12"/>
    <path d="M256 150 L296 256 L256 362 L216 256 Z" fill="#fff7e6" stroke="none"/>
    <circle cx="256" cy="256" r="14" fill="#6ea8ff" stroke="none"/>'''),
    "office": ("#7c9cff", '''    <path d="M150 110 H318 L382 174 V402 H150 Z" fill="url(#tile)" fill-opacity="0.35" stroke-width="18"/>
    <path d="M318 110 V174 H382" fill="none" stroke-width="16"/>
    <rect x="182" y="148" width="118" height="22" rx="11" fill="#8b7cf6" stroke="none"/>
    <path d="M186 220 H340 M186 262 H330 M186 304 H300" fill="none" stroke-width="14"/>
    <path d="M282 360 L360 282 L384 306 L306 384 L270 394 Z" fill="#fff3d6" stroke="none"/>'''),
    "files": ("#58b8ff", '''    <path d="M110 160 Q110 132 138 132 H214 L246 170 H374 Q402 170 402 198 V360 Q402 390 372 390 H140 Q110 390 110 360 Z" fill="#ffffff" fill-opacity="0.22" stroke-width="16"/>
    <path d="M182 118 H340 V318 H182 Z" fill="#ffffff" fill-opacity="0.88" stroke="none"/>
    <path d="M212 172 H310 M212 214 H310 M212 256 H270" fill="none" stroke="#58b8ff" stroke-width="14"/>'''),
    "ai": ("#8b7cf6", '''    <path d="M256 96 L296 216 L416 256 L296 296 L256 416 L216 296 L96 256 L216 216 Z" fill="#fff4d8" stroke="none"/>
    <path d="M374 118 L388 156 L426 170 L388 184 L374 222 L360 184 L322 170 L360 156 Z" fill="#2dd4bf" stroke="none"/>
    <path d="M132 342 L142 370 L170 380 L142 390 L132 418 L122 390 L94 380 L122 370 Z" fill="#a7f3e8" stroke="none"/>'''),
    "red": ("#ff5d6c", '''    <path d="M256 82 L390 128 V250 Q390 356 256 430 Q122 356 122 250 V128 Z" fill="url(#tile)" fill-opacity="0.45" stroke-width="18"/>
    <circle cx="256" cy="226" r="34" fill="none" stroke-width="16"/>
    <path d="M256 258 V318" fill="none" stroke-width="18"/>
    <path d="M256 46 V82 M256 430 V466 M88 256 H122 M390 256 H424" fill="none" stroke-width="14"/>'''),
    "terminal": ("#39ff88", '''    <rect x="96" y="120" width="320" height="272" rx="42" fill="#0a1a10" fill-opacity="0.55" stroke-width="18"/>
    <circle cx="152" cy="172" r="14" fill="#ff5d6c" stroke="none"/>
    <circle cx="200" cy="172" r="14" fill="#ffc857" stroke="none"/>
    <circle cx="248" cy="172" r="14" fill="#39ff88" stroke="none"/>
    <path d="M160 248 L214 292 L160 336" fill="none" stroke-width="22"/>
    <path d="M252 336 H350" fill="none" stroke-width="22"/>'''),
    "settings": ("#9fb4d8", '''    <g fill="#ffffff" stroke="none">
      <circle cx="256" cy="256" r="116"/>
      <rect x="236" y="74" width="40" height="70" rx="12"/>
      <rect x="236" y="368" width="40" height="70" rx="12"/>
      <rect x="74" y="236" width="70" height="40" rx="12"/>
      <rect x="368" y="236" width="70" height="40" rx="12"/>
      <rect x="236" y="74" width="40" height="70" rx="12" transform="rotate(45 256 256)"/>
      <rect x="236" y="368" width="40" height="70" rx="12" transform="rotate(45 256 256)"/>
      <rect x="236" y="74" width="40" height="70" rx="12" transform="rotate(-45 256 256)"/>
      <rect x="236" y="368" width="40" height="70" rx="12" transform="rotate(-45 256 256)"/>
    </g>
    <circle cx="256" cy="256" r="74" fill="#2a3446" stroke="none"/>
    <path d="M312 198 A80 80 0 0 1 312 314" fill="none" stroke="#6ea8ff" stroke-width="18"/>'''),
    "camera": ("#35d0d8", '''    <path d="M120 190 Q120 162 148 162 H196 L224 128 H288 L316 162 H364 Q392 162 392 190 V356 Q392 384 364 384 H148 Q120 384 120 356 Z" fill="url(#tile)" fill-opacity="0.4" stroke-width="18"/>
    <circle cx="256" cy="274" r="78" fill="none" stroke-width="18"/>
    <circle cx="256" cy="274" r="42" fill="#ffffff" fill-opacity="0.85" stroke="none"/>
    <circle cx="356" cy="204" r="14" fill="#fff4d8" stroke="none"/>'''),
    "monitor": ("#35d0d8", '''    <rect x="82" y="108" width="348" height="230" rx="34" fill="#0a1c22" fill-opacity="0.55" stroke-width="18"/>
    <path d="M118 248 H166 L196 190 L232 292 L262 224 L286 258 H394" fill="none" stroke="#7dffea" stroke-width="18"/>
    <rect x="286" y="160" width="22" height="46" rx="8" fill="#ffffff" stroke="none"/>
    <rect x="318" y="140" width="22" height="66" rx="8" fill="#ffffff" stroke="none"/>
    <rect x="350" y="176" width="22" height="30" rx="8" fill="#ffffff" stroke="none"/>
    <path d="M256 338 V398 M182 408 H330" fill="none" stroke-width="20"/>'''),
    "shots": ("#7c9cff", '''    <rect x="128" y="148" width="256" height="228" rx="26" fill="#ffffff" fill-opacity="0.2" stroke-width="16"/>
    <path d="M158 332 L226 252 L278 306 L320 266 L366 326" fill="none" stroke-width="16"/>
    <circle cx="318" cy="206" r="22" fill="#fff4d8" stroke="none"/>
    <path d="M96 148 V96 H148 M364 96 H416 V148 M96 364 V416 H148 M364 416 H416 V364" fill="none" stroke-width="20"/>'''),
    "link": ("#35d0d8", '''    <rect x="92" y="112" width="220" height="296" rx="34" fill="#0a1c22" fill-opacity="0.5" stroke-width="18"/>
    <rect x="322" y="200" width="112" height="196" rx="26" fill="#ffffff" fill-opacity="0.92" stroke="none"/>
    <rect x="346" y="236" width="64" height="96" rx="10" fill="#35d0d8" stroke="none"/>
    <circle cx="378" cy="362" r="12" fill="#35d0d8" stroke="none"/>
    <path d="M272 132 Q336 112 398 140 M286 176 Q336 160 384 180" fill="none" stroke-width="16"/>'''),
}


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (accent, glyph) in ICONS.items():
        p = OUT / f"flux-{name}.svg"
        p.write_text(tile(name, accent, glyph), encoding="utf-8", newline="\n")
        print(f"wrote {p} ({p.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
