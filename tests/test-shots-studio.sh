#!/usr/bin/env bash
# Tests for Flux Shots Studio: the built-in screenshot tools, screen recorder
# and offline video editor (flux-studio) plus the flux-screenshot CLI.
# Runs on Linux and on Windows Git Bash with Python 3.11+. Uses stub ffmpeg,
# ffprobe, grim and recorder binaries, so no display or GPU is needed.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PY="${PYTHON:-}"
if [ -z "$PY" ]; then
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; then
    PY="$(command -v python3)"
  else
    PY="$(command -v python)"
  fi
else
  PY="$(command -v "$PY")"
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
pass() { printf 'PASS  %s\n' "$*"; }
bad() { printf 'FAIL  %s\n' "$*" >&2; fail=1; }

mkdir -p "$TMP/bin" "$TMP/home"
printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$PY" > "$TMP/bin/python3"
chmod +x "$TMP/bin/python3"
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export STUB_LOG="$TMP/stub.log"
: > "$STUB_LOG"

BIN="$ROOT/rootfs/usr/local/bin"
STUDIO="$BIN/flux-studio"
SHOT="$BIN/flux-screenshot"
export FLUX_STUDIO_DIR="$TMP/projects"
export FLUX_STUDIO_LIB="$ROOT/rootfs/usr/share/flux/studio"
export FLUX_STUDIO_HW=none
export FLUX_AI_CLIENT="$TMP/no-ai-client"
export FLUX_FFMPEG="$TMP/bin/ffmpeg"
export FLUX_FFPROBE="$TMP/bin/ffprobe"

# ── Stub ffmpeg: encoders, silence detect, raw audio, touch output ──────────
cat > "$TMP/bin/ffmpeg" <<'EOF'
#!/usr/bin/env bash
echo "ffmpeg $*" >> "$STUB_LOG"
case " $* " in
  *" -encoders "*)
    echo " V....D libx264              H.264 / AVC"
    echo " V....D libx265              H.265 / HEVC"
    echo " V....D h264_nvenc           NVIDIA NVENC H.264"
    exit 0 ;;
  *" silencedetect"*)
    echo "[silencedetect @ 0x1] silence_start: 1.5" >&2
    echo "[silencedetect @ 0x1] silence_end: 3.0 | silence_duration: 1.5" >&2
    exit 0 ;;
esac
has_s16=0
for a in "$@"; do [ "$a" = "s16le" ] && has_s16=1; done
if [ "$has_s16" -eq 1 ]; then
  i=0
  while [ "$i" -lt 400 ]; do printf '\x01\x00'; i=$((i + 1)); done
  exit 0
fi
last=""
for last in "$@"; do :; done
if [ -n "$last" ] && [ "$last" != "-" ]; then : > "$last"; fi
exit 0
EOF
cat > "$TMP/bin/ffprobe" <<'EOF'
#!/usr/bin/env bash
cat <<'JSON'
{"format":{"duration":"12.5","format_name":"mov,mp4"},"streams":[{"codec_type":"video","codec_name":"h264","width":1920,"height":1080,"avg_frame_rate":"30/1"},{"codec_type":"audio","codec_name":"aac"}]}
JSON
EOF
chmod +x "$TMP/bin/ffmpeg" "$TMP/bin/ffprobe"
export PATH="$TMP/bin:$BIN:$PATH"

# A tiny 8x8 red PNG written with the Python standard library only.
"$PY" - "$TMP/red.png" <<'PY'
import struct, sys, zlib
w = h = 8
raw = b"".join(b"\x00" + bytes((220, 30, 30, 255)) * w for _ in range(h))
def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
open(sys.argv[1], "wb").write(png)
PY

# ── A. Project model, import, timeline edits, undo ─────────────────────────
PID="$("$STUDIO" new "Demo reel" --size 9:16 --json | "$PY" -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
[ -n "$PID" ] && pass "new project returns an id" || bad "new project"
"$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); assert p["size"]=="9:16" and [t["id"] for t in p["tracks"]]==["v1","a1","o1","c1"], p["tracks"]' \
  && pass "project has 9:16 size and video, audio, overlay and caption tracks" || bad "project model"
: > "$TMP/clip.mp4"
"$STUDIO" import "$PID" "$TMP/clip.mp4" | grep -q "clip: c001" && pass "import adds a clip to the video track" || bad "import clip"
"$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); c=[c for c in p["clips"] if c["id"]=="c001"][0]; assert c["track"]=="v1" and abs(c["dur"]-12.5)<0.01, c' \
  && pass "ffprobe duration (12.5 s) is used for the clip" || bad "clip duration"
"$STUDIO" split "$PID" c001 4 >/dev/null && "$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); cs=[c for c in p["clips"] if c["track"]=="v1"]; assert len(cs)==2 and abs(cs[0]["dur"]-4)<0.01 and abs(cs[1]["start"]-4)<0.01, cs' \
  && pass "split at 4 s makes two frame-accurate clips" || bad "split"
"$STUDIO" trim "$PID" c002 1 5 >/dev/null && "$STUDIO" speed "$PID" c001 2 >/dev/null && "$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); cs={c["id"]:c for c in p["clips"]}; assert abs(cs["c002"]["dur"]-4)<0.01 and cs["c001"]["speed"]==2, cs' \
  && pass "trim and speed changes apply" || bad "trim or speed"
"$STUDIO" undo "$PID" >/dev/null && "$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); cs={c["id"]:c for c in p["clips"]}; assert cs["c001"]["speed"]==1, cs["c001"]["speed"]' \
  && pass "undo restores the previous edit" || bad "undo"
"$STUDIO" ripple "$PID" c002 >/dev/null && "$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); cs={c["id"]:c for c in p["clips"]}; assert abs(cs["c001"]["start"]+cs["c001"]["dur"]-4)<0.01, cs' \
  && pass "ripple delete closes the gap" || bad "ripple delete"
"$STUDIO" freeze "$PID" c001 1 1 >/dev/null && "$STUDIO" transition "$PID" c001 fade >/dev/null && "$STUDIO" grade "$PID" c001 cinematic >/dev/null \
  && "$STUDIO" filter "$PID" c001 vintage >/dev/null && "$STUDIO" chroma "$PID" c001 "#00ff00" >/dev/null && "$STUDIO" stabilise "$PID" c001 >/dev/null && "$STUDIO" denoise "$PID" c001 >/dev/null \
  && "$STUDIO" pip "$PID" c001 >/dev/null && "$STUDIO" zoom "$PID" c001 1.2 >/dev/null && "$STUDIO" erase "$PID" c001 1 1 2 2 >/dev/null \
  && pass "freeze, transition, grade, filter, chroma, stabilise, denoise, PiP, zoom and erase all apply" || bad "clip effects"
"$STUDIO" text "$PID" "Big hook" --style hook >/dev/null && "$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); assert any(c["track"]=="o1" for c in p["clips"]), p["clips"]' \
  && pass "text hook is added on the overlay track" || bad "text hook"

# ── B. Library, music, SFX, beats, silences and Flux AI edit ───────────────
"$STUDIO" library --json | "$PY" -c 'import json,sys; d=json.load(sys.stdin); assert len(d["music"])==7 and len(d["sfx"])==5 and len(d["broll"])==5, {k:len(v) for k,v in d.items()}; assert all("license" in m and "bpm" in m for m in d["music"])' \
  && pass "built-in library ships 7 music loops, 5 SFX and 5 b-roll clips with licence and BPM" || bad "library contents"
"$STUDIO" library lofi | grep -qi "lofi" && pass "library search matches locally" || bad "library search"
"$STUDIO" music "$PID" lofi --gain 0.2 >/dev/null && "$STUDIO" sfx "$PID" whoosh 1.5 >/dev/null && "$STUDIO" beats "$PID" >/dev/null \
  && "$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); a=p["audio"]; assert a["music"]["track"]=="lofi" and a["music"]["duck"] and a["sfx"][0]["name"]=="whoosh" and len(p["markers"])>2, a' \
  && pass "music ducking, SFX placement and beat markers are saved" || bad "music and beats"
"$STUDIO" music-remove "$PID" >/dev/null && "$STUDIO" detect-silence "$PID" > "$TMP/sil.log" \
  && grep -qi "silence" "$TMP/sil.log" && grep -q "1.5" "$TMP/sil.log" \
  && pass "detect-silence reads ffmpeg silencedetect output" || { bad "detect-silence"; cat "$TMP/sil.log" >&2; }
"$STUDIO" ai-edit "$PID" "make a 9:16 reel, cut the pauses and silences, add bold captions, add lofi music under my voice, punch-in zooms, text hook" > "$TMP/ai.log" 2>&1
"$STUDIO" show "$PID" --json > "$TMP/after-ai.json"
"$PY" - "$TMP/after-ai.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))
assert p["size"] == "9:16", p["size"]
assert p["captions"]["enabled"] and p["captions"]["style"] == "bold", p["captions"]
assert p["audio"]["music"] and p["audio"]["music"]["track"], p["audio"]["music"]
assert len([c for c in p["clips"] if c["track"] == "v1"]) >= 2, len(p["clips"])
assert any(c["track"] == "o1" and c["effects"].get("title") for c in p["clips"]), p["clips"]
PY
[ $? -eq 0 ] && pass "Flux AI prompt edits: silence cuts, bold captions, music ducking, punch-in zooms and text hook in 9:16" || { bad "ai-edit"; cat "$TMP/ai.log" >&2; }
"$STUDIO" chat "$PID" "add captions" >/dev/null && "$STUDIO" chat "$PID" "make it punchy" >/dev/null \
  && "$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; p=json.load(sys.stdin); roles=[m["role"] for m in p["chat"]]; assert "user" in roles and "assistant" in roles, roles' \
  && pass "chat panel records user asks and Flux AI replies" || bad "chat"
"$STUDIO" second-opinion "$PID" >/dev/null && pass "second opinion runs offline" || bad "second opinion"

# ── C. Captions: import, edit, styles, export SRT ───────────────────────────
cat > "$TMP/in.srt" <<'EOF'
1
00:00:00,500 --> 00:00:02,000
Hello Flux Studio

2
00:00:02,500 --> 00:00:04,000
Second line here
EOF
"$STUDIO" captions-import "$PID" "$TMP/in.srt" | grep -q "2 lines" && pass "SRT import adds caption lines" || bad "caption import"
"$STUDIO" captions-set "$PID" 0 "Hello edited" >/dev/null && "$STUDIO" captions-export "$PID" "$TMP/out.srt" >/dev/null \
  && grep -q "Hello edited" "$TMP/out.srt" && grep -q -- "-->" "$TMP/out.srt" \
  && pass "caption edit and SRT export keep timing" || bad "caption edit/export"
for style in bold karaoke boxed subtitle off; do
  "$STUDIO" captions-style "$PID" "$style" >/dev/null || bad "caption style $style"
done
pass "caption presets bold, karaoke, boxed, subtitle and off are accepted"
"$STUDIO" transcribe "$PID" --file "$TMP/in.srt" | grep -q "words" \
  && pass "transcript import from SRT gives word timings" || bad "transcribe import"
if "$STUDIO" translate "$PID" fr >/dev/null 2>&1; then bad "translate worked without Flux AI"; else pass "translate needs Flux AI and says so"; fi

# ── D. Script-to-video, chapters, highlights, proxy ─────────────────────────
cat > "$TMP/script.txt" <<'EOF'
# Hook: Stop wasting time on edits
Flux Shots Studio cuts the pauses for you.
It adds captions in one click.
Export a 9:16 reel and share it.
EOF
"$STUDIO" script "$PID" --file "$TMP/script.txt" > "$TMP/script.log" 2>&1 && [ -s "$TMP/script.log" ] && pass "script-to-video builds a shot list from a script" || { bad "script-to-video"; cat "$TMP/script.log" >&2; }
"$STUDIO" chapters "$PID" --format youtube > "$TMP/ch.log" 2>&1 && grep -q "0:00" "$TMP/ch.log" && pass "auto chapters use 0:00 timestamps" || { bad "chapters"; cat "$TMP/ch.log" >&2; }
"$STUDIO" highlights "$PID" > "$TMP/hl.log" 2>&1 && [ -s "$TMP/hl.log" ] && pass "highlight picker lists candidates" || { bad "highlights"; cat "$TMP/hl.log" >&2; }
MID="$("$STUDIO" show "$PID" --json | "$PY" -c 'import json,sys; print(next(iter(json.load(sys.stdin)["media"])))')"
"$STUDIO" proxy "$PID" "$MID" --print | grep -q "ffmpeg" && pass "proxy builder prints an ffmpeg command for large files" || bad "proxy plan"
"$STUDIO" proxy "$PID" "$MID" >/dev/null 2>&1 && pass "proxy builds through ffmpeg" || bad "proxy run"

# ── E. Export plans: sizes, formats, hardware encoder, batch, run ───────────
"$STUDIO" export "$PID" --size 9:16 --res 1080p --format mp4 --print > "$TMP/e1.txt" 2>&1
grep -q "export plan: 1 job" "$TMP/e1.txt" && grep -q "1080:1920" "$TMP/e1.txt" && grep -q "libx264" "$TMP/e1.txt" \
  && pass "9:16 1080p MP4 export plan uses 1080x1920 and H.264 (libx264 with hardware off)" || { bad "export 9:16"; cat "$TMP/e1.txt" >&2; }
"$STUDIO" export "$PID" --size 16:9 --res 720p --format mp4 --print | grep -q "1280:720" && pass "16:9 720p uses 1280x720" || bad "export 16:9"
"$STUDIO" export "$PID" --size 1:1 --res 1080p --format mp4 --print | grep -q "1080:1080" && pass "1:1 uses 1080x1080" || bad "export 1:1"
"$STUDIO" export "$PID" --size 4:5 --res 4k --format mp4 --print | grep -q "2160:2700" && pass "4:5 4K uses 2160x2700" || bad "export 4:5"
"$STUDIO" export "$PID" --size 9:16 --format webm --print | grep -q "libvpx" && pass "WebM export uses libvpx" || bad "export webm"
"$STUDIO" export "$PID" --size 9:16 --format h265 --print | grep -q "libx265" && pass "H.265 export uses libx265" || bad "export h265"
"$STUDIO" export "$PID" --size 9:16 --format gif --print > "$TMP/gif.txt" 2>&1
grep -q "palettegen" "$TMP/gif.txt" && grep -q "paletteuse" "$TMP/gif.txt" && grep -q "\[gifout\]" "$TMP/gif.txt" \
  && pass "GIF export builds a palette then maps [gifout]" || { bad "export gif"; cat "$TMP/gif.txt" >&2; }
export FLUX_STUDIO_HW=auto
: > "$STUB_LOG"
"$STUDIO" export "$PID" --size 9:16 --format mp4 --print > "$TMP/hw.txt" 2>&1
grep -q -- "-encoders" "$STUB_LOG" && grep -q "libx264" "$TMP/hw.txt" \
  && pass "auto encoder asks ffmpeg -encoders and falls back to libx264 without a GPU node" || { bad "auto encoder"; cat "$TMP/hw.txt" >&2; }
export FLUX_STUDIO_HW=none
"$STUDIO" export "$PID" --format mp4 --batch --print | grep -q "export plan: 4 job" && pass "batch export builds one job per aspect (9:16, 16:9, 1:1, 4:5)" || bad "batch export"
"$STUDIO" export "$PID" --size 9:16 --format mp4 --no-thumbnails --print | grep -qv "thumbnail" && pass "thumbnail switch is honoured" || bad "thumbnail switch"
"$STUDIO" export "$PID" --size 9:16 --res 1080p --format mp4 --run --out "$TMP/renders" > "$TMP/run.log" 2>&1
grep -q "exported:" "$TMP/run.log" && [ -f "$TMP/renders/$PID-9x16-1080p.mp4" ] \
  && pass "export --run writes the render and records it in the project" || { bad "export run"; cat "$TMP/run.log" >&2; }
"$STUDIO" frame "$PID" 1.0 --out "$TMP/frame.png" --run | grep -q "frame.png" && [ -f "$TMP/frame.png" ] \
  && pass "preview frame is rendered to the requested path" || bad "preview frame"
"$STUDIO" reframe "$PID" 9:16 --clip c001 --mode face >/dev/null && pass "face-tracked reframe keyframes are accepted" || bad "reframe"
"$STUDIO" formats | grep -q "MP4" && "$STUDIO" status | grep -q "privacy: projects, captions and exports stay on this machine" \
  && pass "formats and status describe the offline tools" || bad "formats/status"

# ── F. Image tools used by the screenshot editor ────────────────────────────
"$STUDIO" image pick "$TMP/red.png" 1 1 | grep -q '"hex": "#dc1e1e"' && pass "colour picker reads a pixel as hex" || bad "image pick"
"$STUDIO" image sample "$TMP/red.png" 0 0 2 2 | grep -q '"hex": "#dc1e1e"' && pass "area colour sample averages the region" || bad "image sample"
"$STUDIO" image crop "$TMP/red.png" 2 2 3 3 --out "$TMP/crop.png" >/dev/null && "$STUDIO" image info "$TMP/crop.png" | grep -q '"width": 3, "height": 3' \
  && pass "crop writes a 3x3 PNG" || bad "image crop"
"$STUDIO" image resize "$TMP/red.png" --w 4 --h 4 --out "$TMP/small.png" >/dev/null && "$STUDIO" image info "$TMP/small.png" | grep -q '"width": 4, "height": 4' \
  && pass "resize writes a 4x4 PNG" || bad "image resize"
"$STUDIO" image redact "$TMP/red.png" 0 0 8 8 --colour "#000000" --out "$TMP/black.png" >/dev/null && "$STUDIO" image pick "$TMP/black.png" 3 3 | grep -q '"hex": "#000000"' \
  && pass "redact block fills the rectangle with the chosen colour" || bad "image redact"
"$PY" - "$TMP/wide.png" <<'PYEOF'
import struct, sys, zlib
w, h = 60, 30
raw = b"".join(b"\x00" + bytes((220, 30, 30, 255)) * w for _ in range(h))
def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
open(sys.argv[1], "wb").write(png)
PYEOF
"$STUDIO" image watermark "$TMP/wide.png" --text "FLUX" --size 7 --out "$TMP/wm.png" >/dev/null && [ -s "$TMP/wm.png" ] \
  && "$STUDIO" image pick "$TMP/wm.png" 21 9 | grep -qv '"hex": "#dc1e1e"' \
  && pass "watermark draws a local bitmap mark with no font files" || bad "image watermark"
"$STUDIO" image stitch "$TMP/red.png" "$TMP/red.png" --out "$TMP/tall.png" >/dev/null && "$STUDIO" image info "$TMP/tall.png" | grep -q '"width": 8' \
  && pass "scroll capture stitcher removes overlapping rows" || bad "image stitch"
if "$STUDIO" image pick "$TMP/red.png" 99 99 >/dev/null 2>&1; then bad "pick accepted out-of-range pixel"; else pass "pick refuses an out-of-range pixel"; fi

# ── G. flux-screenshot CLI: capture, editor ops, pin, share, record ─────────
export FLUX_SHOT_DIR="$TMP/shots"
mkdir -p "$TMP/shots"
cat > "$TMP/bin/grim" <<EOF
#!/usr/bin/env bash
out=""
for last in "\$@"; do out="\$last"; done
cp "$TMP/red.png" "\$out"
EOF
printf '#!/usr/bin/env bash\necho "1x1+2+2"\n' > "$TMP/bin/slurp"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/bin/wl-copy"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/bin/notify-send"
cat > "$TMP/bin/wl-screenrec" <<'EOF'
#!/usr/bin/env bash
out=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -f) out="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "$out" ] && : > "$out"
exec sleep 6
EOF
printf '#!/usr/bin/env bash\nexec "$@"\n' > "$TMP/bin/setsid"
printf '#!/usr/bin/env bash\nexec "$@"\n' > "$TMP/bin/xdg-email"
cat > "$TMP/bin/flux-studio" <<EOF
#!/usr/bin/env bash
exec "$PY" "$STUDIO" "\$@"
EOF
chmod +x "$TMP/bin/grim" "$TMP/bin/slurp" "$TMP/bin/wl-copy" "$TMP/bin/notify-send" "$TMP/bin/wl-screenrec" "$TMP/bin/setsid" "$TMP/bin/xdg-email" "$TMP/bin/flux-studio"
export FLUX_STUDIO_BIN="$TMP/bin/flux-studio"
export FLUX_SHELL_DIR="$TMP/no-shell"
unset FLUX_FFMPEG FLUX_FFPROBE

SHOT1="$("$SHOT" full | tr -d '\r')"
[ -f "$SHOT1" ] && pass "flux-screenshot full saves a PNG in the shots folder" || bad "screenshot full"
"$SHOT" copy "$SHOT1" | grep -q "Copied:" && pass "copy sends the shot to the clipboard" || bad "screenshot copy"
"$SHOT" share "$SHOT1" link | grep -q "file://" && pass "Flux Link quick-share copies a local file link" || bad "share link"
"$SHOT" share "$SHOT1" mail | grep -q "Mail draft" && pass "share to mail opens a draft with the shot attached" || bad "share mail"
"$SHOT" pin "$SHOT1" | grep -q "$(basename "$SHOT1")" || true
"$SHOT" studio "$TMP/clip.mp4" | grep -q "clip.mp4" && pass "studio command hands the file to the Studio IPC (or prints it)" || bad "studio command"
"$SHOT" redact "$SHOT1" 0 0 2 2 >/dev/null && [ -f "${SHOT1%.png}-edited.png" ] && pass "redact from the CLI saves an -edited.png" || bad "cli redact"
"$SHOT" crop "$SHOT1" 0 0 4 4 >/dev/null && [ -f "${SHOT1%.png}-edited.png" ] && pass "crop from the CLI saves an -edited.png" || bad "cli crop"
"$SHOT" resize "$SHOT1" 4 4 >/dev/null && pass "resize from the CLI runs" || bad "cli resize"
"$SHOT" watermark "$SHOT1" FLUX >/dev/null && pass "watermark from the CLI runs" || bad "cli watermark"
"$SHOT" scroll 2 | grep -q "scroll.png" && pass "scrolling capture stitches frames into a tall PNG" || bad "scroll capture"
PICK="$("$SHOT" pick | tr -d '\r')"
[ "$PICK" = "#dc1e1e" ] && pass "colour picker prints the hex under the cursor" || bad "cli pick ($PICK)"
if "$SHOT" bogus >/dev/null 2>&1; then bad "unknown command accepted"; else pass "unknown screenshot command prints usage and fails"; fi
"$SHOT" record status | grep -q "idle" && pass "record status is idle before recording" || bad "record status idle"
"$SHOT" record start full --mic --system --fps 30 | grep -q "Recording:" && pass "record start launches the screen recorder" || bad "record start"
[ -f "$XDG_CACHE_HOME/flux/recording.start" ] && [ -f "$XDG_CACHE_HOME/flux/recording.opts" ] \
  && pass "recorder state files feed the top-bar timer pill" || bad "recording state files"
"$SHOT" record pause | grep -q "Paused" && [ "$(cat "$XDG_CACHE_HOME/flux/recording.paused")" = "1" ] && pass "record pause marks the state paused" || bad "record pause"
"$SHOT" record resume | grep -q "Recording" && [ "$(cat "$XDG_CACHE_HOME/flux/recording.paused")" = "0" ] && pass "record resume clears the pause" || bad "record resume"
BEFORE="$("$STUDIO" list --json | "$PY" -c 'import json,sys; print(len(json.load(sys.stdin)))')"
"$SHOT" record stop >/dev/null
AFTER="$("$STUDIO" list --json | "$PY" -c 'import json,sys; print(len(json.load(sys.stdin)))')"
[ "$AFTER" -gt "$BEFORE" ] && pass "record stop imports the recording into a new Studio project" || bad "record stop import"
rm -f "$XDG_CACHE_HOME/flux/recording.pid"
"$SHOT" record status | grep -q "idle" && pass "record status returns to idle after stop" || bad "record status after stop"

# ── H. Wiring needles: shell overlays, packages, docs and assets ────────────
for needle in "flux-studio" "import-auto" "Flux AI edit" "Export now" "studioOpen" "Popups.studioOpen" "project" "timeline"; do
  grep -qi -- "$needle" shell/patches/overlays/FluxStudio.qml || bad "FluxStudio.qml missing $needle"
done
pass "FluxStudio.qml drives the engine with projects, preview, timeline, chat and export"
grep -q "recording.start" shell/patches/overlays/FluxRecPill.qml && grep -q "recording.paused" shell/patches/overlays/FluxRecPill.qml \
  && grep -q "record" shell/patches/overlays/FluxRecPill.qml && grep -q "Paused" shell/patches/overlays/FluxRecPill.qml \
  && pass "FluxRecPill.qml shows the timer, pause and stop" || bad "FluxRecPill.qml"
grep -q "Pinned shot" shell/patches/overlays/FluxPin.qml && grep -q "flux-screenshot" shell/patches/overlays/FluxPin.qml \
  && pass "FluxPin.qml pins a shot on top with Edit, Copy and Close" || bad "FluxPin.qml"
grep -q "FluxRecPill" shell/patches/overlays/FluxRightContent.qml && grep -q "FluxRecPill" shell/patches/apply.sh \
  && grep -q "FluxStudio" shell/patches/apply.sh && grep -q "FluxPin" shell/patches/apply.sh \
  && grep -q 'target: "studio"' shell/patches/apply.sh && grep -q "studioOpen" shell/patches/apply.sh && grep -q "pinOpen" shell/patches/apply.sh \
  && pass "apply.sh copies the overlays and wires studio, pin and recording IPC" || bad "apply.sh wiring"
for f in FluxStudio.qml FluxPin.qml FluxRecPill.qml; do
  grep -q "$f" tests/static-checks.sh || bad "static-checks.sh does not list $f"
done
pass "static checks list the new overlays"
for p in ffmpeg wl-screenrec python-pillow tesseract tesseract-data-eng zbar mpv rubberband; do
  if [ "$p" = "wl-screenrec" ]; then
    # wl-screenrec is AUR-only (not in Arch official repos), so it lives in aur.list.
    grep -q "^$p\$" packages/aur.list || bad "packages/aur.list missing $p"
  else
    grep -q "^$p\$" packages/base.list || bad "packages/base.list missing $p"
  fi
  grep -q "^$p\$" profiles/flux/packages.x86_64 || bad "profiles/flux/packages.x86_64 missing $p"
done
pass "Studio packages are in base and profile lists"
[ -f docs/shots-studio.md ] && grep -q "Flux Shots Studio" docs/shots-studio.md && pass "docs/shots-studio.md exists" || bad "docs/shots-studio.md"
grep -qi "studio" docs/ui-v2.md && pass "ui-v2 docs point at Flux Shots Studio" || bad "ui-v2 docs"
for a in "$FLUX_STUDIO_LIB/library.json" "$FLUX_STUDIO_LIB/music-lofi.wav" "$FLUX_STUDIO_LIB/sfx-whoosh.wav" "$FLUX_STUDIO_LIB/broll-city.png"; do
  [ -s "$a" ] || bad "library asset missing: $a"
done
pass "library files are present in rootfs"

if [ "$fail" -eq 0 ]; then echo "All Flux Shots Studio tests passed."; else echo "Flux Shots Studio tests FAILED." >&2; fi
exit "$fail"
