"""Flux Compute job planning, host-side task code and result merging.

Pure Python (standard library). Pillow is used for image tasks when present
(Flux includes python-pillow; on Windows run `pip install pillow` to let the
PC help with image jobs). Every task op has a matching implementation in
web/jobs.js so a task can run on the host or on an iPad worker and merge the
same way. Keep the two files in step.
"""
from __future__ import annotations

import base64
import difflib
import hashlib
import io
import json
import re
import zlib
from pathlib import Path

VERSION = "1.0.0"

MIB = 1024 * 1024
CHUNK_DEFAULTS = {
    "hash": 8 * MIB,
    "csv-parse": 2 * MIB,
    "json-parse": 2 * MIB,
    "text": 2 * MIB,
    "gzip": 1 * MIB,
    "deflate": 1 * MIB,
    "ai": 100,          # texts per task
}
MAX_COMPRESS_INPUT = 2 * MIB  # deflate.wasm input buffer
BATCH_AI = 100

JOB_TYPES = ("hash", "csv-parse", "json-parse", "text", "image", "gzip", "deflate", "ai")
TEXT_OPS = ("wordcount", "dedupe", "regex", "diff")
IMAGE_FORMATS = ("jpeg", "png", "webp")

try:  # Pillow is in Flux and optional on Windows.
    from PIL import Image as _PILImage
    HOST_IMAGE_OK = True
except Exception:  # pragma: no cover - depends on the machine
    _PILImage = None
    HOST_IMAGE_OK = False
    HOST_IMAGE_REASON = "Pillow is not installed (pip install pillow)"


class JobError(Exception):
    """Bad job options or input; the HTTP API returns it as 400."""


def b64e(data: bytes) -> str:
    return base64.b64encode(data).decode("ascii")


def b64d(text: str) -> bytes:
    return base64.b64decode(text)


def host_ping() -> int:
    """Tiny task used to start the host process pool before the first job."""
    return 1


def host_op_available(job_type: str) -> bool:
    if job_type == "image":
        return HOST_IMAGE_OK
    return True


def host_unavailable_reason(job_type: str) -> str:
    if job_type == "image" and not HOST_IMAGE_OK:
        return HOST_IMAGE_REASON
    return ""


# ── Shared helpers (must match web/jobs.js) ─────────────────────────────────

def split_lines(text: str) -> list[str]:
    """Split text into lines the same way on host and worker."""
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    if text.endswith("\n"):
        text = text[:-1]
    if text == "":
        return []
    return text.split("\n")


def _utf8_len(s: str) -> int:
    return len(s.encode("utf-8"))


def chunk_lines(text: str, max_bytes: int) -> list[str]:
    lines = split_lines(text)
    if not lines:
        return []
    chunks: list[str] = []
    cur: list[str] = []
    cur_bytes = 0
    for line in lines:
        b = _utf8_len(line) + 1
        if cur and cur_bytes + b > max_bytes:
            chunks.append("\n".join(cur))
            cur = []
            cur_bytes = 0
        cur.append(line)
        cur_bytes += b
    if cur:
        chunks.append("\n".join(cur))
    return chunks


def fnv1a32(data: bytes) -> int:
    h = 2166136261
    for byte in data:
        h ^= byte
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def tokenize_words(text: str) -> list[str]:
    return re.findall(r"(?:[^\W_]|')+", text.lower())


def js_str(value) -> str:
    if value is None:
        return "null"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return str(value)


def csv_parse_rows(text: str) -> list[list[str]]:
    """RFC 4180 style CSV parser: quotes, doubled quotes, newlines in quotes."""
    rows: list[list[str]] = []
    row: list[str] = []
    field: list[str] = []
    in_quotes = False
    i = 0
    n = len(text)
    started = False
    while i < n:
        c = text[i]
        if in_quotes:
            if c == '"':
                if i + 1 < n and text[i + 1] == '"':
                    field.append('"')
                    i += 1
                else:
                    in_quotes = False
            else:
                field.append(c)
        else:
            if c == '"':
                in_quotes = True
                started = True
            elif c == ",":
                row.append("".join(field))
                field = []
                started = True
            elif c == "\r":
                if i + 1 < n and text[i + 1] == "\n":
                    i += 1
                row.append("".join(field))
                field = []
                rows.append(row)
                row = []
                started = False
            elif c == "\n":
                row.append("".join(field))
                field = []
                rows.append(row)
                row = []
                started = False
            else:
                field.append(c)
                started = True
        i += 1
    if started or field or row:
        row.append("".join(field))
        rows.append(row)
    return rows


def csv_split_records(text: str) -> list[str]:
    """Split raw CSV text into record strings, keeping quoted newlines."""
    records: list[str] = []
    start = 0
    in_quotes = False
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if in_quotes:
            if c == '"':
                if i + 1 < n and text[i + 1] == '"':
                    i += 1
                else:
                    in_quotes = False
        else:
            if c == '"':
                in_quotes = True
            elif c == "\n":
                rec = text[start:i]
                if rec.endswith("\r"):
                    rec = rec[:-1]
                records.append(rec)
                start = i + 1
        i += 1
    tail = text[start:]
    if tail.endswith("\r"):
        tail = tail[:-1]
    if tail != "":
        records.append(tail)
    return records


def parse_filter(value) -> dict | None:
    if value in (None, ""):
        return None
    if isinstance(value, dict):
        col = str(value.get("col", "")).strip()
        val = str(value.get("value", ""))
        if not col:
            raise JobError("filter needs a column name")
        return {"col": col, "value": val}
    s = str(value)
    if "=" not in s:
        raise JobError("filter must look like COLUMN=VALUE")
    col, val = s.split("=", 1)
    col = col.strip()
    if not col:
        raise JobError("filter needs a column name")
    return {"col": col, "value": val}


def parse_transform(value) -> dict:
    if value in (None, ""):
        return {}
    if isinstance(value, dict):
        out = {}
        for k, v in value.items():
            col, mode = str(k).strip(), str(v).strip().lower()
            if mode not in ("upper", "lower", "trim"):
                raise JobError(f"unknown transform mode {mode!r} (use upper, lower or trim)")
            out[col] = mode
        return out
    out = {}
    for part in str(value).split(","):
        part = part.strip()
        if not part:
            continue
        if "=" not in part:
            raise JobError("transform must look like COLUMN=upper,COLUMN2=trim")
        col, mode = part.split("=", 1)
        col, mode = col.strip(), mode.strip().lower()
        if mode not in ("upper", "lower", "trim"):
            raise JobError(f"unknown transform mode {mode!r} (use upper, lower or trim)")
        out[col] = mode
    return out


def parse_select(value) -> list[str] | None:
    if value in (None, ""):
        return None
    if isinstance(value, list):
        cols = [str(c).strip() for c in value if str(c).strip()]
    else:
        cols = [c.strip() for c in str(value).split(",") if c.strip()]
    return cols or None


def validate_columns(columns: list[str], opts: dict) -> None:
    flt = parse_filter(opts.get("filter"))
    tr = parse_transform(opts.get("transform"))
    sel = parse_select(opts.get("select"))
    known = set(columns)
    if flt and flt["col"] not in known:
        raise JobError(f"filter column {flt['col']!r} is not in the header ({', '.join(columns)})")
    for col in tr:
        if col not in known:
            raise JobError(f"transform column {col!r} is not in the header ({', '.join(columns)})")
    for col in sel or []:
        if col not in known:
            raise JobError(f"select column {col!r} is not in the header ({', '.join(columns)})")


def process_items(items, opts: dict, columns: list[str] | None = None):
    """Apply transform, filter and select to parsed rows/items."""
    flt = parse_filter(opts.get("filter"))
    tr = parse_transform(opts.get("transform"))
    sel = parse_select(opts.get("select"))
    out = []
    for item in items:
        if not isinstance(item, dict):
            out.append(item)
            continue
        row = dict(item)
        for col, mode in tr.items():
            if col in row and isinstance(row[col], str):
                if mode == "upper":
                    row[col] = row[col].upper()
                elif mode == "lower":
                    row[col] = row[col].lower()
                else:
                    row[col] = row[col].strip()
        if flt and js_str(row.get(flt["col"])) != flt["value"]:
            continue
        if sel:
            row = {c: row[c] for c in sel if c in row}
        out.append(row)
    return out


# ── Planning ────────────────────────────────────────────────────────────────

def _chunk_size(opts: dict, job_type: str) -> int:
    raw = opts.get("chunk_size")
    default = CHUNK_DEFAULTS.get(job_type, MIB)
    if raw in (None, ""):
        return int(default)
    try:
        value = int(raw)
    except (TypeError, ValueError):
        raise JobError("chunk-size must be a whole number of bytes")
    if value < 0:
        raise JobError("chunk-size must be 0 or more")
    return value


def plan_job(job_type: str, opts: dict, inputs: list[dict]) -> list[dict]:
    """Return task dicts: {index, cost, unit, payload}."""
    if job_type not in JOB_TYPES:
        raise JobError(f"unknown job type {job_type!r} (choose one of: {', '.join(JOB_TYPES)})")
    opts = dict(opts or {})
    if job_type == "hash":
        return _plan_hash(opts, inputs)
    if job_type == "csv-parse":
        return _plan_csv(opts, inputs)
    if job_type == "json-parse":
        return _plan_json(opts, inputs)
    if job_type == "text":
        return _plan_text(opts, inputs)
    if job_type == "image":
        return _plan_image(opts, inputs)
    if job_type in ("gzip", "deflate"):
        return _plan_compress(job_type, opts, inputs)
    if job_type == "ai":
        return _plan_ai(opts, inputs)
    raise JobError(f"unknown job type {job_type!r}")


def _plan_hash(opts: dict, inputs: list[dict]) -> list[dict]:
    chunk = _chunk_size(opts, "hash")
    texts = opts.get("texts") or []
    if not isinstance(texts, list):
        raise JobError("texts must be a list of strings")
    tasks: list[dict] = []
    for inp in inputs:
        data = Path(inp["path"]).read_bytes()
        name = inp["name"]
        total = len(data)
        if chunk <= 0 or total <= chunk or total == 0:
            parts = [(0, data)]
        else:
            parts = [(i, data[i:i + chunk]) for i in range(0, total, chunk)]
        nparts = len(parts)
        for i, part in parts:
            payload = {"op": "hash", "kind": "file" if nparts == 1 else "file_part", "name": name,
                       "part": i, "parts": nparts, "size": total, "data_b64": b64e(part)}
            tasks.append({"index": len(tasks), "cost": len(part), "unit": "bytes", "payload": payload})
    for i, text in enumerate(texts):
        text = str(text)
        payload = {"op": "hash", "kind": "string", "index": i, "data": text}
        tasks.append({"index": len(tasks), "cost": len(text.encode("utf-8")), "unit": "bytes", "payload": payload})
    if not tasks:
        raise JobError("hash needs at least one file or --text value")
    return tasks


def _plan_csv(opts: dict, inputs: list[dict]) -> list[dict]:
    if not inputs:
        raise JobError("csv-parse needs a CSV file")
    chunk = _chunk_size(opts, "csv-parse") or 2 * MIB
    path = Path(inputs[0]["path"])
    try:
        text = path.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError:
        raise JobError("csv-parse needs a UTF-8 text file")
    records = csv_split_records(text)
    if not records:
        raise JobError("CSV file is empty (a header row is required)")
    header = csv_parse_rows(records[0])[0]
    header = [h.strip() for h in header]
    validate_columns(header, opts)
    rows = records[1:]
    if not rows:
        return []
    tasks: list[dict] = []
    cur: list[str] = []
    cur_bytes = 0
    for rec in rows:
        b = _utf8_len(rec) + 1
        if cur and cur_bytes + b > chunk:
            data = "\n".join(cur)
            payload = {"op": "csv-parse", "header": header, "data": data, "opts": _row_opts(opts)}
            tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
            cur, cur_bytes = [], 0
        cur.append(rec)
        cur_bytes += b
    if cur:
        data = "\n".join(cur)
        payload = {"op": "csv-parse", "header": header, "data": data, "opts": _row_opts(opts)}
        tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
    return tasks


def _row_opts(opts: dict) -> dict:
    return {"filter": parse_filter(opts.get("filter")), "transform": parse_transform(opts.get("transform")),
            "select": parse_select(opts.get("select"))}


def _json_array_elements(text: str) -> list[str]:
    """Return raw top-level element strings of a JSON array without parsing them."""
    i = 0
    n = len(text)
    while i < n and text[i] in " \t\r\n":
        i += 1
    if i >= n or text[i] != "[":
        raise JobError("expected a JSON array")
    i += 1
    elements: list[str] = []
    depth = 0
    in_str = False
    esc = False
    start = -1
    while i < n:
        c = text[i]
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
                if depth == 0 and start < 0:
                    start = i
            elif c in "{[":
                if depth == 0 and start < 0:
                    start = i
                depth += 1
            elif c in "}]":
                if depth == 0 and c == "]":
                    if start >= 0:
                        elements.append(text[start:i].strip())
                        start = -1
                    rest = text[i + 1:].strip()
                    if rest:
                        raise JobError("unexpected data after the JSON array")
                    return elements
                depth -= 1
                if depth < 0:
                    raise JobError("unbalanced JSON brackets")
            elif c == "," and depth == 0:
                if start >= 0:
                    elements.append(text[start:i].strip())
                    start = -1
            elif c in " \t\r\n":
                pass
            else:
                if start < 0:
                    start = i
        i += 1
    raise JobError("JSON array is not closed")


def _plan_json(opts: dict, inputs: list[dict]) -> list[dict]:
    if not inputs:
        raise JobError("json-parse needs a .json or .jsonl file")
    chunk = _chunk_size(opts, "json-parse") or 2 * MIB
    path = Path(inputs[0]["path"])
    try:
        text = path.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError:
        raise JobError("json-parse needs a UTF-8 text file")
    stripped = text.lstrip()
    row_opts = _row_opts(opts)
    tasks: list[dict] = []
    if stripped.startswith("["):
        elements = _json_array_elements(text)
        # Validate column names on the first object element when possible.
        cols = None
        for el in elements[:20]:
            try:
                obj = json.loads(el)
            except Exception:
                continue
            if isinstance(obj, dict):
                cols = list(obj.keys())
                break
        if cols is not None:
            validate_columns(cols, opts)
        cur: list[str] = []
        cur_bytes = 0
        for el in elements:
            b = _utf8_len(el) + 1
            if cur and cur_bytes + b > chunk:
                data = "[" + ",".join(cur) + "]"
                payload = {"op": "json-parse", "format": "array", "data": data, "opts": row_opts}
                tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
                cur, cur_bytes = [], 0
            cur.append(el)
            cur_bytes += b
        if cur:
            data = "[" + ",".join(cur) + "]"
            payload = {"op": "json-parse", "format": "array", "data": data, "opts": row_opts}
            tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
        return tasks
    # JSON Lines: one value per non-empty line.
    lines = [ln for ln in split_lines(text) if ln.strip()]
    if not lines:
        raise JobError("JSON file is empty")
    first = None
    for ln in lines:
        try:
            obj = json.loads(ln)
        except Exception as exc:
            raise JobError(f"line {lines.index(ln) + 1} is not valid JSON: {exc}")
        if isinstance(obj, dict):
            first = list(obj.keys())
            break
    if first is not None:
        validate_columns(first, opts)
    cur = []
    cur_bytes = 0
    for ln in lines:
        b = _utf8_len(ln) + 1
        if cur and cur_bytes + b > chunk:
            data = "\n".join(cur)
            payload = {"op": "json-parse", "format": "jsonl", "data": data, "opts": row_opts}
            tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
            cur, cur_bytes = [], 0
        cur.append(ln)
        cur_bytes += b
    if cur:
        data = "\n".join(cur)
        payload = {"op": "json-parse", "format": "jsonl", "data": data, "opts": row_opts}
        tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
    return tasks


def _plan_text(opts: dict, inputs: list[dict]) -> list[dict]:
    subop = str(opts.get("op") or opts.get("subop") or "").strip().lower()
    if subop not in TEXT_OPS:
        raise JobError(f"text job needs --op {'|'.join(TEXT_OPS)}")
    chunk = _chunk_size(opts, "text") or 2 * MIB
    if subop == "diff":
        if len(inputs) < 2:
            raise JobError("text diff needs two input files: diff FILE_A FILE_B")
        tasks: list[dict] = []
        for side, inp in zip(("a", "b"), inputs[:2]):
            try:
                text = Path(inp["path"]).read_text(encoding="utf-8-sig")
            except UnicodeDecodeError:
                raise JobError("text diff needs UTF-8 text files")
            lines = split_lines(text)
            cur: list[str] = []
            cur_bytes = 0
            start_line = 0
            for idx, line in enumerate(lines):
                b = _utf8_len(line) + 1
                if cur and cur_bytes + b > chunk:
                    data = "\n".join(cur)
                    payload = {"op": "text", "subop": "diff", "side": side, "start": start_line, "data": data}
                    tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
                    start_line = idx
                    cur, cur_bytes = [], 0
                cur.append(line)
                cur_bytes += b
            if cur:
                data = "\n".join(cur)
                payload = {"op": "text", "subop": "diff", "side": side, "start": start_line, "data": data}
                tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
        return tasks
    if not inputs:
        raise JobError(f"text {subop} needs a text file")
    try:
        text = Path(inputs[0]["path"]).read_text(encoding="utf-8-sig")
    except UnicodeDecodeError:
        raise JobError("text jobs need a UTF-8 text file")
    pattern = str(opts.get("pattern") or "")
    ignore_case = bool(opts.get("ignore_case"))
    if subop == "regex":
        if not pattern:
            raise JobError("text regex needs --pattern")
        if len(pattern) > 500:
            raise JobError("regex pattern is too long (max 500 characters)")
        try:
            re.compile(pattern, re.IGNORECASE if ignore_case else 0)
        except re.error as exc:
            raise JobError(f"bad regex: {exc}")
    tasks = []
    for data in chunk_lines(text, chunk):
        payload = {"op": "text", "subop": subop, "data": data}
        if subop == "regex":
            payload["pattern"] = pattern
            payload["ignore_case"] = ignore_case
        tasks.append({"index": len(tasks), "cost": _utf8_len(data), "unit": "bytes", "payload": payload})
    return tasks


def image_target_size(w: int, h: int, width: int | None, height: int | None) -> tuple[int, int]:
    tw = int(width) if width else w
    if height:
        th = int(height)
    else:
        th = max(1, round(h * tw / max(1, w)))
    return max(1, tw), max(1, th)


def _plan_image(opts: dict, inputs: list[dict]) -> list[dict]:
    if not inputs:
        raise JobError("image needs at least one image file")
    fmt = str(opts.get("format") or "jpeg").strip().lower()
    if fmt == "jpg":
        fmt = "jpeg"
    if fmt not in IMAGE_FORMATS:
        raise JobError("image format must be jpeg, png or webp")
    try:
        width = int(opts.get("width") or 1280)
        height = int(opts["height"]) if opts.get("height") else None
        quality = float(opts.get("quality", 0.85))
    except (TypeError, ValueError):
        raise JobError("image width, height and quality must be numbers")
    if width < 1 or width > 8192 or (height is not None and (height < 1 or height > 8192)):
        raise JobError("image size must be between 1 and 8192 pixels")
    if not (0.1 <= quality <= 1.0):
        raise JobError("image quality must be between 0.1 and 1.0")
    tasks = []
    for inp in inputs:
        data = Path(inp["path"]).read_bytes()
        payload = {"op": "image", "name": inp["name"], "format": fmt, "width": width, "height": height,
                   "quality": quality, "data_b64": b64e(data)}
        tasks.append({"index": len(tasks), "cost": len(data), "unit": "bytes", "payload": payload})
    return tasks


def _plan_compress(job_type: str, opts: dict, inputs: list[dict]) -> list[dict]:
    if not inputs:
        raise JobError(f"{job_type} needs a file")
    chunk = _chunk_size(opts, job_type) or MIB
    if chunk > MAX_COMPRESS_INPUT:
        raise JobError(f"compress chunk-size must be at most {MAX_COMPRESS_INPUT} bytes (the WASM buffer size)")
    data = Path(inputs[0]["path"]).read_bytes()
    pieces = [data[i:i + chunk] for i in range(0, len(data), chunk)] if data else [b""]
    tasks = []
    for piece in pieces:
        payload = {"op": job_type, "data_b64": b64e(piece)}
        tasks.append({"index": len(tasks), "cost": len(piece), "unit": "bytes", "payload": payload})
    return tasks


def _plan_ai(opts: dict, inputs: list[dict]) -> list[dict]:
    texts: list[str] = []
    raw_texts = opts.get("texts")
    if raw_texts:
        if not isinstance(raw_texts, list):
            raise JobError("texts must be a list")
        texts.extend(str(t) for t in raw_texts if str(t).strip())
    for inp in inputs:
        try:
            text = Path(inp["path"]).read_text(encoding="utf-8-sig")
        except UnicodeDecodeError:
            raise JobError("ai job needs UTF-8 text (one item per line)")
        texts.extend(ln for ln in split_lines(text) if ln.strip())
    if not texts:
        raise JobError("ai job needs --text values or a file with one text per line")
    batch = _chunk_size(opts, "ai") or BATCH_AI
    if batch < 1:
        batch = BATCH_AI
    tasks = []
    for i in range(0, len(texts), batch):
        group = texts[i:i + batch]
        payload = {"op": "ai", "texts": group}
        tasks.append({"index": len(tasks), "cost": len(group), "unit": "texts", "payload": payload})
    return tasks


# ── Host task implementations (same results as web/jobs.js) ─────────────────

def run_host_task(job_type: str, opts: dict, payload: dict) -> dict:
    op = payload.get("op", job_type)
    if op == "hash":
        data = b64d(payload["data_b64"]) if "data_b64" in payload else payload.get("data", "").encode("utf-8")
        res = {"kind": payload.get("kind", "file"), "sha256": hashlib.sha256(data).hexdigest()}
        for key in ("name", "part", "parts", "size", "index"):
            if key in payload:
                res[key] = payload[key]
        return res
    if op in ("csv-parse", "json-parse"):
        return _op_parse(op, payload)
    if op == "text":
        return _op_text(payload)
    if op == "image":
        return _op_image(payload)
    if op in ("gzip", "deflate"):
        return _op_compress(op, payload)
    if op == "ai":
        return _op_ai(payload)
    raise JobError(f"unknown task op {op!r}")


def _op_parse(op: str, payload: dict) -> dict:
    data = payload["data"]
    row_opts = payload.get("opts") or {}
    if op == "csv-parse":
        header = payload["header"]
        rows = []
        for raw in csv_parse_rows(data):
            item = {}
            for i, col in enumerate(header):
                item[col] = raw[i] if i < len(raw) else ""
            rows.append(item)
        return {"rows": process_items(rows, row_opts)}
    if payload.get("format") == "jsonl":
        items = []
        for ln in split_lines(data):
            if ln.strip():
                items.append(json.loads(ln))
    else:
        parsed = json.loads(data)
        items = parsed if isinstance(parsed, list) else [parsed]
    return {"items": process_items(items, row_opts)}


def _op_text(payload: dict) -> dict:
    subop = payload["subop"]
    data = payload["data"]
    if subop == "wordcount":
        counts: dict[str, int] = {}
        total = 0
        for word in tokenize_words(data):
            counts[word] = counts.get(word, 0) + 1
            total += 1
        return {"counts": counts, "words": total}
    if subop == "dedupe":
        seen = set()
        out = []
        for line in split_lines(data):
            if line not in seen:
                seen.add(line)
                out.append(line)
        return {"lines": out}
    if subop == "regex":
        flags = re.IGNORECASE if payload.get("ignore_case") else 0
        rx = re.compile(payload["pattern"], flags)
        return {"matches": [m.group(0) for m in rx.finditer(data)]}
    if subop == "diff":
        hashes = [fnv1a32(line.encode("utf-8")) for line in split_lines(data)]
        return {"side": payload["side"], "start": int(payload.get("start", 0)), "hashes": hashes}
    raise JobError(f"unknown text op {subop!r}")


def _op_image(payload: dict) -> dict:
    if not HOST_IMAGE_OK:
        raise JobError(HOST_IMAGE_REASON)
    raw = b64d(payload["data_b64"])
    fmt = payload["format"]
    im = _PILImage.open(io.BytesIO(raw))
    im.load()
    ow, oh = im.size
    tw, th = image_target_size(ow, oh, payload.get("width"), payload.get("height"))
    if fmt == "jpeg":
        if im.mode in ("RGBA", "LA", "P"):
            rgba = im.convert("RGBA")
            bg = _PILImage.new("RGB", rgba.size, (255, 255, 255))
            bg.paste(rgba, mask=rgba.split()[-1])
            im = bg
        else:
            im = im.convert("RGB")
    elif im.mode == "P":
        im = im.convert("RGBA")
    im = im.resize((tw, th), _PILImage.LANCZOS)
    buf = io.BytesIO()
    save_fmt = {"jpeg": "JPEG", "png": "PNG", "webp": "WEBP"}[fmt]
    kwargs = {"quality": int(round(float(payload.get("quality", 0.85)) * 100))} if fmt in ("jpeg", "webp") else {}
    if fmt == "png":
        kwargs["optimize"] = False
    im.save(buf, format=save_fmt, **kwargs)
    out = buf.getvalue()
    name = payload["name"]
    out_name = image_output_name(name, tw, th, fmt)
    mime = {"jpeg": "image/jpeg", "png": "image/png", "webp": "image/webp"}[fmt]
    return {"name": name, "output": out_name, "width": tw, "height": th, "format": fmt, "mime": mime,
            "bytes": len(out), "data_b64": b64e(out)}


def image_output_name(name: str, width: int, height: int, fmt: str) -> str:
    base = name.replace("\\", "/").split("/")[-1]
    stem = base.rsplit(".", 1)[0] if "." in base else base
    stem = re.sub(r"[^A-Za-z0-9._-]+", "_", stem) or "image"
    ext = "jpg" if fmt == "jpeg" else fmt
    return f"{stem}-{width}x{height}.{ext}"


def _op_compress(op: str, payload: dict) -> dict:
    data = b64d(payload["data_b64"])
    if len(data) > MAX_COMPRESS_INPUT:
        raise JobError(f"compress chunk is too large for the WASM worker ({len(data)} bytes)")
    if op == "gzip":
        comp = zlib.compressobj(6, zlib.DEFLATED, 31)
        out = comp.compress(data) + comp.flush()
    else:
        comp = zlib.compressobj(6, zlib.DEFLATED, -15)
        out = comp.compress(data) + comp.flush(zlib.Z_SYNC_FLUSH)
    return {"data_b64": b64e(out), "in_size": len(data), "out_size": len(out)}


_MODEL_CACHE: dict | None = None


def load_model() -> dict:
    global _MODEL_CACHE
    if _MODEL_CACHE is None:
        path = Path(__file__).with_name("model.json")
        _MODEL_CACHE = json.loads(path.read_text(encoding="utf-8"))
    return _MODEL_CACHE


def model_hash() -> str:
    return hashlib.sha256(Path(__file__).with_name("model.json").read_bytes()).hexdigest()


def classify_text(text: str, model: dict | None = None) -> dict:
    model = model or load_model()
    n = int(model["features"])
    vec: dict[int, float] = {}
    for tok in tokenize_words(text):
        h = 2166136261
        for b in tok.encode("utf-8"):
            h ^= b
            h = (h * 16777619) & 0xFFFFFFFF
        bucket = h % n
        sign = 1.0 if (h >> 31) == 0 else -1.0
        vec[bucket] = vec.get(bucket, 0.0) + sign
    weights = model["weights"]
    score = float(model.get("bias", 0.0)) + sum(weights[b] * v for b, v in vec.items())
    prob = 1.0 / (1.0 + __import__("math").exp(-max(-30.0, min(30.0, score))))
    positive = score >= 0
    return {"label": model["labels"][1 if positive else 0] if positive else model["labels"][0],
            "score": round(score, 4), "prob": round(prob, 4)}


def _op_ai(payload: dict) -> dict:
    model = load_model()
    return {"items": [dict(text=t, **classify_text(t, model)) for t in payload["texts"]]}


# ── Merging finished task results ───────────────────────────────────────────

def finalize_job(job: dict, ordered_results: list[dict]):
    """Merge ordered task results. Returns (result_dict, out_files{name: bytes})."""
    job_type = job["type"]
    opts = job.get("opts") or {}
    inputs = job.get("inputs") or []
    out_files: dict[str, bytes] = {}
    if job_type == "hash":
        files: dict[str, dict] = {}
        file_order: list[str] = []
        texts: dict[int, str] = {}
        for res in ordered_results:
            if res.get("kind") == "string":
                texts[int(res["index"])] = res["sha256"]
            else:
                name = res["name"]
                if name not in files:
                    files[name] = {"name": name, "size": res.get("size", 0), "parts": {}}
                    file_order.append(name)
                files[name]["parts"][int(res.get("part", 0))] = res["sha256"]
        file_list = []
        for name in file_order:
            f = files[name]
            part_hex = [f["parts"][i] for i in sorted(f["parts"])]
            if len(part_hex) == 1:
                file_list.append({"name": name, "size": f["size"], "sha256": part_hex[0]})
            else:
                combined = hashlib.sha256(b"".join(bytes.fromhex(h) for h in part_hex)).hexdigest()
                file_list.append({"name": name, "size": f["size"], "sha256_parts": part_hex,
                                  "sha256_combined": combined})
        given = opts.get("texts") or []
        text_list = [{"text": str(given[i]) if i < len(given) else "", "sha256": texts[i]} for i in sorted(texts)]
        return {"files": file_list, "texts": text_list}, out_files
    if job_type == "csv-parse":
        rows = [row for res in ordered_results for row in res.get("rows", [])]
        return {"rows": rows, "count": len(rows)}, out_files
    if job_type == "json-parse":
        items = [item for res in ordered_results for item in res.get("items", [])]
        return {"items": items, "count": len(items)}, out_files
    if job_type == "text":
        subop = str(opts.get("op") or opts.get("subop") or "").lower()
        if subop == "wordcount":
            counts: dict[str, int] = {}
            words = 0
            for res in ordered_results:
                words += int(res.get("words", 0))
                for k, v in res.get("counts", {}).items():
                    counts[k] = counts.get(k, 0) + int(v)
            return {"words": words, "unique": len(counts), "counts": dict(sorted(counts.items()))}, out_files
        if subop == "dedupe":
            seen = set()
            lines = []
            for res in ordered_results:
                for line in res.get("lines", []):
                    if line not in seen:
                        seen.add(line)
                        lines.append(line)
            return {"lines": lines, "count": len(lines)}, out_files
        if subop == "regex":
            matches = [m for res in ordered_results for m in res.get("matches", [])]
            return {"matches": matches, "count": len(matches)}, out_files
        if subop == "diff":
            return _merge_diff(inputs, ordered_results), out_files
        raise JobError(f"unknown text op {subop!r}")
    if job_type == "image":
        images = []
        for res in ordered_results:
            out_files[res["output"]] = b64d(res["data_b64"])
            images.append({k: res[k] for k in ("name", "output", "width", "height", "format", "bytes") if k in res})
        return {"images": images, "count": len(images)}, out_files
    if job_type in ("gzip", "deflate"):
        name = inputs[0]["name"] if inputs else "file"
        base = name.replace("\\", "/").split("/")[-1]
        chunks = [b64d(res["data_b64"]) for res in ordered_results]
        if job_type == "gzip":
            out = b"".join(chunks)
            out_name = base + ".gz"
            result = {"name": out_name, "source": name, "format": "gzip", "bytes_in": sum(int(r["in_size"]) for r in ordered_results),
                      "bytes_out": len(out)}
        else:
            raw = Path(inputs[0]["path"]).read_bytes()
            deflate = b"".join(chunks) + b"\x03\x00"
            out = b"\x78\x9c" + deflate + zlib.adler32(raw).to_bytes(4, "big")
            out_name = base + ".zlib"
            result = {"name": out_name, "source": name, "format": "zlib", "bytes_in": len(raw), "bytes_out": len(out)}
        result["ratio"] = round(result["bytes_in"] / result["bytes_out"], 3) if result["bytes_out"] else 0.0
        out_files[out_name] = out
        return result, out_files
    if job_type == "ai":
        model = load_model()
        items = [item for res in ordered_results for item in res.get("items", [])]
        return {"items": items, "count": len(items), "model": model.get("name"), "model_version": model.get("version")}, out_files
    raise JobError(f"unknown job type {job_type!r}")


def _merge_diff(inputs: list[dict], ordered_results: list[dict]) -> dict:
    def read_lines(inp):
        try:
            return split_lines(Path(inp["path"]).read_text(encoding="utf-8-sig"))
        except UnicodeDecodeError:
            raise JobError("text diff needs UTF-8 text files")
    lines_a = read_lines(inputs[0])
    lines_b = read_lines(inputs[1])
    hashes = {"a": [], "b": []}
    for res in sorted(ordered_results, key=lambda r: (r.get("side", "a"), int(r.get("start", 0)))):
        hashes[res["side"]].append((int(res.get("start", 0)), list(res.get("hashes", []))))
    seq_a: list[int] = []
    seq_b: list[int] = []
    for _start, hs in sorted(hashes["a"], key=lambda x: x[0]):
        seq_a.extend(hs)
    for _start, hs in sorted(hashes["b"], key=lambda x: x[0]):
        seq_b.extend(hs)
    if not seq_a and lines_a:
        seq_a = [fnv1a32(l.encode("utf-8")) for l in lines_a]
    if not seq_b and lines_b:
        seq_b = [fnv1a32(l.encode("utf-8")) for l in lines_b]
    name_a = inputs[0]["name"]
    name_b = inputs[1]["name"]
    sm = difflib.SequenceMatcher(None, seq_a, seq_b, autojunk=False)
    added = removed = 0
    out: list[str] = [f"--- a/{name_a}", f"+++ b/{name_b}"]
    for group in sm.get_grouped_opcodes(3):
        if not group:
            continue
        i1, i2 = group[0][1], group[-1][2]
        j1, j2 = group[0][3], group[-1][4]
        out.append(f"@@ -{i1 + 1},{i2 - i1} +{j1 + 1},{j2 - j1} @@")
        for tag, a1, a2, b1, b2 in group:
            if tag == "equal":
                out.extend(" " + l for l in lines_a[a1:a2])
            if tag in ("replace", "delete"):
                out.extend("-" + l for l in lines_a[a1:a2])
                removed += a2 - a1
            if tag in ("replace", "insert"):
                out.extend("+" + l for l in lines_b[b1:b2])
                added += b2 - b1
    identical = added == 0 and removed == 0
    return {"diff": "\n".join(out) + "\n", "added": added, "removed": removed, "identical": identical}
