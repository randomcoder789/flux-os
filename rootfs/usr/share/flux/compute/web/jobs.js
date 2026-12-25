/* Flux Compute task code: shared by the worker page (main thread fallback)
 * and the dedicated task Web Worker. Pure JS + optional WASM helpers.
 * The functions mirror jobops.py so host and iPad chunks merge the same way.
 */
const FluxJobs = (function () {
  'use strict';

  const enc = new TextEncoder();

  // ── base64 ────────────────────────────────────────────────────────────
  function bytesToB64(bytes) {
    let bin = '';
    const CH = 0x8000;
    for (let i = 0; i < bytes.length; i += CH) {
      bin += String.fromCharCode.apply(null, bytes.subarray(i, Math.min(i + CH, bytes.length)));
    }
    return btoa(bin);
  }

  function b64ToBytes(text) {
    const bin = atob(text || '');
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  // ── SHA-256 (pure JS: Web Crypto subtle is unavailable on plain HTTP LAN) ──
  const K = new Uint32Array([
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
  ]);

  function rotr(x, n) {
    return (x >>> n) | (x << (32 - n));
  }

  function sha256Hex(bytes) {
    const len = bytes.length;
    const H = new Uint32Array([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
    const bitLen = len * 8;
    const padLen = ((len + 9 + 63) >> 6) << 6;
    const data = new Uint8Array(padLen);
    data.set(bytes);
    data[len] = 0x80;
    const hi = Math.floor(bitLen / 4294967296);
    const lo = bitLen >>> 0;
    data[padLen - 8] = (hi >>> 24) & 255;
    data[padLen - 7] = (hi >>> 16) & 255;
    data[padLen - 6] = (hi >>> 8) & 255;
    data[padLen - 5] = hi & 255;
    data[padLen - 4] = (lo >>> 24) & 255;
    data[padLen - 3] = (lo >>> 16) & 255;
    data[padLen - 2] = (lo >>> 8) & 255;
    data[padLen - 1] = lo & 255;
    const w = new Uint32Array(64);
    for (let off = 0; off < padLen; off += 64) {
      for (let i = 0; i < 16; i++) {
        w[i] = ((data[off + i * 4] << 24) | (data[off + i * 4 + 1] << 16) |
          (data[off + i * 4 + 2] << 8) | data[off + i * 4 + 3]) >>> 0;
      }
      for (let i = 16; i < 64; i++) {
        const s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        const s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
      }
      let a = H[0], b = H[1], c = H[2], d = H[3], e = H[4], f = H[5], g = H[6], h = H[7];
      for (let i = 0; i < 64; i++) {
        const S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        const ch = (e & f) ^ (~e & g);
        const t1 = (h + S1 + ch + K[i] + w[i]) >>> 0;
        const S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        const maj = (a & b) ^ (a & c) ^ (b & c);
        const t2 = (S0 + maj) >>> 0;
        h = g; g = f; f = e; e = (d + t1) >>> 0;
        d = c; c = b; b = a; a = (t1 + t2) >>> 0;
      }
      H[0] = (H[0] + a) >>> 0; H[1] = (H[1] + b) >>> 0; H[2] = (H[2] + c) >>> 0; H[3] = (H[3] + d) >>> 0;
      H[4] = (H[4] + e) >>> 0; H[5] = (H[5] + f) >>> 0; H[6] = (H[6] + g) >>> 0; H[7] = (H[7] + h) >>> 0;
    }
    let hex = '';
    for (let i = 0; i < 8; i++) hex += H[i].toString(16).padStart(8, '0');
    return hex;
  }

  // ── Text helpers (match jobops.py) ────────────────────────────────────
  function splitLines(text) {
    let t = String(text == null ? '' : text).replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    if (t.endsWith('\n')) t = t.slice(0, -1);
    return t === '' ? [] : t.split('\n');
  }

  function fnv1a32(str) {
    const bytes = enc.encode(str);
    let h = 2166136261 >>> 0;
    for (let i = 0; i < bytes.length; i++) {
      h ^= bytes[i];
      h = Math.imul(h, 16777619) >>> 0;
    }
    return h >>> 0;
  }

  function tokenizeWords(text) {
    return String(text).toLowerCase().match(/[\p{L}\p{N}']+/gu) || [];
  }

  function jsStr(v) {
    if (v === null || v === undefined) return 'null';
    if (v === true) return 'true';
    if (v === false) return 'false';
    return String(v);
  }

  // ── CSV / JSON parse, filter, transform, select ───────────────────────
  function csvParseRows(text) {
    const rows = [];
    let row = [];
    let field = '';
    let inQ = false;
    let started = false;
    let i = 0;
    const n = text.length;
    while (i < n) {
      const c = text[i];
      if (inQ) {
        if (c === '"') {
          if (i + 1 < n && text[i + 1] === '"') { field += '"'; i++; } else inQ = false;
        } else field += c;
      } else if (c === '"') {
        inQ = true; started = true;
      } else if (c === ',') {
        row.push(field); field = ''; started = true;
      } else if (c === '\r') {
        if (i + 1 < n && text[i + 1] === '\n') i++;
        row.push(field); field = ''; rows.push(row); row = []; started = false;
      } else if (c === '\n') {
        row.push(field); field = ''; rows.push(row); row = []; started = false;
      } else {
        field += c; started = true;
      }
      i++;
    }
    if (started || field || row.length) {
      row.push(field); rows.push(row);
    }
    return rows;
  }

  function processItems(items, opts) {
    opts = opts || {};
    const flt = opts.filter || null;
    const tr = opts.transform || {};
    const sel = opts.select || null;
    const cols = Object.keys(tr);
    const out = [];
    for (const item of items) {
      if (item === null || typeof item !== 'object' || Array.isArray(item)) { out.push(item); continue; }
      const row = Object.assign({}, item);
      for (const col of cols) {
        if (Object.prototype.hasOwnProperty.call(row, col) && typeof row[col] === 'string') {
          const mode = tr[col];
          if (mode === 'upper') row[col] = row[col].toUpperCase();
          else if (mode === 'lower') row[col] = row[col].toLowerCase();
          else if (mode === 'trim') row[col] = row[col].trim();
        }
      }
      if (flt && jsStr(row[flt.col]) !== flt.value) continue;
      if (sel) {
        const picked = {};
        for (const col of sel) if (Object.prototype.hasOwnProperty.call(row, col)) picked[col] = row[col];
        out.push(picked);
      } else {
        out.push(row);
      }
    }
    return out;
  }

  function runParse(p) {
    if (p.op === 'csv-parse') {
      const header = p.header || [];
      const rows = csvParseRows(p.data || '').map(function (raw) {
        const item = {};
        for (let i = 0; i < header.length; i++) item[header[i]] = i < raw.length ? raw[i] : '';
        return item;
      });
      return { rows: processItems(rows, p.opts) };
    }
    let items = [];
    if (p.format === 'jsonl') {
      for (const line of splitLines(p.data || '')) {
        if (line.trim()) items.push(JSON.parse(line));
      }
    } else {
      const parsed = JSON.parse(p.data || 'null');
      items = Array.isArray(parsed) ? parsed : [parsed];
    }
    return { items: processItems(items, p.opts) };
  }

  // ── Text ops ──────────────────────────────────────────────────────────
  function runText(p) {
    const data = p.data || '';
    if (p.subop === 'wordcount') {
      const counts = new Map();
      let words = 0;
      for (const word of tokenizeWords(data)) {
        words++;
        counts.set(word, (counts.get(word) || 0) + 1);
      }
      const out = {};
      counts.forEach(function (v, k) { out[k] = v; });
      return { counts: out, words: words };
    }
    if (p.subop === 'dedupe') {
      const seen = new Set();
      const out = [];
      for (const line of splitLines(data)) {
        if (!seen.has(line)) { seen.add(line); out.push(line); }
      }
      return { lines: out };
    }
    if (p.subop === 'regex') {
      const re = new RegExp(p.pattern, 'g' + (p.ignore_case ? 'i' : ''));
      const matches = [];
      let m;
      while ((m = re.exec(data)) !== null) {
        matches.push(m[0]);
        if (m[0].length === 0) re.lastIndex++;
      }
      return { matches: matches };
    }
    if (p.subop === 'diff') {
      return { side: p.side, start: p.start || 0, hashes: splitLines(data).map(fnv1a32) };
    }
    throw new Error('unknown text op ' + p.subop);
  }

  // ── WASM loaders ──────────────────────────────────────────────────────
  async function instantiate(url, what) {
    let resp;
    try {
      resp = await fetch(url);
    } catch (e) {
      throw new Error('cannot fetch ' + what + ': ' + e.message);
    }
    if (!resp.ok) throw new Error('cannot fetch ' + what + ' (HTTP ' + resp.status + ')');
    const bytes = await resp.arrayBuffer();
    try {
      const mod = await WebAssembly.instantiate(bytes);
      return mod.instance.exports;
    } catch (e) {
      throw new Error(what + ' failed to load: ' + e.message);
    }
  }

  async function loadDeflate(url) {
    const e = await instantiate(url || '/compute/wasm/deflate.wasm', 'deflate.wasm');
    if (!e.deflate_chunk || !e.in_ptr || !e.out_ptr) throw new Error('deflate.wasm has no expected exports');
    return e;
  }

  async function loadInfer(url, model) {
    const e = await instantiate(url || '/compute/wasm/infer.wasm', 'infer.wasm');
    if (model && e.weights_ptr) {
      new Float32Array(e.memory.buffer, e.weights_ptr(), model.features).set(model.weights);
    }
    return e;
  }

  // ── Compression (gzip / deflate via WASM) ─────────────────────────────
  function runCompress(p, env) {
    const e = env && env.deflate;
    if (!e) throw new Error('deflate WASM is not loaded' + (env && env.deflateError ? ': ' + env.deflateError : ''));
    const data = b64ToBytes(p.data_b64);
    if (data.length > e.max_in()) throw new Error('chunk too large for the compress worker');
    new Uint8Array(e.memory.buffer, e.in_ptr(), data.length).set(data);
    const final = p.op === 'gzip' ? 1 : 0;
    const n = e.deflate_chunk(data.length, final);
    if (n < 0) throw new Error('deflate output buffer overflow');
    const raw = new Uint8Array(e.memory.buffer, e.out_ptr(), n);
    let out;
    if (p.op === 'gzip') {
      const crc = e.crc32_chunk(data.length, 0) >>> 0;
      out = new Uint8Array(10 + n + 8);
      out.set([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3], 0);
      out.set(raw, 10);
      const dv = new DataView(out.buffer);
      dv.setUint32(10 + n, crc, true);
      dv.setUint32(14 + n, data.length >>> 0, true);
    } else {
      out = new Uint8Array(raw);
    }
    return { data_b64: bytesToB64(out), in_size: data.length, out_size: out.length };
  }

  // ── Tiny AI classifier (WASM dot product or JS fallback) ──────────────
  function classifyText(text, model, env) {
    const features = model.features | 0;
    const vec = new Float32Array(features);
    for (const tok of tokenizeWords(text)) {
      const bytes = enc.encode(tok);
      let h = 2166136261 >>> 0;
      for (let i = 0; i < bytes.length; i++) {
        h ^= bytes[i];
        h = Math.imul(h, 16777619) >>> 0;
      }
      const bucket = h % features;
      const sign = ((h >>> 31) & 1) === 0 ? 1 : -1;
      vec[bucket] += sign;
    }
    let score = 0;
    const e = env && env.infer;
    if (e && e.linear && e.feat_ptr && e.weights_ptr) {
      const n = Math.min(features, e.max_features ? e.max_features() : features);
      new Float32Array(e.memory.buffer, e.feat_ptr(), n).set(vec.subarray(0, n));
      score = e.linear(n);
    } else {
      for (let i = 0; i < features; i++) score += vec[i] * model.weights[i];
    }
    score += model.bias;
    const clamped = Math.max(-30, Math.min(30, score));
    const prob = 1 / (1 + Math.exp(-clamped));
    const label = score >= 0 ? model.labels[1] : model.labels[0];
    return { label: label, score: Math.round(score * 10000) / 10000, prob: Math.round(prob * 10000) / 10000 };
  }

  function runAI(p, env) {
    if (!env || !env.model) throw new Error('AI model is not loaded yet');
    const items = [];
    for (const text of p.texts || []) {
      const r = classifyText(text, env.model, env);
      items.push({ text: text, label: r.label, score: r.score, prob: r.prob });
    }
    return { items: items };
  }

  // ── Image resize and format conversion ────────────────────────────────
  function imageMime(name) {
    const lower = String(name || '').toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    return 'image/jpeg';
  }

  function targetSize(w, h, width, height) {
    const tw = width ? width : w;
    const th = height ? height : Math.max(1, Math.round(h * tw / Math.max(1, w)));
    return [Math.max(1, Math.floor(tw)), Math.max(1, Math.floor(th))];
  }

  function outputName(name, tw, th, fmt) {
    const base = String(name || 'image').replace(/\\/g, '/').split('/').pop();
    const dot = base.lastIndexOf('.');
    let stem = dot >= 0 ? base.slice(0, dot) : base;
    stem = stem.replace(/[^A-Za-z0-9._-]+/g, '_') || 'image';
    return stem + '-' + tw + 'x' + th + '.' + (fmt === 'jpeg' ? 'jpg' : fmt);
  }

  function wantMime(fmt) {
    return fmt === 'jpeg' ? 'image/jpeg' : fmt === 'png' ? 'image/png' : 'image/webp';
  }

  async function runImageOffscreen(p) {
    if (typeof OffscreenCanvas === 'undefined' || typeof createImageBitmap === 'undefined') {
      throw new Error('OffscreenCanvas is not available in this browser');
    }
    const blob = new Blob([b64ToBytes(p.data_b64)], { type: imageMime(p.name) });
    const bitmap = await createImageBitmap(blob);
    const size = targetSize(bitmap.width, bitmap.height, p.width, p.height);
    const tw = size[0], th = size[1];
    const canvas = new OffscreenCanvas(tw, th);
    const ctx = canvas.getContext('2d');
    ctx.imageSmoothingEnabled = true;
    ctx.imageSmoothingQuality = 'high';
    if (p.format === 'jpeg') { ctx.fillStyle = '#ffffff'; ctx.fillRect(0, 0, tw, th); }
    ctx.drawImage(bitmap, 0, 0, tw, th);
    if (bitmap.close) bitmap.close();
    let fmt = p.format;
    let outBlob;
    try {
      outBlob = await canvas.convertToBlob({ type: wantMime(fmt), quality: p.quality });
    } catch (e) {
      outBlob = null;
    }
    if (!outBlob || (outBlob.type && outBlob.type !== wantMime(fmt))) {
      if (fmt !== 'png') {
        fmt = 'png';
        outBlob = await canvas.convertToBlob({ type: 'image/png' });
      }
    }
    if (!outBlob) throw new Error('canvas could not encode the image');
    const buf = new Uint8Array(await outBlob.arrayBuffer());
    return { name: p.name, output: outputName(p.name, tw, th, fmt), width: tw, height: th, format: fmt,
      mime: outBlob.type || wantMime(fmt), bytes: buf.length, data_b64: bytesToB64(buf) };
  }

  // Fallback for iPadOS 16.0-16.3 (no OffscreenCanvas): draw on the main thread.
  async function runImageMain(p) {
    const blob = new Blob([b64ToBytes(p.data_b64)], { type: imageMime(p.name) });
    const url = URL.createObjectURL(blob);
    try {
      const img = await new Promise(function (resolve, reject) {
        const im = new Image();
        im.onload = function () { resolve(im); };
        im.onerror = function () { reject(new Error('cannot decode image ' + p.name)); };
        im.src = url;
      });
      const size = targetSize(img.naturalWidth || img.width, img.naturalHeight || img.height, p.width, p.height);
      const tw = size[0], th = size[1];
      const canvas = document.createElement('canvas');
      canvas.width = tw;
      canvas.height = th;
      const ctx = canvas.getContext('2d');
      ctx.imageSmoothingEnabled = true;
      ctx.imageSmoothingQuality = 'high';
      if (p.format === 'jpeg') { ctx.fillStyle = '#ffffff'; ctx.fillRect(0, 0, tw, th); }
      ctx.drawImage(img, 0, 0, tw, th);
      function toBlob(mime) {
        return new Promise(function (resolve, reject) {
          canvas.toBlob(function (b) { if (b) resolve(b); else reject(new Error('canvas encode failed')); }, mime, p.quality);
        });
      }
      let fmt = p.format;
      let outBlob = null;
      try { outBlob = await toBlob(wantMime(fmt)); } catch (e) { outBlob = null; }
      if (!outBlob || (outBlob.type && outBlob.type !== wantMime(fmt))) {
        if (fmt !== 'png') { fmt = 'png'; outBlob = await toBlob('image/png'); }
      }
      if (!outBlob) throw new Error('canvas could not encode the image');
      const buf = new Uint8Array(await outBlob.arrayBuffer());
      return { name: p.name, output: outputName(p.name, tw, th, fmt), width: tw, height: th, format: fmt,
        mime: outBlob.type || wantMime(fmt), bytes: buf.length, data_b64: bytesToB64(buf) };
    } finally {
      URL.revokeObjectURL(url);
    }
  }

  // ── Task dispatch ─────────────────────────────────────────────────────
  async function runTask(task, env) {
    const p = task.payload || {};
    const op = p.op || task.job_type;
    if (op === 'hash') {
      const data = p.data_b64 !== undefined ? b64ToBytes(p.data_b64) : enc.encode(p.data || '');
      const res = { kind: p.kind || 'file', sha256: sha256Hex(data) };
      for (const k of ['name', 'part', 'parts', 'size', 'index']) if (p[k] !== undefined) res[k] = p[k];
      return res;
    }
    if (op === 'csv-parse' || op === 'json-parse') return runParse(p);
    if (op === 'text') return runText(p);
    if (op === 'gzip' || op === 'deflate') return runCompress(p, env);
    if (op === 'ai') return runAI(p, env);
    if (op === 'image') return runImageOffscreen(p);
    throw new Error('unknown task op ' + op);
  }

  return {
    runTask: runTask, runImageMain: runImageMain, sha256Hex: sha256Hex,
    bytesToB64: bytesToB64, b64ToBytes: b64ToBytes, csvParseRows: csvParseRows,
    splitLines: splitLines, tokenizeWords: tokenizeWords, fnv1a32: fnv1a32,
    processItems: processItems, classifyText: classifyText,
    loadDeflate: loadDeflate, loadInfer: loadInfer, outputName: outputName
  };
})();

if (typeof module !== 'undefined' && module.exports) module.exports = FluxJobs;
