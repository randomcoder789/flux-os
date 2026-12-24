# Flux Shots and Flux Shots Studio

Flux Shots is the built-in screenshot tool and screen recorder. Flux Shots
Studio is the built-in offline video editor. Both use the same engine,
`/usr/local/bin/flux-studio`, and stay on this machine: no account, no cloud
upload and no watermark.

The 600 MiB idle memory target is unchanged. Studio only starts its window
when you open it, preview frames are drawn only while the window is visible,
and exports use the GPU encoder when ffmpeg lists one.

## A. Screenshot tool

`flux-screenshot` captures and edits screenshots. All shots go to
`~/Pictures/Flux Shots` with a dated name.

| Command | What it does |
| --- | --- |
| `flux-screenshot area` | drag a region and save it |
| `flux-screenshot full` | whole screen |
| `flux-screenshot window` | focused niri window |
| `flux-screenshot delayed N area\|full\|window` | count down N seconds, then capture |
| `flux-screenshot scroll [N]` | scrolling capture: N frames stitched into one tall PNG |
| `flux-screenshot editor [FILE]` | open the editor on FILE or the newest shot |
| `flux-screenshot pin [FILE]` | pin the shot on top of every window |
| `flux-screenshot pick` | colour picker: prints the hex and copies it |
| `flux-screenshot ruler` | drag to measure a region in pixels |
| `flux-screenshot ocr [FILE]` | copy text from an image (tesseract) |
| `flux-screenshot qr [FILE]` | read a QR code (zbarimg) |
| `flux-screenshot redact FILE X Y W H` | black out a rectangle, saves `-edited.png` |
| `flux-screenshot crop FILE X Y W H` | crop, saves `-edited.png` |
| `flux-screenshot resize FILE W H` | resize, saves `-edited.png` |
| `flux-screenshot watermark FILE [TEXT]` | watermark, saves `-edited.png` |
| `flux-screenshot share FILE [copy\|link\|mail\|ai\|folder]` | quick-share row |
| `flux-screenshot last` | print the newest shot path |
| `flux-screenshot copy [FILE]` | copy an image to the clipboard |
| `flux-screenshot ai [full\|area]` | screenshot and send it to Flux AI |

`FluxShotEditor.qml` draws the shot on a canvas with tools: Arrow, Box, Blur
(mosaic), Redact (solid block), Step numbers, Text, Spotlight and Crop. The
action bar has Undo, Copy, Save, Apply crop, Watermark, 1/2 Size, Pin, OCR,
QR, Pick, Ruler, Flux Link, Mail, Studio, Send to Flux AI and Close. OCR, QR,
Pick and Ruler results show in a result box. When you open a video from Shots,
it goes to Flux Shots Studio.

`FluxPin.qml` is the pinned shot window. It sits above other windows; Edit
opens the shot in the editor, Copy copies it and Close removes it.

### Limits

- Step numbers, text and shapes are drawn in the editor canvas. OCR needs
  `tesseract`, QR needs `zbar`; both are in the package list.
- Flux Link share copies a local `file://` URI to the clipboard. Flux Link
  is a device-to-device tool, so this does not upload the file.
- Pin opens a card in the shell overlay. It is not a separate floating
  window on the compositor layer.

## B. Screen recorder

```
flux-screenshot record start [full|area|window] [--mic] [--system] [--webcam] [--clicks] [--fps N]
flux-screenshot record pause | resume | stop | status
```

- `start` uses `wl-screenrec` when installed, else `wf-recorder`. It saves
  `~/Pictures/Flux Shots/Flux Recording <date>.mp4`.
- `--mic` and `--system` add the microphone and system audio (`--audio`).
- `--webcam` opens a small always-on-top `mpv` camera bubble when
  `/dev/video0` exists.
- `pause` and `resume` use SIGSTOP/SIGCONT, so the timer stops with the video.
- `stop` closes the recorder and imports the file into a new Studio project.
- State lives in `$XDG_CACHE_HOME/flux/recording.{pid,file,start,paused,opts}`
  so the top-bar timer pill can read it.

`FluxRecPill.qml` shows the recording timer in the top bar while active.
Left click pauses or resumes; right click stops. Timer bars can also list a
`rec` item in the bar layout.

### Limits

- Click highlight needs `flux-clickd`, which is not built yet. The `--clicks`
  flag is accepted and stored, but no highlight is drawn.
- The webcam bubble is a separate mpv window, not composited into the video.

## C. Flux Shots Studio (video editor)

Open it with `flux-screenshot studio [FILE]`, the Studio button in the shot
editor, or the taskbar. `FluxStudio.qml` is the window: projects and import
on the left, preview and timeline in the middle, Flux AI chat on the right and
an export sheet on top.

Import: MP4, MOV, WebM, MKV, MP3, WAV, PNG and JPG. Each project is a JSON
file under `~/.local/share/flux/studio/projects/<id>/project.json` (override
with `FLUX_STUDIO_DIR`). Every edit saves at once; undo and redo keep a
history.

### Project and timeline commands

```
flux-studio new [NAME] [--size 9:16|16:9|1:1|4:5] [--json]
flux-studio list [--json] | show PROJECT [--json] | remove PROJECT
flux-studio import PROJECT FILE... [--track v1|a1|o1|c1] [--start T]
flux-studio import-auto FILE
flux-studio split PROJECT CLIP AT
flux-studio trim PROJECT CLIP BEGIN END
flux-studio ripple PROJECT CLIP
flux-studio slip PROJECT CLIP DELTA
flux-studio slide PROJECT CLIP DELTA
flux-studio move PROJECT CLIP TRACK [--start T]
flux-studio speed PROJECT CLIP RATE
flux-studio freeze PROJECT CLIP AT DUR
flux-studio transition PROJECT CLIP KIND
flux-studio pip PROJECT CLIP [--x --y --w]
flux-studio grade PROJECT CLIP PRESET
flux-studio filter PROJECT CLIP NAME
flux-studio chroma PROJECT CLIP COLOUR
flux-studio stabilise PROJECT CLIP
flux-studio denoise PROJECT CLIP
flux-studio zoom PROJECT CLIP FACTOR [--at T] [--focus x,y]
flux-studio reframe PROJECT CLIP center|face SIZE
flux-studio erase PROJECT CLIP X Y W H
flux-studio text PROJECT "TEXT" [--start --dur --style title|hook|scene]
flux-studio undo PROJECT | redo PROJECT
```

Tracks are `v1` video, `o1` overlays, `a1` audio and `c1` captions. Clip
edits are frame-accurate (times in seconds to 0.001).

### Audio, music and beats

```
flux-studio library [QUERY] [--json]
flux-studio music PROJECT TRACK|auto|off [--gain G] [--no-duck]
flux-studio music-remove PROJECT [CLIP]
flux-studio sfx PROJECT NAME AT [--gain G]
flux-studio beats PROJECT
```

The library is in `/usr/share/flux/studio/` and is made by
`tools/make-studio-assets.py`: 7 music loops, 5 sound effects and 5 b-roll
clips, all synthesised offline and listed in `library.json` with id, name,
mood, tags, BPM, seconds, path and licence. Music ducks under the voice by
default.

### Captions and transcripts

```
flux-studio transcribe PROJECT [--file words.json|file.srt]
flux-studio captions-import PROJECT FILE.srt
flux-studio captions-export PROJECT FILE.srt
flux-studio captions-set PROJECT INDEX "TEXT"
flux-studio captions-style PROJECT bold|karaoke|boxed|subtitle|off
flux-studio translate PROJECT LANG
```

Local speech to text uses `whisper-cli` with the `small` model at `~/.local/share/flux/models/whisper/ggml-small.bin` (shared with `flux-dictate`), or `vosk-transcriber` as a fallback when installed. AI tools in Studio ask `flux-ai-pick` first (local, then OpenRouter, then Freebuff; see `docs/setup-ux.md` and `docs/ai.md`);
without one, import words or an SRT. `translate` needs Flux AI
(`flux-ai-client`).

### Flux AI edits and helpers

```
flux-studio detect-silence PROJECT
flux-studio ai-edit PROJECT "PROMPT..."
flux-studio chat PROJECT "MESSAGE..."
flux-studio second-opinion PROJECT [--image FILE]
flux-studio script PROJECT [--file FILE|--text TEXT]
flux-studio chapters PROJECT [--format text|youtube] [--out FILE]
flux-studio highlights PROJECT [--count N]
```

`ai-edit` reads the prompt and applies each edit it understands: cut silences
and pauses, remove fillers (um, uh), bad take removal, best take, jump cuts,
pacing, captions (bold, karaoke, boxed, subtitle), b-roll, punch-in zooms,
text hooks, aspect reframe (9:16, 1:1, 16:9, 4:5), lofi/other music with
ducking, SFX, and background music removal. Nothing is sent off the machine.
`chat` refines the project with the same rules and records the thread in the
project. `second-opinion` lists local checks on the cut; it uses Flux AI only
when `--image` is given and `flux-ai-client` is present.

### Proxy, preview and export

```
flux-studio frame PROJECT AT [--out FILE] [--run]
flux-studio proxy PROJECT MEDIA [--print]
flux-studio export PROJECT [--size 9:16,16:9,1:1,4:5] [--res 720p|1080p|4K]
             [--format mp4|h265|webm|gif] [--batch] [--thumbnails|--no-thumbnails]
             [--hw auto|none] [--out DIR] [--print|--run] [--share link|mail]
flux-studio formats | status | image ...
```

- Export formats: MP4 (H.264), H.265, WebM (VP9) and GIF (palette). Sizes:
  9:16, 16:9, 1:1 and 4:5. Resolutions: 720p, 1080p and 4K.
- Hardware encode is picked from `ffmpeg -encoders` (NVENC, QSV, VAAPI) and
  falls back to libx264/libx265. Set `FLUX_STUDIO_HW=none` to force software.
- `--batch` exports all four aspects; `--thumbnails` adds preview images.
- `proxy` builds a small H.264 proxy for large files.

### Image subcommands (used by the screenshot editor)

```
flux-studio image pick FILE X Y
flux-studio image sample FILE X Y W H
flux-studio image crop FILE X Y W H --out OUT
flux-studio image resize FILE --w W --h H --out OUT
flux-studio image redact FILE X Y W H [--colour #000000] --out OUT
flux-studio image watermark FILE [--text T] [--size N] --out OUT
flux-studio image stitch FILE... --out OUT
flux-studio image info FILE
```

PNG files are read and written with the Python standard library; Pillow is
used only for JPEG and other formats.

### Environment overrides

`FLUX_FFMPEG`, `FLUX_FFPROBE`, `FLUX_AI_CLIENT`, `FLUX_STUDIO_DIR`,
`FLUX_STUDIO_LIB`, `FLUX_STUDIO_HW`, `FLUX_STUDIO_BIN`.

### Limits

- Face-tracked reframe stores the reframe mode and keyframes. Real face
  detection is not built; the crop stays centred until a focus keyframe is
  set.
- Karaoke captions use the preset name and word timings; word-by-word
  highlight animation is not drawn in export yet.
- Chat refinement without `flux-ai-client` uses the local prompt rules only.
- Voice changer and noise gate are stored and applied in the export filter
  chain (highpass/afftdn/agate); rubberband pitch shift is not wired yet.
- Waveform view, stickers and memes are partial: text titles and shapes are
  in the export chain, a drawn waveform and sticker picker are not in the
  Studio window yet.
- These QML windows were not opened in quickshell here. Check them on the
  Surface after the next ISO build.
