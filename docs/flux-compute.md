# Flux Compute: iPad work for the PC (v1.0.0)

Flux Compute is the batch-work part of Flux Link. The PC runs a small local
service. The iPads open a page in Safari, pair once, and then pull small
tasks over WebSocket, run them in Web Workers (WASM where useful) and send
results back. The PC also works on the same job with its own CPU at the same
time. Everything is plain files and one Python script; there are no extra
packages and no cloud accounts.

It is a separate service on TCP port **8780** (`FLUX_COMPUTE_PORT` changes
it), so Flux Link's own service on 8765 is not touched. Pairing uses the same
6-digit code and the same state file as Flux Link
(`~/.local/state/flux/link/state.json`, `FLUX_LINK_STATE` overrides).

## Quick start

On the PC (Flux OS, or Windows with Python 3.11+):

```bash
flux compute serve                  # start the service (alias of flux-compute serve)
flux compute pair iPad1             # make a 6-digit code and the worker URL
flux compute status                 # devices, queue, jobs and speed test
flux compute run hash ./files --out hashes.json
flux compute run csv-parse big.csv --filter dept=eng --select name,score --out out.json
flux compute bench                  # measured SHA-256 speed test: host alone vs with iPads
```

On Windows run the same commands as `python flux-compute serve` (and so on).
Keep the `flux-compute` script, `jobops.py`, `scheduler.py`, `model.json` and
the `web/` folder with `wasm/` in the same `share/flux/compute` layout, or set
`FLUX_COMPUTE_HOME` to that folder. Image chunks on the host need Pillow
(`pip install pillow`); Flux already has it. Without Pillow the PC simply
leaves image chunks to the iPads.

On each iPad:

1. Open the worker page in Safari: `http://<pc-ip>:8780/compute/worker?code=123456`
   from `flux compute pair`, or scan the QR code on the host page and press
   **Pair**. The code works once and expires after 10 minutes.
2. Keep the page open in the foreground. Plug the iPad in.
3. That is all. When no job is running it sits on "Waiting for tasks".

On the PC open the host page: `http://<pc-ip>:8780/compute`. Controls (pair a
device, submit a job, Start/Pause) only work from the PC itself
(`http://127.0.0.1:8780/compute`). Other devices on the Wi-Fi can open the
page and see progress read-only; `/compute/api/status` is read-only public,
all job, control, pair-code and result/download calls need the PC itself.

## Commands

```
flux compute serve [--port N] [--host ADDR] [--host-workers N]
                   [--lease-timeout S] [--heartbeat-timeout S]
flux compute pair [NAME] [--port N]         make a one-time 6-digit code
flux compute status [--url URL]
flux compute run TYPE INPUT... [options] [--out FILE_OR_DIR] [--no-wait]
flux compute bench [--size MB] [--chunk-size BYTES] [--url URL]
flux compute --version                       prints 1.0.0
```

`serve` defaults: port 8780, host `0.0.0.0`, host workers = half the logical
CPUs (1 to 8). `--host-workers 0` means devices only: the PC runs no chunks.
`FLUX_COMPUTE_URL` points the CLI at another PC (default
`http://127.0.0.1:8780`). State and finished jobs live in
`~/.local/state/flux/compute` (`FLUX_COMPUTE_STATE` overrides).

### Job types and options

| Type | What it does | Default chunk | Options | Result |
| --- | --- | --- | --- | --- |
| `hash` | SHA-256 of files and/or strings | 8 MiB | `--text VALUE` (repeatable), `--chunk-size` | `files[]` with `sha256`; multi-chunk files have `sha256_parts[]` and `sha256_combined` (hash of the concatenated chunk digests); `texts[]` |
| `csv-parse` | Parse a CSV (first row is the header), filter, transform, pick columns | 2 MiB of rows | `--filter col=value`, `--transform col=upper\|lower\|trim`, `--select a,b`, `--chunk-size` | `rows[]`, `count` |
| `json-parse` | Parse a `.json` array or a `.jsonl` file (one value per line), same filter/transform/select | 2 MiB | `--filter`, `--transform`, `--select`, `--chunk-size` | `items[]`, `count` |
| `text` | `--op wordcount`: word totals and per-word counts. `--op dedupe`: unique lines, first-seen order. `--op regex`: all matches. `--op diff A B`: line diff of two files | 2 MiB | `--op`, `--pattern`, `--ignore-case`, `--chunk-size` | `words`/`unique`/`counts`, `lines`/`count`, `matches`/`count`, or `diff`/`added`/`removed`/`identical` |
| `image` | Resize photos and convert to JPEG, PNG or WebP | one file per task | `--width N` (default 1280), `--height N`, `--format jpeg\|png\|webp`, `--quality 0.1..1.0` | output files in `--out` (folder), plus `result.json` with widths, heights, formats and sizes |
| `gzip` | Compress one file to `.gz` (WASM on iPads) | 1 MiB | `--chunk-size` (max 2 MiB) | `.gz` file, `bytes_in`, `bytes_out`, `ratio` |
| `deflate` | Compress one file to a zlib stream `.zlib` (WASM on iPads) | 1 MiB | `--chunk-size` (max 2 MiB) | `.zlib` file, `bytes_in`, `bytes_out`, `ratio` |
| `ai` | Tiny sentiment classifier: positive or negative for each text | 100 texts | `--text VALUE` or a file with one text per line, `--chunk-size N` (texts) | `items[]` with `label`, `score`, `prob`; model name and version |

`run` options: `--out FILE` saves the JSON result (for `image` or several
output files, `--out` is a folder); `--host-only` runs a measured host-only
baseline job; `--no-wait` prints the job id and returns; `--chunk-size N`
overrides the chunk size in bytes (texts for `ai`).

Examples:

```bash
flux compute run hash ./files --out hashes.json
flux compute run hash --text "hello" --text "world"
flux compute run csv-parse big.csv --filter dept=eng --transform name=upper --select name,score --out out.json
flux compute run json-parse data.jsonl --filter type=error --out errors.json
flux compute run text words.txt --op wordcount --out counts.json
flux compute run text words.txt --op dedupe --out unique.json
flux compute run text words.txt --op regex --pattern "[A-Z][a-z]+" --out matches.json
flux compute run text old.txt new.txt --op diff --out diff.json
flux compute run image photos/ --width 1600 --format webp --quality 0.8 --out small/
flux compute run gzip backup.sql --chunk-size 1048576 --out backup.sql.gz
flux compute run deflate data.bin --out data.bin.zlib
flux compute run ai reviews.txt --out labels.json
flux compute run hash big.bin --host-only --out baseline.json
```

## Chunks

Jobs are split into small independent chunks so a slow iPad stays useful and
a lost chunk costs little. Chunk targets are about 1 to 5 seconds of work on
an iPad 5: the defaults above suit typical files; lower `--chunk-size` for
slow chunks (for example text regex or image files) and raise it for very
fast ones. Compression chunks are capped at 2 MiB (the WASM input buffer).
CSV, JSON, text and diff chunk on row/line/element boundaries so nothing is
cut in the middle of a record. Image jobs use one task per file.

## Scheduling and reliability

- Chunks wait in a queue. An idle connected iPad gets one chunk at a time.
  The PC's host workers claim chunks of the same job in parallel, so both
  sides work together.
- A chunk sent to an iPad has a 20 second lease. The page sends a heartbeat
  every 3 seconds; 15 seconds without one marks the device offline.
- **Disconnect, tab hidden, screen lock, pause, reconnect or expired lease:**
  the chunk goes straight back to the queue and is offered to another
  worker (or host CPU). It counts as a retry but not as a failure.
- **Failure on a device** (worker error): retry with backoff 0.5 s, 1 s,
  2 s, ... up to 8 s. After 3 attempts the chunk is left to the host CPU
  when host workers are on; with `--host-workers 0` the job fails with the
  error shown. A failed host chunk fails the job.
- **Duplicate results** (the same chunk sent twice) are ignored and counted
  in "duplicate results ignored". Results for a chunk that was requeued or
  belongs to another worker are ignored as stale.
- **Only connected devices get chunks.** Paused host (`Pause` on the page or
  `POST /compute/api/control {"action":"pause"}`) stops both device and host
  dispatch until `Start`.
- **Results** are merged in chunk order on the host and stored under
  `~/.local/state/flux/compute/jobs/<id>/`: `result.json`, `out/` with
  output files and `download.zip` (result JSON + files). The host page has
  buttons for both; the CLI downloads and unpacks them for `--out`.

## Speed comparison

Every job shows its comparison on the host page, in `flux compute status`,
at the end of `flux compute run`, and in the API:

- `with_devices_seconds`: real wall time from start to finish, not counting
  time spent paused.
- `host_alone_seconds`: estimate for the same job if only the PC did it,
  using the measured host speed on this job: total work / (host rate per
  worker x host workers). It is shown as `n/a` when the PC did no chunk of
  that job.
- With `--host-only` the job is a real measured baseline: both numbers are
  the same measured time and `host_only` is true.

`flux compute bench` does a measured comparison: first a SHA-256 hash job
with the PC alone (`--host-only`), then the same job with the connected
iPads. It stores the result for the host page's Speed comparison card.

## Web pages

Host page (`/compute`): connected and offline iPads with status, work done,
speed, tasks done, last seen; queue and job list with progress bars; Start /
Pause; pairing code, worker URL and QR code (uses `qrencode` when installed,
otherwise shows a plain note and the link); Submit form with drag and drop
(files or folders) for every job type; speed comparison and bench results;
result and zip download buttons. Read-only when opened from another device.

Worker page (`/compute/worker`): pairs with the code (prefilled from
`?code=...&name=...`), stores the pairing token and the AI model in
`localStorage`, connects over WebSocket, runs tasks in a dedicated Web
Worker (`/compute/task-worker.js`), shows tasks done, work done, speed, last
task time and recent work. It asks for a screen wake lock where the browser
supports it and always shows the plain note: keep this page open, keep the
screen on and the iPad plugged in. If the tab is hidden or the screen locks
it sends `paused`, stops pulling tasks, cancels the running chunk (the host
requeues it), and reconnects/resumes when visible again. `Forget` removes the
stored pairing. `?no_offscreen=1` forces the image fallback path (for
testing).

## iPadOS 16 Safari: what works and what does not

Tested in Chromium at an iPad-like viewport (768x1024, touch, iPad Safari
user agent), not on a real iPad. Expected on iPadOS 16 Safari:

- **Works:** page over plain HTTP on the LAN, WebSocket, Web Workers,
  WebAssembly (`deflate.wasm` 14 KB, `infer.wasm` 2 KB), Canvas 2D, WebGL 1,
  `localStorage`, `visibilitychange`, `WebSocket` reconnect.
- **SHA-256 without Web Crypto:** `crypto.subtle` needs HTTPS/localhost, so
  over `http://<pc-ip>` it is unavailable. The worker uses a pure-JS SHA-256
  instead. WASM compression and the classifier do not need Web Crypto.
- **Image resize:** uses `OffscreenCanvas` + `createImageBitmap` inside the
  worker on iPadOS 16.4 and later. On iPadOS 16.0 to 16.3 those do not exist,
  so the worker page draws on a normal canvas on the main thread instead
  (automatic fallback; the rest of the job types still use Web Workers).
- **WebP output:** the page asks the browser for WebP; if the browser cannot
  encode WebP it saves PNG instead and the result says `png`. Chromium
  encodes WebP. Safari's WebP canvas encoding was not tested here.
- **Screen wake lock:** requested with `navigator.wakeLock.request('screen')`
  where Safari offers it (Safari 16.4+ in some modes). Where it is missing
  or refused the page says so and asks Matt to keep the screen on by hand.
- **WebGPU:** not available on iPadOS 16, so it is not used.
- **AI:** only the tiny built-in sentiment classifier (`flux-sentiment-tiny`
  v1.0.0, 2048 hashed word features, WASM dot product with a JS fallback).
  The 15 KB model is downloaded once and cached in `localStorage`, keyed by
  its SHA-256. An LLM summariser is **not** included: it is too big for an
  iPad 5 (2 GB RAM, no WebGPU) and could not be tested well. Classification
  is the AI job that fits.
- **Hidden tab / locked screen:** Safari pauses JavaScript in the background.
  The page sends `paused` as soon as `visibilitychange` fires; if Safari
  freezes it before that, the host notices the missing heartbeat after 15
  seconds, marks it offline and requeues the chunk. Resume happens when the
  page becomes visible; if the socket dropped, the page reconnects by itself.

## Limits and safety

- Pairing: 6-digit one-time code, 10 minute expiry, at most 10 wrong tries
  per minute per address (HTTP 429 after that). Pair tokens are 32 hex
  characters; the state file also keeps Flux Link's hashed `pair_keys`.
- The worker page and WebSocket use plain HTTP/WS on the LAN; tokens are not
  encrypted in transit. Use it on your own Wi-Fi, like Flux Link.
- Keep the worker page open in Safari. Private browsing may clear the stored
  pairing and model when the tab closes.
- File uploads are capped at 1 GiB per file; image sizes at 8192 px;
  regex patterns at 500 characters; compression chunks at 2 MiB. The last 50
  finished jobs are kept in the state file for the job list.
- Nothing is sent to the internet. The only network peers are the PC and the
  paired devices on the LAN.

## Files in the repository

- `rootfs/usr/local/bin/flux-compute` - HTTP + WebSocket server, host CPU
  pool, CLI (`serve`, `pair`, `status`, `run`, `bench`, `version`).
- `rootfs/usr/share/flux/compute/scheduler.py` - queue, leases, retries,
  reassignment, dedupe, stats and comparison.
- `rootfs/usr/share/flux/compute/jobops.py` - job planning, host task code
  and result merging for every job type.
- `rootfs/usr/share/flux/compute/web/host.html` - host dashboard.
- `rootfs/usr/share/flux/compute/web/worker.html`, `task-worker.js`,
  `jobs.js` - iPad worker page, Web Worker and task implementations.
- `rootfs/usr/share/flux/compute/web/deflate.wasm`, `infer.wasm` - WASM
  binaries; C sources in `rootfs/usr/share/flux/compute/wasm/`.
- `rootfs/usr/share/flux/compute/model.json` - tiny classifier weights.
- `tools/build-compute-wasm.sh` - rebuilds the WASM with Zig (`ziglang`).
- `tools/train-compute-model.py` - retrains the classifier (stdlib only).
- `tests/test-flux-compute.py` - scheduler, job types, pairing and live
  HTTP/WebSocket tests.
- `tests/test-flux-compute-browser.js` - optional Chromium test of the worker
  page at an iPad viewport and the host page (needs Playwright).

## Tests

```bash
python tests/test-flux-compute.py
# optional browser test (needs Playwright + Chromium):
npm i playwright && npx playwright install chromium
NODE_PATH=$PWD/node_modules node tests/test-flux-compute-browser.js
```

`tests/test-flux-compute.py` covers: chunk planning, dispatch to several
workers in parallel, retry backoff (0.5 s, 1 s, cap, host fallback after
3 attempts), reassignment on disconnect / pause / reconnect / lease timeout /
heartbeat timeout, duplicate and stale results ignored, pause excludes paused
time, host comparison estimates and host-only baseline, every job type
(hash, csv-parse, json-parse, text wordcount/dedupe/regex/diff, image with
Pillow, gzip, deflate, ai), pairing (code, one use, expiry, wrong code,
token check, sharing state with Flux Link in both directions and flux-link's
own `/pair` endpoint), and a live server: pages and assets, pairing over
HTTP, bad-token WebSocket rejection, mixed PC + iPad job, duplicate results,
retry, results and zip download, bench, Pause/Start, LAN read-only guards
and pair rate limiting. The device-only run checks worker pause, resume and
disconnect mid-chunk with reconnect.

`tests/test-flux-compute-browser.js` runs headless Chromium at 768x1024 with
touch and an iPad Safari 16.7 user agent: pair flow, every job type through
the page's Web Worker (including WASM gzip/deflate and the WASM classifier,
model cached across reload), OffscreenCanvas image resize and WebP, the
`?no_offscreen=1` main-thread fallback, hidden-tab pause / resume, stored
pairing reconnect, the host page (devices, jobs, Pause/Start, pairing code,
drag-and-drop submit) and a combined bench run after the server restarts
with host CPU workers.

**Not tested on real hardware:** no real iPad, iPhone or Safari was used.
Safari quirks (wake lock availability, WebP encoding, OffscreenCanvas
version differences, how quickly Safari freezes a hidden page, real A9
speed and thermals) and a real Windows PC run are untested. Treat the
iPadOS notes above as expectations from documented browser support, not
measurements.

## Try it with one iPad first

1. On the PC (Flux): `flux compute serve`, or on Windows:
   `python flux-compute serve`. Note the LAN address it prints.
2. On the PC: `flux compute pair iPad1`. A code and URL appear; the host page
   at `http://127.0.0.1:8780/compute` also shows the QR code when
   `qrencode` is installed.
3. On one iPad: open `http://<pc-ip>:8780/compute/worker`, type the 6-digit
   code (and a name), press **Pair**. Keep Safari in the foreground and the
   iPad plugged in. The page should show Connected and "Waiting for tasks".
4. On the host page the iPad appears as Idle. Drop a few files and choose
   `hash`, or run `flux compute run hash ./files` on the PC.
5. Watch the host page: the iPad and the PC both finish chunks. When the job
   is done, open the result or download the zip.
6. Run `flux compute bench` (or use the Bench button on the host page) to
   see measured host-alone vs with-iPad times. Add the other iPads the same
   way when the first one works.
