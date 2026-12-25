/* Flux Compute dedicated task worker. Runs every chunk off the UI thread. */
importScripts('/compute/jobs.js');

let env = { model: null, deflate: null, infer: null, deflateError: '' };
let initPromise = null;

async function initWasm(msg) {
  env.model = msg.model || null;
  const jobs = [];
  jobs.push(FluxJobs.loadDeflate(msg.deflate_url || '/compute/wasm/deflate.wasm').then(function (e) {
    env.deflate = e;
  }).catch(function (e) {
    env.deflateError = String((e && e.message) || e);
  }));
  if (env.model) {
    jobs.push(FluxJobs.loadInfer(msg.infer_url || '/compute/wasm/infer.wasm', env.model).then(function (e) {
      env.infer = e;
    }).catch(function () { env.infer = null; }));
  }
  await Promise.all(jobs);
  return { type: 'ready', deflate: !!env.deflate, infer: !!env.infer, deflateError: env.deflateError };
}

self.onmessage = async function (ev) {
  const msg = ev.data || {};
  if (msg.type === 'init') {
    initPromise = initWasm(msg);
    try {
      const ready = await initPromise;
      self.postMessage(ready);
    } catch (e) {
      self.postMessage({ type: 'ready', deflate: false, infer: false, error: String((e && e.message) || e) });
    }
    return;
  }
  if (msg.type === 'task') {
    if (initPromise) { try { await initPromise; } catch (e) { /* reported above */ } }
    const t0 = (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
    try {
      const result = await FluxJobs.runTask(msg.task, env);
      const now = (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
      self.postMessage({ type: 'done', id: msg.task.id, result: result, ms: now - t0 });
    } catch (err) {
      self.postMessage({ type: 'fail', id: msg.task.id, error: String((err && err.message) || err) });
    }
  }
};
