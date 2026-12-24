# Flux app tools

All tools chosen in Matt's brief (2026-12-23) are implemented in five engine
helpers in `rootfs/usr/local/bin/`, and each app exposes them in its UI with
real buttons (no fake buttons):

| App | Helper | UI entry point |
| --- | --- | --- |
| Flux Red | `flux-red-tools` | Tools tab in the Red window |
| Flux Office | `flux-office-tools` | Flux Tools button and Presenter mode button |
| Flux Files | `flux-files-tools` | Flux Tools button, quick preview pane |
| Flux AI | `flux-ai-tools` | Settings -> AI tools tab, wheel recent chats + mic |
| Flux Link | `flux-link` (extended) | Settings -> Flux Link, CLI |

Every app also has an **Ask Flux AI** button that sends the tool result to the
shared model picker `flux-ai-pick` (local model first, then OpenRouter with
the keyring key, then Freebuff). No key is hardcoded or stored by these tools.

## Flux Red (white-hat only)

Every active scan first runs `scope check`. Targets must be in the scope
sheet (`scope add ASSET`), except loopback used by the practice lab. An
out-of-scope target stops with exit code 3 and a clear message.

Tools: scope sheet, domain profile, subdomain finder, port/service scan,
email breach check (no password is ever sent), Google dork builder, web health
check, form tester (read-only; safe strings are shown, not sent), CORS/API
checker, saved findings (status open/fixed/false alarm), password auditor
(never stored), offline hash checker, wordlist builder, passphrase maker,
account hygiene checklist, LAN inventory, packet capture, Wi-Fi audit, DNS
leak test, firewall watch, PDF report builder, VPN/Tor check and email header
reader.

## Flux Office

Templates gallery (real docx/xlsx), track changes and comments, offline style
coach, citations and bibliography, equation list, document compare, read
aloud, AI outline/rewrite/quiz/flashcards/report/speaker notes, presenter
mode, layout themes from the six Flux presets, PDF/images export, PDF edit
(merge, split, rotate, reorder, text via qpdf/poppler), fill and sign forms,
OCR (tesseract), reference panel, word count and reading time, mind map,
quick document search and share sheet (Flux Link, email or Flux Files).

## Flux Files

Quick preview pane, duplicate finder, large file finder, disk usage map
(HTML), smart folders, tags/colours/ratings, bulk rename with preview and
undo, batch convert and resize, path + checksum, undo for file actions, copy
queue with pause/resume and verification, archive manager (zip, 7z, tar,
multi-part zip), open terminal / Flux AI, and mobile view over Flux Link.

## Flux AI

Chat with attachments, screen-aware help from the private AI context, voice
in/out, web answers with sources, deep research mode, offline mode, model
picker with cost/speed text, command builder with confirmation and a
destructive-command refusal, virtual input control with panic, record and
repeat, plain-word scheduled jobs, app actions, image generator hook,
document/slides/spreadsheet creation, code helper with diff, terminal
assistant, tutor mode, quiz/flashcards with spaced review and sync,
meeting/class notes, side-by-side translation, viewable/deletable preference
memory, AI undo history and wheel recent chats + mic button.

## Flux Link

QR pairing, shared clipboard with last-10 history, shared inbox folder, send
from any app, open link on device, quick note, offline queue with
pause/resume/cancel, speed/verify, iPad second screen, view-only mirror,
opt-in remote control with confirm token and stop, presenter remote, drawing
pad/trackpad, keyboard sharing, notifications, SMS/call alerts, LAN-only
security summary, Wi-Fi Direct fallback, broadcast send (`send --all`),
`send-all`, and a browser web share page at `http://<pc>:8765/`.

## Tests and limits

`bash tests/test-app-tools.sh` covers the helpers and UI wiring. Network
checks in the test use loopback or a local stub server, and AI calls use a
fake `flux-ai-pick`. Real device behaviour (iOS app, packet capture, Wi-Fi
scan, packet-level features, GitHub OAuth with a real account) needs a real
machine test.
