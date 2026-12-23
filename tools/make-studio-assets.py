#!/usr/bin/env python3
"""Generate the built-in Flux Shots Studio media library.

Everything is synthesised here so the library is small, offline, royalty free
and reproducible. Writes .wav loops and .png b-roll stills plus library.json
into rootfs/usr/share/flux/studio. Run from the repo root:

    python tools/make-studio-assets.py
"""
from __future__ import annotations

import json
import math
import random
import struct
import sys
import wave
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEST = ROOT / "rootfs" / "usr" / "share" / "flux" / "studio"
SR = 16000


def write_wav(path: Path, samples: list[float], rate: int = SR) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    frames = bytearray()
    for s in samples:
        v = max(-1.0, min(1.0, s))
        frames += struct.pack("<h", int(v * 30000))
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(bytes(frames))


def note(freq: float, t: float) -> float:
    return math.sin(2 * math.pi * freq * t)


def music(style: str, seconds: float, bpm: int) -> list[float]:
    """A short seamless-feeling loop: bass pulse, chord pad and a simple arp."""
    n = int(SR * seconds)
    beat = 60.0 / bpm
    roots = {"lofi": 174.61, "cinematic": 130.81, "upbeat": 196.0, "calm": 146.83, "ambient": 110.0, "trap": 155.56, "corporate": 164.81}
    root = roots.get(style, 164.81)
    chords = {"lofi": [1.0, 1.189, 1.498], "cinematic": [1.0, 1.26, 1.498], "upbeat": [1.0, 1.26, 1.498],
              "calm": [1.0, 1.189, 1.498], "ambient": [1.0, 1.5, 2.0], "trap": [1.0, 1.189, 1.498], "corporate": [1.0, 1.25, 1.5]}[style]
    arp = [1.0, 1.189, 1.498, 2.0, 1.498, 1.189, 1.26, 2.0][:8]
    out = []
    for i in range(n):
        t = i / SR
        phase_in_bar = (t % (beat * 4)) / (beat * 4)
        swell = 0.5 - 0.5 * math.cos(2 * math.pi * phase_in_bar)
        v = 0.0
        for k, r in enumerate(chords):
            v += note(root * r, t) * (0.11 + 0.03 * k) * (0.6 + 0.4 * swell)
        b = (t % beat) / beat
        bass = note(root / 2, t) * max(0.0, 1.0 - b * 3.0) * 0.22
        step = int(t / (beat / 2)) % len(arp)
        at = (t % (beat / 2)) / (beat / 2)
        lead = note(root * 2 * arp[step], t) * max(0.0, 1.0 - at * 2.2) * (0.10 if style not in ("ambient", "calm") else 0.06)
        v += bass + lead
        if style in ("upbeat", "trap", "lofi", "corporate"):
            # soft kick and tick
            kb = (t % beat) / beat
            v += math.sin(2 * math.pi * (55 - 25 * kb) * t) * max(0.0, 1.0 - kb * 6.0) * 0.28
            hb = (t % (beat / 2)) / (beat / 2)
            if int(t / (beat / 2)) % 2 == 1:
                v += (random.random() * 2 - 1) * max(0.0, 1.0 - hb * 20.0) * 0.05
        if style == "lofi":
            v *= 0.85
        out.append(v)
    fade = int(SR * 0.02)
    for i in range(fade):
        g = i / fade
        out[i] *= g
        out[-1 - i] *= g
    return out


def sfx(kind: str) -> list[float]:
    rng = random.Random(7)
    if kind == "whoosh":
        n, out, lp = int(SR * 0.55), [], 0.0
        for i in range(n):
            t = i / n
            env = math.sin(math.pi * t) ** 2
            cutoff = 0.05 + 0.5 * t
            lp += cutoff * ((rng.random() * 2 - 1) - lp)
            out.append(lp * env * 0.9)
        return out
    if kind == "riser":
        n, out, ph = int(SR * 1.0), [], 0.0
        for i in range(n):
            t = i / n
            f = 180 + 1400 * t * t
            ph += 2 * math.pi * f / SR
            out.append(math.sin(ph) * t * 0.5)
        return out
    if kind == "pop":
        n, out = int(SR * 0.16), []
        for i in range(n):
            t = i / SR
            f = 900 * math.exp(-t * 26) + 170
            out.append(math.sin(2 * math.pi * f * t) * math.exp(-t * 22) * 0.8)
        return out
    if kind == "click":
        n, out = int(SR * 0.05), []
        for i in range(n):
            out.append((rng.random() * 2 - 1) * math.exp(-i / 60) * 0.6)
        return out
    # ding
    n, out = int(SR * 0.9), []
    for i in range(n):
        t = i / SR
        out.append((math.sin(2 * math.pi * 880 * t) + 0.5 * math.sin(2 * math.pi * 1320 * t)) * math.exp(-t * 5) * 0.5)
    return out


def png(path: Path, w: int, h: int, fn) -> None:
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            raw += bytes(fn(x / w, y / h))
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def broll_png(path: Path, kind: str) -> None:
    def noise(x: float, y: float, s: float) -> float:
        return 0.5 + 0.5 * math.sin((x * 13.1 + y * 7.3) * s) * math.cos((x * 5.7 - y * 11.2) * s)
    if kind == "sunset":
        fn = lambda x, y: (int(255 * (0.95 - 0.35 * y)), int(255 * (0.42 + 0.25 * (1 - y))), int(255 * (0.38 + 0.4 * (1 - y))))
    elif kind == "ocean":
        fn = lambda x, y: (int(255 * (0.08 + 0.12 * y)), int(255 * (0.32 + 0.3 * (1 - abs(y - 0.5)))), int(255 * (0.62 + 0.25 * noise(x, y, 2.2))))
    elif kind == "forest":
        fn = lambda x, y: (int(255 * (0.06 + 0.12 * noise(x, y, 3.1))), int(255 * (0.32 + 0.35 * (1 - y))), int(255 * (0.16 + 0.15 * noise(x, y, 1.7))))
    elif kind == "city":
        fn = lambda x, y: (int(255 * (0.10 + 0.1 * y)), int(255 * (0.14 + 0.16 * y)), int(255 * (0.32 + 0.3 * (1 - y)))) if (x * 9) % 1 > 0.2 else (int(255 * 0.85), int(255 * 0.78), int(255 * 0.5))
    else:  # studio grid
        def fn(x, y):
            g = 0.9 if (x * 10) % 1 < 0.06 or (y * 16) % 1 < 0.06 else 0.0
            return (int(255 * (0.10 + 0.5 * g)), int(255 * (0.11 + 0.15 * (1 - y) + 0.3 * g)), int(255 * (0.18 + 0.2 * (1 - y) + 0.5 * g)))
    png(path, 360, 640, fn)


def main() -> int:
    DEST.mkdir(parents=True, exist_ok=True)
    lib: dict[str, list[dict]] = {"music": [], "sfx": [], "broll": []}
    tracks = [
        ("lofi", "Lofi Study Loop", "lofi", ["chill", "beats", "study", "relaxed"], 82, 3.0),
        ("cinematic", "Cinematic Rise", "cinematic", ["epic", "film", "trailer", "dramatic"], 70, 3.4),
        ("upbeat", "Upbeat Launch", "upbeat", ["happy", "vlog", "energetic", "pop"], 120, 3.0),
        ("calm", "Calm Keys", "calm", ["gentle", "piano", "tutorial", "soft"], 84, 3.0),
        ("ambient", "Ambient Drift", "ambient", ["space", "background", "drone", "slow"], 60, 4.0),
        ("trap", "Trap Bounce", "trap", ["hiphop", "beat", "short", "reel"], 100, 2.4),
        ("corporate", "Clean Corporate", "corporate", ["business", "explainer", "product", "light"], 96, 2.5),
    ]
    for tid, name, mood, tags, bpm, secs in tracks:
        f = DEST / f"music-{tid}.wav"
        write_wav(f, music(mood, secs, bpm))
        lib["music"].append({"id": tid, "name": name, "mood": mood, "tags": tags, "bpm": bpm, "seconds": secs, "path": f.name, "license": "Flux original (CC0)"})
    for sid, name, tags, secs in [
        ("whoosh", "Whoosh", ["transition", "swish", "cut"], 0.55),
        ("pop", "Pop", ["text", "bubble", "notify"], 0.16),
        ("click", "Click", ["ui", "tick", "tap"], 0.05),
        ("ding", "Ding", ["notify", "bell", "success"], 0.9),
        ("riser", "Riser", ["build", "suspense", "transition"], 1.0),
    ]:
        f = DEST / f"sfx-{sid}.wav"
        write_wav(f, sfx(sid))
        lib["sfx"].append({"id": sid, "name": name, "mood": "", "tags": tags, "seconds": secs, "path": f.name, "license": "Flux original (CC0)"})
    for bid, name, tags in [
        ("sunset", "Sunset Gradient", ["warm", "vertical", "background"]),
        ("ocean", "Ocean Waves", ["water", "blue", "calm"]),
        ("forest", "Forest Mist", ["green", "nature"]),
        ("city", "City Night", ["urban", "dark"]),
        ("grid", "Studio Grid", ["tech", "product", "grid"]),
    ]:
        f = DEST / f"broll-{bid}.png"
        broll_png(f, bid)
        lib["broll"].append({"id": bid, "name": name, "mood": tags[0], "tags": tags, "seconds": 3.0, "path": f.name, "license": "Flux original (CC0)"})
    (DEST / "library.json").write_text(json.dumps(lib, indent=1) + "\n", encoding="utf-8", newline="\n")
    total = sum(f.stat().st_size for f in DEST.iterdir() if f.is_file())
    print(f"studio library: {len(lib['music'])} music, {len(lib['sfx'])} sfx, {len(lib['broll'])} b-roll, {total // 1024} KiB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
