#!/usr/bin/env python3
"""Check a Calamares 3.4 branding folder before it goes into the ISO.

Calamares 3.4.2 reads branding.desc with yaml-cpp. A missing top-level
`slideshow` key (or a bad slideshow file, image or componentName) makes
calamares stop at once with "FATAL in .../branding.desc". This script
checks what Calamares 3.4.2 checks (src/libcalamaresui/Branding.cpp),
plus the key names its strings, images and style maps read, so a broken
branding folder fails in CI and in the ISO build instead of on the live USB.

Uses only the Python standard library: PyYAML is used when present, with
a small YAML reader for the subset branding.desc uses.

Usage: python3 tests/check-branding.py installer/calamares/branding/flux
"""

import os
import re
import sys
from pathlib import Path

# Keys read by Calamares 3.4.2 (Branding.cpp / Branding.h).
STRING_KEYS = (
    "productName",
    "shortProductName",
    "version",
    "shortVersion",
    "versionedName",
    "shortVersionedName",
    "bootloaderEntryName",
    "productUrl",
    "supportUrl",
    "knownIssuesUrl",
    "releaseNotesUrl",
    "donateUrl",
)
# donateUrl is optional: an empty value just hides the Donate button.
REQUIRED_STRING_KEYS = tuple(k for k in STRING_KEYS if k != "donateUrl")
IMAGE_KEYS = ("productBanner", "productIcon", "productLogo", "productWallpaper", "productWelcome")
REQUIRED_IMAGE_KEYS = ("productIcon", "productLogo", "productWelcome")
# validateStyleEntries() in Branding.cpp accepts only these names.
STYLE_KEYS = ("SidebarBackground", "SidebarBackgroundCurrent", "SidebarText", "SidebarTextCurrent")
TOP_KEYS = {
    "componentName",
    "welcomeStyleCalamares",
    "welcomeExpandingLogo",
    "windowExpanding",
    "windowSize",
    "windowPlacement",
    "sidebar",
    "navigation",
    "strings",
    "images",
    "style",
    "slideshow",
    "slideshowAPI",
    "uploadServer",
}
PANEL_FLAVORS = {"widget", "none", "hidden", "qml"}
PANEL_SIDES = {"left", "right", "top", "bottom"}
WINDOW_EXPANSION = {"normal", "fullscreen", "noexpand"}
WINDOW_PLACEMENT = {"free", "center"}


def _strip_comment(line):
    out = []
    quote = ""
    for ch in line:
        if quote:
            out.append(ch)
            if ch == quote:
                quote = ""
        elif ch in "\"'":
            quote = ch
            out.append(ch)
        elif ch == "#":
            break
        else:
            out.append(ch)
    return "".join(out).rstrip()


def _scalar(text):
    text = text.strip()
    if len(text) >= 2 and text[0] == text[-1] and text[0] in "\"'":
        return text[1:-1]
    if text.startswith("[") and text.endswith("]"):
        inner = text[1:-1].strip()
        return [] if not inner else [_scalar(part) for part in inner.split(",")]
    if text in ("true", "false"):
        return text == "true"
    if re.fullmatch(r"-?\d+", text):
        return int(text)
    return text


def _parse_block(lines, i, indent):
    if lines[i][1].startswith("- "):
        items = []
        while i < len(lines) and lines[i][0] == indent and lines[i][1].startswith("- "):
            items.append(_scalar(lines[i][1][2:]))
            i += 1
        return items, i
    result = {}
    while i < len(lines) and lines[i][0] == indent:
        key, sep, rest = lines[i][1].partition(":")
        if not sep:
            raise ValueError(f"line {lines[i][2]}: expected 'key: value'")
        key = key.strip().strip("\"'")
        rest = rest.strip()
        i += 1
        if rest:
            result[key] = _scalar(rest)
        elif i < len(lines) and lines[i][0] > indent:
            result[key], i = _parse_block(lines, i, lines[i][0])
        else:
            result[key] = None
    return result, i


def parse_branding(text):
    if not os.environ.get("FLUX_CHECK_BRANDING_STDLIB"):
        try:
            import yaml  # type: ignore

            return yaml.safe_load(text)
        except ImportError:
            pass
    lines = []
    for number, raw in enumerate(text.splitlines(), 1):
        if raw.startswith("\t"):
            raise ValueError(f"line {number}: tab indentation")
        line = _strip_comment(raw)
        if not line.strip() or line.strip() == "---":
            continue
        lines.append((len(line) - len(line.lstrip(" ")), line.strip(), number))
    if not lines:
        return None
    value, end = _parse_block(lines, 0, lines[0][0])
    if end != len(lines):
        raise ValueError(f"line {lines[end][2]}: bad indentation")
    return value


def _text(value):
    if value is None:
        return ""
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value).strip()


def check_qml_syntax(text):
    """Return a problem string, or None when comments and strings are closed
    and {}, () and [] are balanced outside them."""
    stack = []
    pairs = {")": "(", "]": "[", "}": "{"}
    i = 0
    line = 1
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "\n":
            line += 1
            i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            if j < 0:
                return f"unterminated block comment at line {line}"
            line += text.count("\n", i, j)
            i = j + 2
            continue
        if ch in "\"'":
            quote = ch
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == "\n":
                    return f"unterminated string at line {line}"
                if text[i] == quote:
                    i += 1
                    break
                i += 1
            continue
        if ch in "({[":
            stack.append((ch, line))
        elif ch in ")}]":
            if not stack or stack[-1][0] != pairs[ch]:
                return f"unmatched {ch!r} at line {line}"
            stack.pop()
        i += 1
    if stack:
        ch, start = stack[-1]
        return f"unclosed {ch!r} from line {start}"
    return None


def check(folder):
    errors = []

    def fail(msg):
        errors.append(msg)

    folder = Path(folder)
    summary = {}
    desc = folder / "branding.desc"
    if not desc.is_file():
        fail(f"{desc}: file not found")
        return errors, summary
    text = desc.read_text(encoding="utf-8")
    if not text.startswith("---"):
        fail("branding.desc: must start with a '---' line")
    try:
        data = parse_branding(text)
    except Exception as exc:  # PyYAML or the small reader
        fail(f"branding.desc: cannot parse YAML: {exc}")
        return errors, summary
    if not isinstance(data, dict):
        fail("branding.desc: top level must be a map")
        return errors, summary

    # Top-level keys. Typos here are ignored by Calamares, so catch them here.
    for key in sorted(data):
        if key == "window":
            fail("branding.desc: top-level 'window' is not a Calamares 3.4 key; use top-level 'sidebar: widget'")
        elif key not in TOP_KEYS:
            fail(f"branding.desc: unknown top-level key {key!r}; Calamares 3.4 does not read it")

    component = _text(data.get("componentName"))
    if not component:
        fail("branding.desc: missing 'componentName' (Calamares stops without it)")
    elif component != folder.name:
        fail(
            f"branding.desc: componentName {component!r} must match the folder name "
            f"{folder.name!r} (Calamares stops otherwise)"
        )

    # strings (loadStrings() bails when this is not a map).
    strings = data.get("strings")
    if not isinstance(strings, dict):
        fail("branding.desc: 'strings' map is missing (Calamares stops without it)")
        strings = {}
    else:
        for key in sorted(strings):
            if key not in STRING_KEYS:
                hint = " (it belongs at the top level, not under strings)" if key == "slideshow" else ""
                fail(f"branding.desc: unknown key {key!r} under strings{hint}")
        for key in REQUIRED_STRING_KEYS:
            if key not in strings:
                fail(f"branding.desc: missing strings.{key}")
            elif not _text(strings[key]):
                fail(f"branding.desc: strings.{key} is empty")

    # images: every file Calamares is told about must exist, or it bails.
    images = data.get("images")
    if not isinstance(images, dict):
        fail("branding.desc: 'images' map is missing (Calamares stops without it)")
        images = {}
    else:
        for key in sorted(images):
            if key not in IMAGE_KEYS:
                fail(
                    f"branding.desc: unknown image key {key!r}; Calamares 3.4 reads only "
                    f"{', '.join(IMAGE_KEYS)}"
                )
                continue
            name = _text(images[key])
            path = folder / name if name else None
            if not name or not path.is_file() or path.stat().st_size == 0:
                fail(
                    f"branding.desc: images.{key} file {name!r} is missing or empty "
                    "(Calamares stops when an image file is missing)"
                )
        for key in REQUIRED_IMAGE_KEYS:
            if key not in images:
                fail(f"branding.desc: missing images.{key}")

    # style (loadStrings() bails when this is not a map; unknown keys warn).
    style = data.get("style")
    if not isinstance(style, dict):
        fail("branding.desc: 'style' map is missing (Calamares stops without it)")
    else:
        for key in sorted(style):
            if key not in STYLE_KEYS:
                fail(
                    f"branding.desc: unknown style key {key!r}; Calamares 3.4 accepts only "
                    f"{', '.join(STYLE_KEYS)}"
                )
        for key in STYLE_KEYS:
            if key not in style:
                fail(f"branding.desc: missing style.{key}")

    # Optional window and panel settings: validate the values Calamares reads.
    for key, allowed in (("windowExpanding", WINDOW_EXPANSION), ("windowPlacement", WINDOW_PLACEMENT)):
        if key in data and _text(data[key]).lower() not in allowed:
            fail(f"branding.desc: {key} must be one of {', '.join(sorted(allowed))}")
    for key in ("sidebar", "navigation"):
        if key in data:
            parts = [p.strip().lower() for p in _text(data[key]).split(",") if p.strip()]
            if (
                not parts
                or len(parts) > 2
                or not set(parts) <= (PANEL_FLAVORS | PANEL_SIDES)
                or not (set(parts) & PANEL_FLAVORS)
            ):
                fail(f"branding.desc: {key} must be widget|none|qml with an optional ,left|,right|,top|,bottom")
    if "windowSize" in data and not re.fullmatch(r"\d+(px|em)\s*,\s*\d+(px|em)", _text(data["windowSize"])):
        fail("branding.desc: windowSize must look like '800px,520px'")

    # slideshow: get(doc, "slideshow") is the key Calamares 3.4 bails on.
    if "slideshow" not in data:
        hint = ""
        if isinstance(strings, dict) and "slideshow" in strings:
            hint = " (found under strings; move it to the top level)"
        fail("branding.desc: missing top-level 'slideshow' key (Calamares 3.4 stops with 'key not found: slideshow')" + hint)
    else:
        slideshow = data["slideshow"]
        api = data.get("slideshowAPI")
        if isinstance(slideshow, list):
            if not slideshow:
                fail("branding.desc: slideshow list is empty")
            for name in slideshow:
                if not (folder / _text(name)).is_file():
                    fail(f"branding.desc: slideshow image {name!r} is missing (Calamares stops)")
            summary["slideshow"] = f"{len(slideshow)} images"
        elif isinstance(slideshow, str):
            if not slideshow.lower().endswith(".qml"):
                fail(f"branding.desc: slideshow {slideshow!r} is not a .qml file (Calamares stops)")
            else:
                qml = folder / slideshow
                if not qml.is_file():
                    fail(f"branding.desc: slideshow file {slideshow!r} is missing (Calamares stops)")
                else:
                    qtext = qml.read_text(encoding="utf-8")
                    problem = check_qml_syntax(qtext)
                    if problem:
                        fail(f"{slideshow}: {problem}")
                    if "import calamares.slideshow" not in qtext:
                        fail(f"{slideshow}: missing 'import calamares.slideshow 1.0'")
                    if not re.search(r"\bPresentation\s*\{", qtext):
                        fail(f"{slideshow}: no Presentation root object")
                    slides = len(re.findall(r"\bSlide\s*\{", qtext))
                    if slides == 0:
                        fail(f"{slideshow}: no Slide objects")
                    if api == 2:
                        for fn in ("onActivate", "onLeave"):
                            if not re.search(r"\bfunction\s+%s\s*\(" % fn, qtext):
                                fail(f"{slideshow}: slideshowAPI 2 needs function {fn}()")
                    for src in re.findall(r'\bsource\s*:\s*"([^"]+)"', qtext):
                        if "://" in src or src.startswith(("qrc:", "data:")):
                            continue
                        if not (qml.parent / src).is_file():
                            fail(f"{slideshow}: image source {src!r} does not exist next to the QML file")
                    summary["slideshow"] = f"{slideshow} ({slides} slides, API {api})"
            if api is None:
                fail("branding.desc: missing top-level 'slideshowAPI' (use 1 or 2)")
            elif api not in (1, 2):
                fail(f"branding.desc: slideshowAPI must be 1 or 2, not {api!r}")
        else:
            fail("branding.desc: slideshow must be a .qml filename or a list of image files")

    summary["component"] = component
    return errors, summary


def main(argv):
    if len(argv) != 2:
        print("usage: check-branding.py <branding folder>", file=sys.stderr)
        return 2
    folder = Path(argv[1])
    errors, summary = check(folder)
    if errors:
        for err in errors:
            print(f"FAIL  {err}", file=sys.stderr)
        return 1
    print(
        f"branding check OK: {folder} (component {summary.get('component')}, "
        f"slideshow {summary.get('slideshow')})"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
