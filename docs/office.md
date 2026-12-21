# Flux Office

Flux Office is Flux's own office app. It is in the base image. It has one launcher, one window and one process, with three modes:

- **Document** (`.docx`)
- **Spreadsheet** (`.xlsx`)
- **Slides** (`.pptx`)

Opening a file selects its mode. **New** makes a blank file in any mode. `flux office` opens the app, and `/usr/share/applications/flux-office.desktop` is the launcher. `/etc/xdg/mimeapps.list` and the new-user `mimeapps.list` open `.docx`, `.xlsx` and `.pptx` files with Flux Office.

Flux Office is built into Flux. The **schoolwork** group adds PDF, notes, maths and printer tools; it does not install or remove Flux Office. `sudo flux install-group schoolwork` restores the Flux Office launcher and file defaults if they are missing. `sudo flux remove-group schoolwork` leaves Flux Office in place.

OneDrive is unchanged. Flux Office edits local files. Use `flux onedrive setup` as before and open files inside the synced folder.

## Built on

Flux Office uses Qt6 Widgets and Gui only. It has no web view, no Electron and no embedded office suite. `QPainter` draws documents, sheets and slides.

| Part | What it uses |
|---|---|
| Files | `libzip` reads and writes the OOXML ZIP package. `libxml2` reads and writes XML with network access and DTDs off. Our code handles relationships, content types, models, formulas, layout and safety checks. |
| Document | Paragraphs, runs (bold, italic, underline, font size, colour), headings, simple lists, basic alignment, and tables. Pages are drawn with `QPainter`. |
| Spreadsheet | A cell grid with multiple sheets, basic number/text/bool values, styles kept from the original file, formulas and recalculation. |
| Slides | Text boxes, rectangles, ellipses and lines placed on a page. A real page is drawn with `QPainter`. A full-screen slideshow shows one slide at a time; tap or arrow keys move, Esc closes. |

## Editing

- **Document:** click a paragraph to select it, type to add text, Backspace to delete, Enter for a new paragraph, Ctrl+B for bold. Arrows move between paragraphs.
- **Spreadsheet:** select a cell and edit it in the grid or the formula bar. Enter commits. Formulas start with `=`. Sheet tabs are in the Sheet list.
- **Slides:** click a shape to select it, drag to move, double-click to change its text, Delete to remove it, `N` for a new text box, `B` for a new rectangle. Left/Right change slide. The **Start slideshow** button runs it full screen.

## File safety

Flux Office never rewrites an OOXML file in place. It writes a new ZIP to a temp file in the same folder, checks that it can read it back, flushes it, and renames it over the old file. On failure it removes the temp file and leaves the original untouched.

On open, Flux Office scans the file and gives one of three results:

1. **Editable:** only supported features are present.
2. **Read-only with warning:** the file opens and is shown, with a banner that names the limit. Save is disabled. The file is not changed.
3. **Cannot open:** an error is shown. Nothing is written.

Password-protected files, corrupt files, old `.doc`/`.xls`/`.ppt` files, macro-enabled files and non-standard OOXML are refused or stay read-only. Macros never run.

A file that cannot be opened stays untouched.

## Spreadsheet formulas

Supported functions:

- Math: SUM, SUMIF, SUMIFS, SUMPRODUCT, PRODUCT, ROUND, ROUNDUP, ROUNDDOWN, INT, ABS, MOD, POWER, SQRT, MIN, MAX, AVERAGE, AVERAGEIF.
- Count: COUNT, COUNTA, COUNTBLANK, COUNTIF, COUNTIFS.
- Logic: IF, AND, OR, NOT, IFERROR, IFNA, TRUE, FALSE, IFS.
- Text: CONCAT, CONCATENATE, TEXTJOIN, LEFT, RIGHT, MID, LEN, LOWER, UPPER, TRIM, FIND, SEARCH, SUBSTITUTE, REPLACE, TEXT, VALUE, EXACT.
- Lookup: VLOOKUP, HLOOKUP, INDEX, MATCH, XLOOKUP, CHOOSE, ROW, COLUMN, ROWS, COLUMNS.
- Date/time: TODAY, NOW, DATE, YEAR, MONTH, DAY, WEEKDAY, EDATE, EOMONTH, DAYS, HOUR, MINUTE, SECOND.
- Info: ISBLANK, ISNUMBER, ISTEXT, ISERROR, NA.
- Stats: MEDIAN, STDEV.S, STDEV.P, VAR.S, VAR.P, LARGE, SMALL, RANK.EQ.
- Finance: PMT, FV, PV, NPV.

Formulas use Excel syntax: values, quoted strings, numbers, arithmetic, comparisons, `&`, brackets, ranges such as `A1:B5`, absolute/relative references, and `Sheet!A1`.

When a file uses a function or formula Flux Office does not know, Flux Office does not write `#NAME?`. It keeps the original formula XML and cached value byte for byte, marks the cell **not recalculated**, and blocks editing that cell. A new formula with an unknown function is refused. Any cell that depends on an unknown cell is not recalculated and keeps its cached value. Circular references show a warning and keep their cached value. External links and array/shared formulas are not evaluated; the original XML is kept.

## What it does not do

- Complex layouts: columns, floating objects, text boxes, section breaks, equations, footnotes and comments in documents.
- Tracked changes and comments.
- Animations, transitions, media and pictures in slides.
- Macros, VBA, ActiveX and embedded objects.
- Charts other than a basic set. Charts are not created or edited yet; a file with a chart is shown with a read-only warning.
- SmartArt, external data links and digital signatures in documents. Any edit invalidates a signature, so signed files stay read-only.
- Formatting editing beyond basic document text. Spreadsheet styles are kept from the file but are not changed in the app.
- Real Microsoft Office layout fidelity for very complex files. Check important files in Word, Excel or PowerPoint before you rely on the layout.

A file outside these limits opens with a warning, or is refused. Flux Office does not silently drop content. A file it cannot open stays untouched.

## RAM and start targets

One process, no helper processes. Spreadsheet loads the used range only. Document painting lays out pages on demand. Slides paint one slide at a time.

| State | Target memory (RSS) |
|---|---|
| Empty document open | 40 MiB or less |
| Typical document, sheet or 10-slide deck | 80 MiB or less |
| 10 slides with a few small images (when image support is added; image slides currently open read-only) | 120 MiB or less |
| Cold start / warm start | 2.5 s / 1 s or less |

**These are targets, not measured results.** Measure with `/usr/bin/time -v`, `/proc/<pid>/status` (`VmRSS`), and `tests/measure-app-ram.sh`. Large images or huge sheets can exceed the target.

## Build and tests

`tools/build-aur.sh` copies `office/` and builds the local package `flux-office`, in the same way as `browser/`. Dependencies: `qt6-base`, `libzip`, `libxml2`; build tools `cmake`, `ninja`, `pkgconf`.

Checks that run on a non-Linux host:

```bash
bash tests/test-office.sh
python tests/check-ooxml.py
bash tests/static-checks.sh
python tests/check-packages.py
```

The C++ build, `ctest`, formula engine, layout and slideshow have **not** been compiled or run on the Windows host that wrote this code. They need the Linux Qt build. On Linux, `ctest` in `office/build` runs unit tests for formulas, unknown-function safety, DOCX/XLSX/PPTX round trips and corrupt-file refusal. Real files must also be opened in Microsoft Office on Windows.

## Sandbox and AI context

Flux Office starts through `/usr/local/bin/flux-office-sandbox` (bubblewrap): no network, private `/tmp`, read-only system files, writable home for opening and saving. A limitation: Office still reaches files in your home; parsing runs in this sandbox rather than a separate no-home worker. When active, Office writes opt-in AI panel context with the file path, mode, read-only state, warnings and a text excerpt (up to 16 KiB).
