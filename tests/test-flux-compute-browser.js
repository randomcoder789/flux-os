#!/usr/bin/env node
/* Flux Compute browser test: drives the worker page in Chromium at an
 * iPad-like viewport (768x1024, touch, iPad Safari user agent) and the host
 * dashboard. It starts its own flux-compute server, pairs a test device and
 * runs every job type through the worker page.
 *
 * Optional (needs Playwright + Chromium):
 *   npm i playwright && npx playwright install chromium
 *   NODE_PATH=$PWD/node_modules node tests/test-flux-compute-browser.js
 *
 * Set FLUX_COMPUTE_HEADED=1 to watch it. Not part of static-checks.sh.
 */
'use strict';
const path = require('path');
const fs = require('fs');
const os = require('os');
const net = require('net');
const crypto = require('crypto');
const zlib = require('zlib');
const { spawn, spawnSync } = require('child_process');

let chromium;
try {
  chromium = require('playwright').chromium;
} catch (e) {
  console.log('SKIP  playwright is not installed (npm i playwright)');
  process.exit(0);
}

const ROOT = path.resolve(__dirname, '..');
const CLI = path.join(ROOT, 'rootfs/usr/local/bin/flux-compute');
const PY = process.env.PYTHON || 'python3';
const PNG64 = 'iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAQElEQVR4nO3PwQmAQAAEsZXzYf8VW0Y4GEgDeba9Ozf7znaxAloBrYBWQCugFdAKaAW0AloBrYBWQCugFdAKaD9Ikxpvg1U9KQAAAABJRU5ErkJggg==';
const JPG64 = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAgAEADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD857Hwj0+T9K6Gx8I9Pk/SvSrHwj0+T9K6Gx8I9Pk/SsKGKPmsv4h29481sfCPT5P0robHwj0+T9K9KsfCPT5P0robHwj0+T9K+kw+LP0vL+IdvePNLHwj0+T9K6Gx8I9Pk/SvS7Hwj0+T9K6Gx8I9Pk/Svo8Piz9Ly/iHbU80sfCPT5P0robHwj0+T9K9KsfCPT5P0robHwj0+T9K+jw+K8z9Ly/iHbU8FsfCPT5P0robHwj0+T9K9LsfCPT5P0roLHwj0+T9K/mTD4rzP8hcv4h29481sfCPT5P0roLHwj0+T9K9LsfCPT5P0robHwj0+T9K+kw+LP0vL+IdvePNLHwj0+T9K6Gx8I9Pk/SvS7Hwj0+T9K6Gx8I9Pk/Svo6GKP0vL+IdvePNLHwj0+T9K6Cz8JrGu5lCqBkk8ACvSrPwmsa7mUKoGSTwAKzdRsG1FvJhUraqfTBc+p9vb/I8bijjrBcI4L6xiHzVZfBC+sn+kV1fTZXbSf6pk+cyrySUtOrP/9k=';

let passed = 0, failed = 0;
function ok(cond, label, extra) {
  if (cond) { passed++; console.log('PASS  ' + label); }
  else { failed++; console.log('FAIL  ' + label + (extra ? ': ' + extra : '')); }
}
function sha256(buf) { return crypto.createHash('sha256').update(buf).digest('hex'); }
function sleep(ms) { return new Promise(r => setTimeout(r, ms)); }
async function waitFor(fn, label, timeout = 30000, interval = 100) {
  const start = Date.now();
  let last;
  while (Date.now() - start < timeout) {
    try { last = await fn(); if (last) return last; } catch (e) { last = e; }
    await sleep(interval);
  }
  throw new Error('timeout waiting for ' + label + (last instanceof Error ? ': ' + last.message : ''));
}
function freePort() {
  return new Promise((resolve, reject) => {
    const s = net.createServer();
    s.listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => resolve(p)); });
    s.on('error', reject);
  });
}

(async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'flux-compute-browser-'));
  const port = await freePort();
  const base = `http://127.0.0.1:${port}`;
  const env = Object.assign({}, process.env, {
    FLUX_LINK_STATE: path.join(tmp, 'link'),
    FLUX_COMPUTE_STATE: path.join(tmp, 'compute'),
    FLUX_COMPUTE_PORT: String(port),
    FLUX_COMPUTE_URL: base
  });

  function cli(args, opts) {
    const r = spawnSync(PY, [CLI].concat(args), { env, encoding: 'utf8', timeout: 120000, ...opts });
    if (r.status !== 0) throw new Error(`flux-compute ${args.join(' ')} failed (${r.status}): ${r.stderr || r.stdout}`);
    return r;
  }
  async function api(method, p, body) {
    const res = await fetch(base + p, {
      method, headers: body !== undefined ? { 'Content-Type': 'application/json' } : {},
      body: body !== undefined ? JSON.stringify(body) : undefined
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(`${method} ${p}: HTTP ${res.status} ${data.error || ''}`);
    return data;
  }
  async function jobDone(id) {
    const d = await api('GET', `/compute/api/jobs/${id}`);
    return d.status === 'done' || d.status === 'failed' ? d : null;
  }
  async function waitJob(id, timeout = 30000) {
    return waitFor(async () => {
      const d = await api('GET', `/compute/api/jobs/${id}`);
      if (d.status === 'failed') throw new Error('job failed: ' + d.error);
      return d.status === 'done' ? d : null;
    }, 'job ' + id, timeout, 80);
  }
  function pairCode(name) {
    const out = cli(['pair', name]).stdout;
    const m = out.match(/Pairing code:\s*(\d{6})/);
    if (!m) throw new Error('no pairing code in: ' + out);
    return m[1];
  }

  // ── Test data ──────────────────────────────────────────────────────────
  const hashBuf = Buffer.alloc(300000);
  for (let i = 0; i < hashBuf.length; i++) hashBuf[i] = (i * 31 + (i >> 8) * 7) & 255;
  fs.writeFileSync(path.join(tmp, 'hash.bin'), hashBuf);
  const bigBuf = Buffer.alloc(350000);
  const phrase = Buffer.from('flux compute compresses repeated text well! 0123456789\n');
  for (let i = 0; i < bigBuf.length; i++) bigBuf[i] = phrase[i % phrase.length];
  fs.writeFileSync(path.join(tmp, 'big.dat'), bigBuf);
  const csvRows = [];
  for (let i = 1; i <= 30; i++) {
    const dept = i % 2 === 0 ? 'eng' : 'sales';
    const name = i === 4 ? '"Smith, John"' : (i === 7 ? '"Line\nBreak"' : `User ${i}`);
    csvRows.push({ id: i, name: i === 4 ? 'Smith, John' : (i === 7 ? 'Line\nBreak' : `User ${i}`), dept, score: i * 3 });
  }
  const csvText = 'id,name,dept,score\n' + csvRows.map(r => {
    let n = r.name;
    if (/[",\n]/.test(n)) n = '"' + n.replace(/"/g, '""') + '"';
    return [r.id, n, r.dept, r.score].join(',');
  }).join('\n') + '\n';
  fs.writeFileSync(path.join(tmp, 'data.csv'), csvText);
  const jsonRows = [];
  for (let i = 1; i <= 24; i++) jsonRows.push({ id: i, name: `Item ${i}`, dept: i % 2 === 0 ? 'eng' : 'sales', score: i * 2, note: i % 5 === 0 ? 'keep me' : 'skip' });
  fs.writeFileSync(path.join(tmp, 'data.json'), JSON.stringify(jsonRows));
  fs.writeFileSync(path.join(tmp, 'data.jsonl'), jsonRows.slice(0, 12).map(r => JSON.stringify(r)).join('\n') + '\n');
  const textLines = [];
  for (let i = 0; i < 160; i++) {
    textLines.push(i % 7 === 0 ? 'The quick brown fox jumps over the lazy dog' : `Line ${i} running and walking with words ${i % 5}`);
  }
  textLines.push('The quick brown fox jumps over the lazy dog');
  const textText = textLines.join('\n') + '\n';
  fs.writeFileSync(path.join(tmp, 'text.txt'), textText);
  fs.writeFileSync(path.join(tmp, 'diff_a.txt'), 'alpha\nbravo\ncharlie\ndelta\necho\nfoxtrot\ngolf\nhotel\nindia\njuliet\n');
  fs.writeFileSync(path.join(tmp, 'diff_b.txt'), 'alpha\nbravo\nCHARLIE\ndelta\necho\nnew line\nfoxtrot\ngolf\nhotel\nindia\njuliet\nkilo\n');
  fs.writeFileSync(path.join(tmp, 'pic.png'), Buffer.from(PNG64, 'base64'));
  fs.writeFileSync(path.join(tmp, 'photo.jpg'), Buffer.from(JPG64, 'base64'));
  const aiLines = [
    'The app is fast and easy to use',
    'It crashes every time I open it',
    'Great battery life and a lovely screen',
    'The update is slow and broken',
    'Helpful support solved my problem quickly',
    'A terrible experience and a waste of money'
  ];
  fs.writeFileSync(path.join(tmp, 'ai.txt'), aiLines.join('\n') + '\n');

  let server = null;
  function startServer(hostWorkers) {
    const log = fs.openSync(path.join(tmp, `serve-${hostWorkers}.log`), 'w');
    const proc = spawn(PY, [CLI, 'serve', '--port', String(port), '--host', '127.0.0.1', '--host-workers', String(hostWorkers)], { env, stdio: ['ignore', log, log] });
    return proc;
  }
  async function stopServer(proc) {
    if (!proc) return;
    proc.kill('SIGTERM');
    await waitFor(() => proc.exitCode !== null || proc.killed, 'server stop', 5000, 100).catch(() => {});
    try { proc.kill('SIGKILL'); } catch (e) {}
  }

  let browser = null;
  const pageErrors = [];
  const consoleErrors = [];
  let modelRequests = 0;
  try {
    server = startServer(0);
    await waitFor(async () => (await fetch(base + '/compute/api/status')).ok, 'server start', 15000);

    browser = await chromium.launch({ args: ['--no-sandbox', '--disable-dev-shm-usage'], headless: process.env.FLUX_COMPUTE_HEADED !== '1' });
    const ipadUA = 'Mozilla/5.0 (iPad; CPU OS 16_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.7 Mobile/15E148 Safari/604.1';
    const ipadCtx = await browser.newContext({
      viewport: { width: 768, height: 1024 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, userAgent: ipadUA
    });
    const watch = (p) => {
      p.on('pageerror', e => pageErrors.push(String(e)));
      p.on('console', m => { if (m.type() === 'error') consoleErrors.push(m.text()); });
      p.on('request', r => { if (new URL(r.url()).pathname === '/compute/model.json') modelRequests++; });
    };

    // ── Pair and connect the iPad-sized worker page ──────────────────────
    const code1 = pairCode('iPad-Browser');
    const worker = await ipadCtx.newPage();
    watch(worker);
    await worker.goto(`${base}/compute/worker?code=${code1}&name=iPad-Browser`);
    ok(await worker.isVisible('#pairCard'), 'worker page shows the pair card for a QR/code link');
    ok((await worker.inputValue('#codeInput')) === code1, 'worker page prefills the pairing code from the URL');
    ok((await worker.inputValue('#nameInput')) === 'iPad-Browser', 'worker page prefills the device name');
    await worker.click('#pairBtn');
    await waitFor(() => worker.isVisible('#workCard'), 'worker card visible after pairing');
    await waitFor(async () => {
      const st = await api('GET', '/compute/api/status');
      const w = st.workers.find(x => x.name === 'iPad-Browser');
      return w && w.connected && w.status === 'idle' && w.meta && w.meta.features && w.meta.features.model_cached;
    }, 'iPad-Browser connected with features');
    const pairedStatus = await api('GET', '/compute/api/status');
    const w0 = pairedStatus.workers.find(x => x.name === 'iPad-Browser');
    ok(w0.meta.features.wasm === true && w0.meta.features.workers === true && w0.meta.features.offscreen === true,
      'worker reports WASM, Web Workers and OffscreenCanvas features', JSON.stringify(w0.meta.features));
    ok(w0.meta.ios === '16.7', 'worker reports iPadOS 16.7 from the user agent', String(w0.meta.ios));
    ok((await worker.textContent('#connPill')).trim() === 'Connected', 'worker page shows Connected');
    await waitFor(async () => (await worker.textContent('#modelNote')).includes('cached'), 'model cached note');
    const ui = await worker.evaluate(() => ({
      overflow: document.documentElement.scrollWidth > window.innerWidth + 1,
      width: window.innerWidth, height: window.innerHeight,
      note: document.querySelector('.note').innerText,
      cachedModel: !!localStorage.getItem('flux-compute-model'),
      pair: JSON.parse(localStorage.getItem('flux-compute-pair') || 'null')
    }));
    ok(!ui.overflow, 'worker page fits the 768px iPad viewport without sideways scroll');
    ok(ui.note.includes('Keep the screen on and the iPad plugged in'), 'worker page shows the keep-awake and plugged-in note');
    ok(ui.cachedModel && ui.pair && ui.pair.device === 'iPad-Browser' && ui.pair.token.length >= 16, 'pairing token and model are stored on the device');
    ok(modelRequests === 1, 'worker fetched the AI model once and cached it', 'requests=' + modelRequests);
    if (process.env.FLUX_COMPUTE_SCREENSHOT_DIR) {
      fs.mkdirSync(process.env.FLUX_COMPUTE_SCREENSHOT_DIR, { recursive: true });
      await worker.screenshot({ path: path.join(process.env.FLUX_COMPUTE_SCREENSHOT_DIR, 'worker.png'), fullPage: true });
    }
    const rememberFirstTasks = w0.tasks_done || 0;

    // ── hash (multi-chunk file + strings) through the worker ─────────────
    const hashOut = path.join(tmp, 'hash.json');
    cli(['run', 'hash', path.join(tmp, 'hash.bin'), '--chunk-size', '100000', '--out', hashOut]);
    const hashRes = JSON.parse(fs.readFileSync(hashOut, 'utf8'));
    const hf = hashRes.files[0];
    const parts = [];
    for (let i = 0; i < 3; i++) parts.push(sha256(hashBuf.subarray(i * 100000, (i + 1) * 100000)));
    ok(hf.size === 300000 && hf.sha256_parts && hf.sha256_parts.length === 3 && hf.sha256_parts.every((p, i) => p === parts[i]),
      'hash: 3 worker chunks give the right SHA-256 per chunk');
    ok(hf.sha256_combined === sha256(Buffer.concat(parts.map(h => Buffer.from(h, 'hex')))),
      'hash: combined digest of chunk hashes is correct');
    let st = await api('GET', '/compute/api/status');
    let hj = st.jobs.find(j => j.type === 'hash' && j.total === 3 && j.status === 'done');
    ok(hj && hj.device_chunks === 3 && hj.host_chunks === 0 && hj.duplicates_ignored === 0,
      'hash job ran all chunks on the iPad worker (host workers off)', JSON.stringify(hj && { d: hj.device_chunks, h: hj.host_chunks }));
    const hashTextOut = path.join(tmp, 'hashtext.json');
    cli(['run', 'hash', '--text', 'hello', '--text', 'world', '--out', hashTextOut]);
    const ht = JSON.parse(fs.readFileSync(hashTextOut, 'utf8'));
    ok(ht.texts.length === 2 && ht.texts[0].sha256 === sha256('hello') && ht.texts[1].sha256 === sha256('world'),
      'hash: strings are hashed correctly by the worker');
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Browser');
      return w.tasks_done >= rememberFirstTasks + 5 && Object.keys(w.work).includes('bytes') && w.last_seen > 0 && Object.keys(w.speed).length > 0;
    }, 'worker stats: tasks, work done, speed and last seen');
    const wStats = (await api('GET', '/compute/api/status')).workers.find(x => x.name === 'iPad-Browser');
    ok(wStats.tasks_done >= rememberFirstTasks + 5 && wStats.work.bytes >= 300000 && wStats.speed.bytes > 0 && wStats.last_seen > 0,
      'host shows worker tasks done, work done, speed and last seen', JSON.stringify({ tasks: wStats.tasks_done, work: wStats.work, speed: wStats.speed }));

    // ── csv-parse ─────────────────────────────────────────────────────────
    const csvOut = path.join(tmp, 'csv.json');
    cli(['run', 'csv-parse', path.join(tmp, 'data.csv'), '--filter', 'dept=eng', '--transform', 'name=upper', '--select', 'name,score', '--chunk-size', '160', '--out', csvOut]);
    const csvRes = JSON.parse(fs.readFileSync(csvOut, 'utf8'));
    const wantCsv = csvRows.filter(r => r.dept === 'eng').map(r => ({ name: r.name.toUpperCase(), score: String(r.score) }));
    ok(JSON.stringify(csvRes.rows) === JSON.stringify(wantCsv), 'csv-parse: quoted commas/newlines, filter, transform and select match', JSON.stringify(csvRes.rows.slice(0, 2)));
    st = await api('GET', '/compute/api/status');
    const cj = st.jobs.find(j => j.type === 'csv-parse' && j.status === 'done');
    ok(cj && cj.total > 1 && cj.device_chunks === cj.total, 'csv-parse split the file into multiple worker chunks', `total=${cj && cj.total}`);

    // ── json-parse (array + JSON Lines) ───────────────────────────────────
    const jsonOut = path.join(tmp, 'json.json');
    cli(['run', 'json-parse', path.join(tmp, 'data.json'), '--filter', 'dept=sales', '--select', 'name,score', '--chunk-size', '240', '--out', jsonOut]);
    const jsonRes = JSON.parse(fs.readFileSync(jsonOut, 'utf8'));
    const wantJson = jsonRows.filter(r => r.dept === 'sales').map(r => ({ name: r.name, score: r.score }));
    ok(JSON.stringify(jsonRes.items) === JSON.stringify(wantJson), 'json-parse: JSON array filter and select match', `got ${jsonRes.items.length} want ${wantJson.length}`);
    const jsonlOut = path.join(tmp, 'jsonl.json');
    cli(['run', 'json-parse', path.join(tmp, 'data.jsonl'), '--transform', 'name=lower', '--chunk-size', '200', '--out', jsonlOut]);
    const jsonlRes = JSON.parse(fs.readFileSync(jsonlOut, 'utf8'));
    ok(jsonlRes.count === 12 && jsonlRes.items[0].name === 'item 1' && jsonlRes.items[11].id === 12, 'json-parse: JSON Lines transform works');

    // ── text processing ───────────────────────────────────────────────────
    const wcOut = path.join(tmp, 'wc.json');
    cli(['run', 'text', path.join(tmp, 'text.txt'), '--op', 'wordcount', '--chunk-size', '500', '--out', wcOut]);
    const wcRes = JSON.parse(fs.readFileSync(wcOut, 'utf8'));
    const wantTokens = textLines.join('\n').toLowerCase().match(/[\p{L}\p{N}']+/gu);
    const wantCounts = {};
    for (const t of wantTokens) wantCounts[t] = (wantCounts[t] || 0) + 1;
    ok(wcRes.words === wantTokens.length && wcRes.unique === Object.keys(wantCounts).length && wcRes.counts.fox === wantCounts.fox,
      'text wordcount: totals and per-word counts match across chunks', JSON.stringify({ words: wcRes.words, want: wantTokens.length }));
    const dedupeOut = path.join(tmp, 'dedupe.json');
    cli(['run', 'text', path.join(tmp, 'text.txt'), '--op', 'dedupe', '--chunk-size', '300', '--out', dedupeOut]);
    const dedupeRes = JSON.parse(fs.readFileSync(dedupeOut, 'utf8'));
    const wantUnique = Array.from(new Set(textLines));
    ok(JSON.stringify(dedupeRes.lines) === JSON.stringify(wantUnique) && dedupeRes.count === wantUnique.length,
      'text dedupe: unique lines keep order across chunks');
    const rxOut = path.join(tmp, 'regex.json');
    cli(['run', 'text', path.join(tmp, 'text.txt'), '--op', 'regex', '--pattern', '[A-Za-z]+ing\\b', '--chunk-size', '400', '--out', rxOut]);
    const rxRes = JSON.parse(fs.readFileSync(rxOut, 'utf8'));
    const wantMatches = textLines.join('\n').match(/[A-Za-z]+ing\b/g) || [];
    ok(rxRes.count === wantMatches.length && rxRes.matches.join(',') === wantMatches.join(','), 'text regex: matches match across chunks', `got ${rxRes.count} want ${wantMatches.length}`);
    const diffOut = path.join(tmp, 'diff.json');
    cli(['run', 'text', path.join(tmp, 'diff_a.txt'), path.join(tmp, 'diff_b.txt'), '--op', 'diff', '--out', diffOut]);
    const diffRes = JSON.parse(fs.readFileSync(diffOut, 'utf8'));
    ok(!diffRes.identical && diffRes.added === 3 && diffRes.removed === 1 && diffRes.diff.includes('-charlie') && diffRes.diff.includes('+CHARLIE') && diffRes.diff.includes('+new line') && diffRes.diff.includes('+kilo'),
      'text diff: added and removed lines are correct', JSON.stringify({ added: diffRes.added, removed: diffRes.removed }));
    const diffSameOut = path.join(tmp, 'diffsame.json');
    cli(['run', 'text', path.join(tmp, 'diff_a.txt'), path.join(tmp, 'diff_a.txt'), '--op', 'diff', '--out', diffSameOut]);
    const diffSame = JSON.parse(fs.readFileSync(diffSameOut, 'utf8'));
    ok(diffSame.identical && diffSame.added === 0 && diffSame.removed === 0, 'text diff: identical files report no changes');

    // ── image: worker OffscreenCanvas path ────────────────────────────────
    const imgDir = path.join(tmp, 'resized');
    cli(['run', 'image', path.join(tmp, 'pic.png'), path.join(tmp, 'photo.jpg'), '--width', '32', '--format', 'jpeg', '--out', imgDir]);
    const outJpg = path.join(imgDir, 'pic-32x16.jpg');
    const outJpg2 = path.join(imgDir, 'photo-32x16.jpg');
    const jpg1 = fs.readFileSync(outJpg);
    ok(fs.existsSync(outJpg2) && jpg1[0] === 0xff && jpg1[1] === 0xd8 && jpg1.length > 200, 'image: worker resized PNG and JPEG to 32x16 JPEG (OffscreenCanvas)', `bytes=${jpg1.length}`);
    const imgRes = JSON.parse(fs.readFileSync(path.join(imgDir, 'result.json'), 'utf8'));
    ok(imgRes.count === 2 && imgRes.images.every(i => i.width === 32 && i.height === 16 && i.format === 'jpeg'),
      'image: result lists output sizes and format');
    const webpDir = path.join(tmp, 'webp');
    cli(['run', 'image', path.join(tmp, 'pic.png'), '--width', '16', '--format', 'webp', '--out', webpDir]);
    const webpRes = JSON.parse(fs.readFileSync(path.join(webpDir, 'result.json'), 'utf8'));
    const webpFile = webpRes.images[0].output;
    const webpBuf = fs.readFileSync(path.join(webpDir, webpFile));
    ok(webpRes.images[0].format === 'webp' && webpBuf.subarray(0, 4).toString() === 'RIFF' && webpBuf.subarray(8, 12).toString() === 'WEBP',
      'image: worker converts PNG to WebP', JSON.stringify({ file: webpFile, bytes: webpBuf.length }));

    // ── gzip and deflate via WASM in the worker ──────────────────────────
    const gzPath = path.join(tmp, 'big.dat.gz');
    cli(['run', 'gzip', path.join(tmp, 'big.dat'), '--chunk-size', '120000', '--out', gzPath]);
    const gzBuf = fs.readFileSync(gzPath);
    ok(zlib.gunzipSync(gzBuf).equals(bigBuf), 'gzip: WASM-compressed chunks join into a valid .gz file', `bytes=${gzBuf.length}`);
    const zPath = path.join(tmp, 'big.dat.zlib');
    cli(['run', 'deflate', path.join(tmp, 'big.dat'), '--chunk-size', '120000', '--out', zPath]);
    const zBuf = fs.readFileSync(zPath);
    ok(zlib.inflateSync(zBuf).equals(bigBuf), 'deflate: WASM-compressed chunks join into a valid zlib file', `bytes=${zBuf.length}`);
    st = await api('GET', '/compute/api/status');
    const gzJob = st.jobs.find(j => j.type === 'gzip' && j.status === 'done');
    const dfJob = st.jobs.find(j => j.type === 'deflate' && j.status === 'done');
    ok(gzJob && gzJob.total === 3 && gzJob.device_chunks === 3 && gzBuf.length < bigBuf.length, 'gzip job ran 3 WASM chunks on the worker');
    ok(dfJob && dfJob.total === 3 && dfJob.device_chunks === 3 && zBuf.length < bigBuf.length, 'deflate job ran 3 WASM chunks on the worker');

    // ── AI classifier in WASM with the cached model ───────────────────────
    const aiOut = path.join(tmp, 'ai.json');
    cli(['run', 'ai', path.join(tmp, 'ai.txt'), '--out', aiOut]);
    const aiRes = JSON.parse(fs.readFileSync(aiOut, 'utf8'));
    const wantLabels = ['positive', 'negative', 'positive', 'negative', 'positive', 'negative'];
    ok(aiRes.count === 6 && aiRes.items.every((it, i) => it.label === wantLabels[i] && typeof it.prob === 'number'),
      'ai: tiny WASM classifier labels all six held-out sentences', JSON.stringify(aiRes.items.map(i => i.label)));
    ok(aiRes.model === 'flux-sentiment-tiny' && aiRes.model_version === '1.0.0', 'ai: result names the model and version');
    const aiStatus = (await api('GET', '/compute/api/status')).workers.find(x => x.name === 'iPad-Browser');
    ok(aiStatus.meta.features.model_cached === true, 'host sees the model flagged as cached on the device');

    // ── Model stays cached after a reload ────────────────────────────────
    await worker.reload();
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Browser');
      return w && w.connected && w.status === 'idle';
    }, 'worker reconnects after reload');
    await waitFor(async () => (await worker.textContent('#modelNote')).includes('cached'), 'cached model note after reload');
    ok(modelRequests === 1, 'reload reuses the cached model without downloading it again', 'requests=' + modelRequests);
    const oldAiOut = path.join(tmp, 'ai2.json');
    cli(['run', 'ai', '--text', 'I love this app', '--text', 'This update is terrible and slow', '--out', oldAiOut]);
    const ai2 = JSON.parse(fs.readFileSync(oldAiOut, 'utf8'));
    ok(ai2.items[0].label === 'positive' && ai2.items[1].label === 'negative', 'ai: cached model still classifies after reload');

    // ── Hidden tab / locked screen: pause, then resume ───────────────────
    await worker.evaluate(() => {
      Object.defineProperty(document, 'hidden', { configurable: true, get: () => true });
      document.dispatchEvent(new Event('visibilitychange'));
    });
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Browser');
      return w && w.status === 'paused';
    }, 'host marks worker paused when the tab is hidden');
    ok((await worker.textContent('#connPill')).trim() === 'Paused', 'worker page shows Paused when hidden');
    ok((await worker.textContent('#workState')).includes('screen locked') || (await worker.textContent('#workState')).includes('hidden'),
      'worker page explains why it paused');
    const pausedOut = cli(['run', 'hash', '--text', 'paused then resumed', '--no-wait']).stdout;
    const pausedId = (pausedOut.match(/queued (\S+):/) || [])[1];
    ok(!!pausedId, 'CLI --no-wait prints the job id', pausedOut.trim());
    await sleep(1200);
    const pausedJob = await api('GET', `/compute/api/jobs/${pausedId}`);
    ok(pausedJob.status === 'running' && pausedJob.done === 0 && pausedJob.pending === 1 && pausedJob.running === 0,
      'no chunks are sent to a paused worker', JSON.stringify({ status: pausedJob.status, pending: pausedJob.pending, running: pausedJob.running }));
    await worker.evaluate(() => {
      Object.defineProperty(document, 'hidden', { configurable: true, get: () => false });
      document.dispatchEvent(new Event('visibilitychange'));
    });
    const resumedJob = await waitJob(pausedId);
    ok(resumedJob.status === 'done' && resumedJob.device_chunks === 1, 'worker resumes and completes the queued chunk when visible again');
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Browser');
      return w && w.status === 'idle';
    }, 'worker idle after resume');
    const wakeText = await worker.textContent('#wakeNote');
    ok(/wake lock/i.test(wakeText), 'worker page reports screen wake lock state', wakeText.trim());

    // ── Fallback without OffscreenCanvas: main-thread canvas resize ───────
    const code2 = pairCode('iPad-Fallback');
    const fbCtx = await browser.newContext({
      viewport: { width: 768, height: 1024 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, userAgent: ipadUA
    });
    const fb = await fbCtx.newPage();
    watch(fb);
    await fb.goto(`${base}/compute/worker?code=${code2}&name=iPad-Fallback&no_offscreen=1`);
    await fb.click('#pairBtn');
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Fallback');
      return w && w.connected && w.status === 'idle' && w.meta && w.meta.features && w.meta.features.model_cached;
    }, 'fallback worker connected');
    const fbW = (await api('GET', '/compute/api/status')).workers.find(x => x.name === 'iPad-Fallback');
    ok(fbW.meta.features.offscreen === false, 'worker reports no OffscreenCanvas with ?no_offscreen=1');
    await worker.close();
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Browser');
      return w && !w.connected;
    }, 'first worker offline after closing its page');
    const fbDir = path.join(tmp, 'fallback');
    cli(['run', 'image', path.join(tmp, 'pic.png'), '--width', '24', '--format', 'png', '--out', fbDir]);
    const fbOut = path.join(fbDir, 'pic-24x12.png');
    const fbPng = fs.readFileSync(fbOut);
    const fbW2 = fbPng.readUInt32BE(16), fbH2 = fbPng.readUInt32BE(20);
    ok(fbPng.subarray(1, 4).toString() === 'PNG' && fbW2 === 24 && fbH2 === 12, 'image: main-thread canvas fallback resizes and encodes PNG', `${fbW2}x${fbH2}`);
    st = await api('GET', '/compute/api/status');
    const fbJob = st.jobs.find(j => j.type === 'image' && j.status === 'done' && j.device_chunks === 1 && j.host_chunks === 0);
    ok(fbJob && fbJob.total === 1, 'fallback image job ran on the fallback worker');

    // Stored pairing reconnects automatically on reload
    await fb.reload();
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Fallback');
      return w && w.connected && w.status === 'idle';
    }, 'stored pairing reconnects on reload');
    ok((await fb.textContent('#deviceTitle')).trim() === 'iPad-Fallback', 'reload reuses the stored pairing');

    // ── Host dashboard at desktop size ───────────────────────────────────
    const hostCtx = await browser.newContext({ viewport: { width: 1280, height: 900 } });
    const host = await hostCtx.newPage();
    watch(host);
    await host.goto(`${base}/compute`);
    await waitFor(async () => (await host.textContent('#devicesBody')).includes('iPad-Fallback'), 'host page lists the iPad');
    const hostText = await host.evaluate(() => document.body.innerText);
    ok(hostText.includes('Speed comparison') && hostText.includes('Connected iPads') && hostText.includes('Run a job') && hostText.includes('Queue and jobs'),
      'host page shows devices, queue, submit form and speed comparison');
    ok(hostText.includes('iPad-Fallback') && hostText.includes('Offline'), 'host page shows both the connected and offline iPad');
    await host.click('.pairNew');
    await waitFor(async () => (await host.textContent('.pairCode')).trim().length === 6, 'host page shows a pairing code');
    const pairUrl = await host.textContent('.pairUrl');
    ok(/\/compute\/worker\?code=\d{6}/.test(pairUrl), 'host page shows the worker URL with the code');
    const qrPresent = await host.evaluate(() => !!document.querySelector('.qr svg') || document.body.innerText.includes('No QR code'));
    ok(qrPresent, 'host page shows a QR code or a plain note when qrencode is missing');

    const pausedBefore = (await api('GET', '/compute/api/status')).paused;
    await host.click('#pauseBtn');
    await waitFor(async () => (await api('GET', '/compute/api/status')).paused === !pausedBefore, 'host Pause button works');
    await waitFor(async () => (await host.textContent('#runPill')).trim() === 'Paused', 'host page shows the Paused state');
    ok((await host.textContent('#pauseBtn')).trim() === 'Start', 'host Pause button turns into Start');
    await host.click('#pauseBtn');
    await waitFor(async () => (await api('GET', '/compute/api/status')).paused === pausedBefore, 'host Start button works');
    await waitFor(async () => (await host.textContent('#runPill')).trim() === 'Running', 'host page shows the Running state');
    ok((await host.textContent('#pauseBtn')).trim() === 'Pause', 'host Start button turns back into Pause');

    // Drag and drop a file onto the host page and run it
    await host.selectOption('#jobType', 'hash');
    await host.evaluate(() => {
      const dt = new DataTransfer();
      dt.items.add(new File(['hello from web\n'], 'web.txt', { type: 'text/plain' }));
      const zone = document.getElementById('dropZone');
      zone.dispatchEvent(new DragEvent('dragover', { bubbles: true, cancelable: true, dataTransfer: dt }));
      zone.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dt }));
    });
    await waitFor(async () => (await host.textContent('#fileList')).includes('web.txt'), 'dropped file appears in the host page');
    await host.click('#runBtn');
    const webJob = await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      return s.jobs.find(j => j.name === 'web.txt' && j.status === 'done');
    }, 'web-submitted hash job completes');
    const webRes = await api('GET', `/compute/api/jobs/${webJob.id}/result`);
    ok(webRes.files && webRes.files[0].sha256 === sha256('hello from web\n'), 'drag-and-drop job on the host page gives the right SHA-256');
    await waitFor(async () => (await host.textContent('#jobsBody')).includes('web.txt'), 'job appears in the host job list');
    await waitFor(async () => (await host.textContent('#speedBody')).includes('With iPads'), 'speed comparison shows the latest job');
    const hostOverflow = await host.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
    ok(!hostOverflow, 'host page fits a 1280px window without sideways scroll');
    if (process.env.FLUX_COMPUTE_SCREENSHOT_DIR) {
      await host.screenshot({ path: path.join(process.env.FLUX_COMPUTE_SCREENSHOT_DIR, 'host.png'), fullPage: true });
    }

    // ── Combined host + iPad run and measured bench ───────────────────────
    await stopServer(server);
    server = startServer(2);
    await waitFor(async () => (await fetch(base + '/compute/api/status')).ok, 'server restart with host workers');
    await waitFor(async () => {
      const s = await api('GET', '/compute/api/status');
      const w = s.workers.find(x => x.name === 'iPad-Fallback');
      return w && w.connected && w.status === 'idle';
    }, 'iPad worker reconnects to the restarted server', 20000);
    const benchOut = cli(['bench', '--size', '1', '--chunk-size', '262144']).stdout;
    const hm = benchOut.match(/Host alone \(measured\):\s+([\d.]+) s/);
    const wm = benchOut.match(/With iPads \(measured\):\s+([\d.]+) s/);
    st = await api('GET', '/compute/api/status');
    ok(hm && wm && st.bench && st.bench.host_alone_seconds > 0 && st.bench.with_devices_seconds > 0,
      'bench measures host alone and with-iPads times', benchOut.trim().replace(/\n/g, ' | '));
    ok(st.bench && st.bench.device_chunks >= 1 && st.bench.host_chunks >= 1,
      'bench shows both the iPad and the PC doing chunks', JSON.stringify(st.bench));
    ok(st.totals.host_chunks > 0 && st.totals.device_chunks > 0, 'combined totals show host and iPad chunks');
    await waitFor(async () => (await host.textContent('#speedBody')).includes('Host alone (measured)'), 'host page shows the measured speed comparison');
    await waitFor(async () => (await host.textContent('#speedBody')).includes('Speedup'), 'host page shows the speedup', 6000);
    ok(true, 'host page shows the speedup');

    // ── Unpaired/revoked token is rejected by the WebSocket ───────────────
    const badRes = await fetch(`${base}/compute/ws?device=iPad-Fallback&token=wrongtoken`);
    ok(badRes.status === 403, 'WebSocket rejects a wrong device token', 'HTTP ' + badRes.status);
    const pairBad = await fetch(`${base}/compute/api/pair`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ code: '000000', name: 'evil' }) });
    ok(pairBad.status === 403, 'pairing rejects a wrong code', 'HTTP ' + pairBad.status);

    ok(pageErrors.length === 0, 'no uncaught page errors in the browser', pageErrors.join(' | '));
    if (consoleErrors.length) console.log('INFO  console errors: ' + consoleErrors.slice(0, 5).join(' | '));
    // Expected noise: the deliberate bad-token/bad-code calls, and the worker
    // reconnecting while the test restarts the server.
    const expectedConsoleErrors = consoleErrors.filter(t =>
      !/Failed to load resource/.test(t) && !/WebSocket connection to .* failed/.test(t));
    ok(expectedConsoleErrors.length === 0, 'no unexpected console errors', expectedConsoleErrors.slice(0, 4).join(' | '));
  } catch (e) {
    failed++;
    console.log('FAIL  browser test aborted: ' + (e && e.stack ? e.stack.split('\n').slice(0, 4).join(' | ') : e));
  } finally {
    try { if (browser) await browser.close(); } catch (e) {}
    await stopServer(server);
    try { fs.rmSync(tmp, { recursive: true, force: true }); } catch (e) {}
  }
  console.log(`\nFlux Compute browser test: ${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
