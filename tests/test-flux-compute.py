#!/usr/bin/env python3
"""Flux Compute tests: scheduler, every job type, pairing and a live HTTP/WebSocket run.

Runs with plain Python 3.11+ and no third-party packages (Pillow is optional
and only enables the host image checks). Prints PASS/FAIL lines and exits 1
on any failure. The Chromium/iPad viewport test lives in
tests/test-flux-compute-browser.js.
"""
from __future__ import annotations

import base64
import gzip
import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import urllib.error
import urllib.parse
import urllib.request
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOME = ROOT / "rootfs/usr/share/flux/compute"
CLI = ROOT / "rootfs/usr/local/bin/flux-compute"
LINK_CLI = ROOT / "rootfs/usr/local/bin/flux-link"
sys.path.insert(0, str(HOME))
import jobops  # noqa: E402
import scheduler  # noqa: E402

PASS = 0
FAIL = 0
SKIP = 0
PNG64 = ("iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAQElEQVR4nO3PwQmAQAAEsZXzYf8VW0Y4GEgDeba9Ozf7znaxAloBrYBWQCugFdAKaAW0AloBrYBWQCugFdAKaD9Ikxpvg1U9KQAAAABJRU5ErkJggg==")


def check(cond, label: str, extra: str = "") -> bool:
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"PASS  {label}", flush=True)
    else:
        FAIL += 1
        print(f"FAIL  {label}" + (f": {extra}" if extra else ""), file=sys.stderr, flush=True)
    return bool(cond)


def skip(label: str, why: str) -> None:
    global SKIP
    SKIP += 1
    print(f"SKIP  {label}: {why}")


def section(title: str) -> None:
    print(f"\n-- {title}")


def run_section(fn) -> None:
    section(fn.__name__.replace("test_", "").replace("_", " "))
    try:
        fn()
    except Exception as exc:  # keep going so one crash does not hide the rest
        tb = traceback.format_exc().strip().splitlines()
        check(False, f"{fn.__name__} aborted", f"{exc} ({tb[-3].strip() if len(tb) > 2 else ''})")


class FakeClock:
    def __init__(self, t: float = 1000.0):
        self.t = float(t)

    def __call__(self) -> float:
        return self.t

    def advance(self, seconds: float) -> float:
        self.t += seconds
        return self.t


class Finalizer:
    def __init__(self):
        self.calls = []

    def __call__(self, job, results):
        self.calls.append((job["id"], list(results)))
        vals = [r["v"] for r in results if isinstance(r, dict) and "v" in r]
        return {"vals": vals, "n": len(results)}, []


def make_sched(clock=None, host_workers=0, **kw):
    clock = clock or FakeClock()
    fin = Finalizer()
    s = scheduler.Scheduler(clock=clock, finalizer=fin, host_workers=host_workers, **kw)
    return s, clock, fin


def tasks_payload(n: int, cost: float = 10.0, unit: str = "bytes"):
    return [{"payload": {"v": i}, "cost": cost, "unit": unit} for i in range(n)]


# ── Scheduler ───────────────────────────────────────────────────────────────

def test_scheduler_chunking():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        big = td / "big.bin"
        big.write_bytes(bytes(range(256)) * 40)  # 10240 bytes
        tasks = jobops.plan_job("hash", {"chunk_size": 4096}, [{"name": "big.bin", "path": str(big)}])
        check([t["index"] for t in tasks] == [0, 1, 2] and [t["cost"] for t in tasks] == [4096, 4096, 2048],
              "hash plans 3 chunks with the right sizes", str([t["cost"] for t in tasks]))
        check(all(t["unit"] == "bytes" and t["payload"]["parts"] == 3 for t in tasks), "hash chunk payloads carry part counts")
        small = td / "small.txt"
        small.write_bytes(b"abc")
        one = jobops.plan_job("hash", {"texts": ["hello", "world"], "chunk_size": 8 * 1024 * 1024}, [{"name": "small.txt", "path": str(small)}])
        check(len(one) == 3 and one[0]["payload"]["kind"] == "file" and one[1]["payload"]["kind"] == "string"
              and one[2]["payload"]["data"] == "world", "hash keeps small files whole and adds string tasks")

        csv = td / "rows.csv"
        csv.write_text("id,name\n" + "".join(f"{i},name {i}\n" for i in range(60)), encoding="utf-8")
        ct = jobops.plan_job("csv-parse", {"chunk_size": 120, "filter": "id=3"}, [{"name": "rows.csv", "path": str(csv)}])
        check(len(ct) >= 3 and all(t["payload"]["header"] == ["id", "name"] for t in ct),
              "csv-parse splits a CSV into several chunks with the header", f"chunks={len(ct)}")
        check(all(t["payload"]["opts"]["filter"] == {"col": "id", "value": "3"} for t in ct),
              "csv-parse puts the parsed filter in each chunk")

        arr = td / "arr.json"
        arr.write_text(json.dumps([{"id": i, "name": f"n{i}"} for i in range(50)]), encoding="utf-8")
        jt = jobops.plan_job("json-parse", {"chunk_size": 120}, [{"name": "arr.json", "path": str(arr)}])
        check(len(jt) >= 2 and all(t["payload"]["op"] == "json-parse" for t in jt), "json-parse splits a JSON array into chunks")

        jl = td / "rows.jsonl"
        jl.write_text("".join(json.dumps({"id": i}) + "\n" for i in range(40)), encoding="utf-8")
        lt = jobops.plan_job("json-parse", {"chunk_size": 80}, [{"name": "rows.jsonl", "path": str(jl)}])
        check(len(lt) >= 2 and all(t["payload"].get("format") == "jsonl" for t in lt), "json-parse splits JSON Lines into chunks")

        txt = td / "words.txt"
        txt.write_text("".join(f"line {i} alpha beta\n" for i in range(40)), encoding="utf-8")
        wt = jobops.plan_job("text", {"op": "wordcount", "chunk_size": 100}, [{"name": "words.txt", "path": str(txt)}])
        check(len(wt) >= 3 and all(t["payload"]["subop"] == "wordcount" for t in wt), "text wordcount splits by lines into chunks")

        comp = td / "comp.bin"
        comp.write_bytes(b"x" * 250000)
        gt = jobops.plan_job("gzip", {"chunk_size": 100000}, [{"name": "comp.bin", "path": str(comp)}])
        check([t["cost"] for t in gt] == [100000, 100000, 50000] and all(t["unit"] == "bytes" for t in gt),
              "gzip chunks a file by chunk-size")
        dt = jobops.plan_job("deflate", {"chunk_size": 100000}, [{"name": "comp.bin", "path": str(comp)}])
        check(len(dt) == 3 and all(t["payload"]["op"] == "deflate" for t in dt), "deflate chunks a file by chunk-size")
        for bad, label in [({"chunk_size": 3 * 1024 * 1024}, "over the 2 MiB WASM buffer")]:
            try:
                jobops.plan_job("gzip", bad, [{"name": "comp.bin", "path": str(comp)}])
                check(False, "gzip rejects " + label)
            except jobops.JobError:
                check(True, "gzip rejects " + label)
        many = td / "many.txt"
        many.write_text("".join(f"sentence number {i}\n" for i in range(250)), encoding="utf-8")
        at = jobops.plan_job("ai", {}, [{"name": "many.txt", "path": str(many)}])
        check([t["cost"] for t in at] == [100, 100, 50] and all(t["unit"] == "texts" for t in at),
              "ai batches 100 texts per chunk by default")
        for args, label in [(("nope", {}, []), "unknown job type"),
                            (("csv-parse", {}, []), "csv without a file"),
                            (("text", {"op": "regex", "pattern": "["}, [{"name": "words.txt", "path": str(txt)}]), "bad regex"),
                            (("text", {}, [{"name": "words.txt", "path": str(txt)}]), "text without an op"),
                            (("image", {"format": "bmp"}, [{"name": "x.png", "path": str(txt)}]), "bad image format")]:
            try:
                jobops.plan_job(*args)
                check(False, "plan_job rejects " + label)
            except jobops.JobError:
                check(True, "plan_job rejects " + label)


def test_scheduler_dispatch_and_dedupe():
    s, clock, fin = make_sched(host_workers=0)
    sent1, sent2 = [], []
    s.connect_worker("w1", sent1.append)
    s.connect_worker("w2", sent2.append)
    job = s.add_job("hash", tasks_payload(4), name="j", job_id="j1")
    ids1 = [m["id"] for m in sent1 if m["type"] == "task"]
    ids2 = [m["id"] for m in sent2 if m["type"] == "task"]
    check(len(ids1) == 1 and len(ids2) == 1 and ids1[0] != ids2[0], "two idle workers each get one task")
    check(ids1[0] == "j1-0" and ids2[0] == "j1-1", "chunks are handed out in index order")
    check(len(sent1) == 1 and len(sent2) == 1, "no worker is sent more than one task at a time")
    check(job["tasks"][0]["status"] == "leased" and job["tasks"][0]["lease_dev"] == "w1", "task is leased to its worker")

    r = s.submit_result("w1", "j1-0", True, result={"v": 0}, ms=120)
    check(r.get("accepted") is True, "worker result is accepted")
    check(job["done"] == 1 and job["devices_done"] == 1 and job["device_cost_done"] == 10.0, "job and device counters update")
    check(any(m["type"] == "task" and m["id"] == "j1-2" for m in sent1), "worker gets the next chunk right after its result")
    d = s.submit_result("w1", "j1-0", True, result={"v": 0}, ms=120)
    check(d.get("accepted") is False and d.get("duplicate") is True, "duplicate result is refused")
    check(job["duplicates_ignored"] == 1 and job["done"] == 1 and job["devices_done"] == 1, "duplicate result is counted but not applied")
    st = s.submit_result("w1", "j1-1", True, result={"v": 1}, ms=50)
    check(st.get("accepted") is False and st.get("stale") is True, "result from the wrong device is stale and ignored")
    check(job["tasks"][1]["status"] == "leased" and job["tasks"][1]["lease_dev"] == "w2", "stale result does not steal the lease")
    check(s.submit_result("w1", "nope", True) == {"accepted": False, "ignored": True}, "result for an unknown task is ignored")
    wk = s.workers_snapshot()
    w1 = next(w for w in wk if w["name"] == "w1")
    check(w1["tasks_done"] == 1 and w1["work"] == {"bytes": 10.0} and w1["speed"].get("bytes", 0) > 0 and w1["duplicates"] == 1,
          "worker stats show work done, speed and duplicate count", json.dumps(w1["work"]))

    # Finish the rest on w2 (it owns j1-1 and will pick up j1-3)
    s.submit_result("w2", "j1-1", True, result={"v": 1}, ms=40)
    next_w2 = [m["id"] for m in sent2 if m["type"] == "task"]
    check(next_w2 == ["j1-1", "j1-3"], "w2 gets j1-3 after finishing j1-1", str(next_w2))
    s.submit_result("w1", "j1-2", True, result={"v": 2}, ms=30)
    check(job["status"] == "running" and not fin.calls, "job is not finalized while chunks remain")
    s.submit_result("w2", "j1-3", True, result={"v": 3}, ms=30)
    check(job["status"] == "done" and len(fin.calls) == 1, "job finalizes once when the last chunk lands")
    check(fin.calls[0][1] == [{"v": 0}, {"v": 1}, {"v": 2}, {"v": 3}], "finalizer gets results in chunk order even if they finish out of order")
    check(job["result"] == {"vals": [0, 1, 2, 3], "n": 4}, "job keeps the merged result")
    comp = job["comparison"]
    check(comp["device_chunks"] == 4 and comp["host_chunks"] == 0 and comp["host_alone_seconds"] is None,
          "comparison shows 4 device chunks and no host estimate without host chunks", json.dumps(comp))
    check(comp["with_devices_seconds"] > 0 and comp["speedup"] is None, "comparison records actual time")
    s.disconnect_worker("w2")
    check(s.workers_snapshot()[1]["status"] == "offline", "disconnected worker is shown offline")
    snap = s.jobs_snapshot()[0]
    check(snap["status"] == "done" and snap["progress"] == 1.0 and snap["result_ready"] is True, "job snapshot reports done and progress 1.0")


def test_scheduler_retry_backoff():
    s, clock, fin = make_sched(host_workers=2, backoff_base=0.5, backoff_max=8.0, max_attempts=3)
    sent = []
    s.connect_worker("w1", sent.append)
    job = s.add_job("hash", tasks_payload(1), job_id="r1")
    check(len([m for m in sent if m["type"] == "task"]) == 1, "first attempt is dispatched immediately")
    clock.advance(1.0)
    r = s.submit_result("w1", "r1-0", False, error="boom", ms=100)
    t = job["tasks"][0]
    check(r.get("accepted") is True and t["status"] == "pending", "failed chunk goes back to pending")
    check(t["failures"] == 1 and t["attempts"] == 1 and job["retries"] == 1 and t["error"] == "boom", "failure, attempt and retry counters update")
    check(abs(t["available_at"] - (clock() + 0.5)) < 1e-9, "first retry waits 0.5 s (backoff base)", str(t["available_at"] - clock()))
    check(len([m for m in sent if m["type"] == "task"]) == 1, "chunk is not sent again before the backoff ends")
    clock.advance(0.2)
    s.tick()
    check(len([m for m in sent if m["type"] == "task"]) == 1, "tick during backoff sends nothing")
    clock.advance(0.3)
    s.tick()
    check(len([m for m in sent if m["type"] == "task"]) == 2 and t["status"] == "leased", "chunk is retried when the backoff ends")
    clock.advance(0.1)
    s.submit_result("w1", "r1-0", False, error="boom again", ms=100)
    check(t["failures"] == 2 and abs(t["available_at"] - (clock() + 1.0)) < 1e-9, "second retry waits 1.0 s (backoff doubles)", str(t["available_at"] - clock()))
    clock.advance(0.5)
    s.tick()
    check(len([m for m in sent if m["type"] == "task"]) == 2, "still waiting halfway through the second backoff")
    clock.advance(0.5)
    s.tick()
    check(len([m for m in sent if m["type"] == "task"]) == 3, "chunk is retried after the second backoff")
    clock.advance(0.1)
    s.submit_result("w1", "r1-0", False, error="boom third", ms=100)
    check(t["attempts"] == 3 and t["host_only"] is True and t["status"] == "pending",
          "after max attempts the chunk is left for the host CPU", json.dumps({k: t[k] for k in ("attempts", "status", "host_only")}))
    s.tick()
    check(len([m for m in sent if m["type"] == "task"]) == 3, "the failed-for-devices chunk is not sent to the worker again")
    claim = s.claim_for_host()
    check(claim and claim["task_id"] == "r1-0" and claim["job_type"] == "hash", "host worker claims the fallback chunk")
    clock.advance(0.5)
    s.submit_host_result("r1", "r1-0", True, result={"v": 0}, duration=0.5)
    check(job["status"] == "done" and job["host_done"] == 1 and job["devices_done"] == 0, "host fallback finishes the job")
    check(s.submit_host_result("r1", "r1-0", True, duration=0.5).get("accepted") is False and job["duplicates_ignored"] == 1,
          "duplicate host result is ignored")
    comp = job["comparison"]
    check(comp["host_alone_seconds"] is not None and comp["host_alone_seconds"] > 0, "host rate gives a host-alone estimate", json.dumps(comp))

    # Cap and device-only failure
    s2, c2, f2 = make_sched(host_workers=0, backoff_base=1.0, backoff_max=2.5, max_attempts=10)
    sent2 = []
    s2.connect_worker("w1", sent2.append)
    j2 = s2.add_job("hash", tasks_payload(1), job_id="cap", host_enabled=False)
    t2 = j2["tasks"][0]
    for expected in (1.0, 2.0, 2.5):
        n_before = len(sent2)
        s2.submit_result("w1", "cap-0", False, error="x", ms=10)
        delay = t2["available_at"] - c2()
        check(abs(delay - expected) < 1e-9, f"backoff delay is {expected} s", str(delay))
        c2.advance(expected)
        s2.tick()
        check(len(sent2) == n_before + 1, "worker gets the chunk after the backoff")
        c2.advance(0.01)
    s3, c3, _ = make_sched(host_workers=0, max_attempts=2)
    sent3 = []
    s3.connect_worker("w1", sent3.append)
    j3 = s3.add_job("hash", tasks_payload(1), job_id="devfail", host_enabled=False)
    s3.submit_result("w1", "devfail-0", False, error="bad input", ms=10)
    c3.advance(1.0)
    s3.tick()
    s3.submit_result("w1", "devfail-0", False, error="bad input again", ms=10)
    check(j3["status"] == "failed" and j3["failed"] == 1 and "bad input again" in j3["error"],
          "device-only job fails after max attempts with the error shown", j3["status"])


def test_scheduler_disconnect_and_timeouts():
    s, clock, fin = make_sched(host_workers=0, lease_timeout=20.0, heartbeat_timeout=60.0)
    sent1, sent2 = [], []
    s.connect_worker("w1", sent1.append)
    s.connect_worker("w2", sent2.append)
    job = s.add_job("hash", tasks_payload(3), job_id="d1")
    check(job["tasks"][0]["lease_dev"] == "w1" and job["tasks"][1]["lease_dev"] == "w2", "initial leases go to w1 and w2")
    s.disconnect_worker("w1", "tab closed")
    t0 = job["tasks"][0]
    check(t0["status"] == "pending" and t0["lease_dev"] is None and "tab closed" in t0["last_error"],
          "chunk leased to a disconnected device goes straight back to the queue")
    check(t0["attempts"] == 1 and job["retries"] == 1 and abs(t0["available_at"] - clock()) < 1e-9,
          "requeued chunk is available immediately and counted as a retry")
    check(s.workers["w1"]["connected"] is False and s.workers["w1"]["current_task"] is None, "disconnected worker is cleared")
    clock.advance(0.2)
    s.submit_result("w2", "d1-1", True, result={"v": 1}, ms=40)
    w2_tasks = [m["id"] for m in sent2 if m["type"] == "task"]
    check(w2_tasks == ["d1-1", "d1-0"], "the other connected worker picks up the abandoned chunk", str(w2_tasks))
    s.submit_result("w2", "d1-0", True, result={"v": 0}, ms=40)
    s.submit_result("w2", "d1-2", True, result={"v": 2}, ms=40)
    check(job["status"] == "done" and job["result"] == {"vals": [0, 1, 2], "n": 3}, "job finishes with ordered results after reassignment")
    check(job["devices_done"] == 3 and job["retries"] == 1 and s.workers["w2"]["tasks_done"] == 3, "all three chunks ran on w2")

    # Worker pauses (tab hidden): its in-flight chunk goes back to the queue.
    s2, c2, _ = make_sched(host_workers=0)
    s2.connect_worker("w1", lambda m: None)
    s2.connect_worker("w2", lambda m: None)
    j2 = s2.add_job("hash", tasks_payload(2), job_id="p1")
    s2.worker_paused("w1", "hidden")
    w = next(x for x in s2.workers_snapshot() if x["name"] == "w1")
    check(w["status"] == "paused" and w["paused"] is True and w["status_reason"] == "hidden", "paused worker shows status paused")
    check(j2["tasks"][0]["status"] == "pending" and j2["tasks"][0]["lease_dev"] is None, "paused worker's chunk goes back to the queue")
    check(s2.workers["w1"]["current_task"] is None and s2.workers["w2"]["current_task"] == "p1-1", "paused worker stops holding a task")
    paused_sent = []
    s2.workers["w1"]["send"] = paused_sent.append
    s2.pump()
    check(paused_sent == [], "no chunk is sent to a paused worker")
    s2.worker_resumed("w1")
    check(any(m.get("type") == "task" for m in paused_sent), "worker gets a chunk again after it resumes")
    check(s2.workers["w1"]["paused"] is False, "resumed worker is no longer paused")

    # Reconnect while a lease is still held.
    s3, c3, _ = make_sched(host_workers=0)
    a = []
    s3.connect_worker("w1", a.append)
    s3.connect_worker("w2", lambda m: None)
    j3 = s3.add_job("hash", tasks_payload(3), job_id="rc")
    check(j3["tasks"][0]["lease_dev"] == "w1", "lease before reconnect")
    b = []
    s3.connect_worker("w1", b.append)
    ids = [m["id"] for m in b if m["type"] == "task"]
    check(ids and ids[0] == "rc-0", "reconnecting worker gets its old chunk again", str(ids))
    check(j3["tasks"][0]["attempts"] == 1 and j3["retries"] == 1, "reconnect requeue counts one retry")

    # Lease timeout and heartbeat timeout.
    s4, c4, _ = make_sched(host_workers=0, lease_timeout=20.0, heartbeat_timeout=60.0)
    out4 = []
    s4.connect_worker("w1", out4.append)
    j4 = s4.add_job("hash", tasks_payload(1), job_id="lt")
    check(len(out4) == 1, "task dispatched before lease timeout")
    c4.advance(20.1)
    s4.heartbeat("w1")
    s4.tick()
    tasks4 = [m for m in out4 if m["type"] == "task"]
    check(len(tasks4) == 2 and tasks4[1]["id"] == "lt-0", "expired lease is re-sent to the connected worker", str(len(tasks4)))
    t4 = j4["tasks"][0]
    check(t4["attempts"] == 1 and t4["last_error"] == "lease timeout" and t4["status"] == "leased", "lease timeout requeues and counts a retry")
    c4.advance(60.1)
    s4.tick()
    w4 = s4.workers_snapshot()[0]
    check(w4["connected"] is False and w4["status"] == "offline" and w4["status_reason"] == "heartbeat timeout",
          "worker is marked offline after the heartbeat timeout")
    check(t4["status"] == "pending", "offline worker's chunk goes back to the queue")
    c4.advance(0.1)
    s4.tick()
    check(t4["status"] == "pending" and t4["host_only"] is False, "no host fallback on disconnect with host workers off")


def test_scheduler_pause_and_host_compare():
    s, clock, fin = make_sched(host_workers=1)
    sent = []
    s.connect_worker("w1", sent.append)
    job = s.add_job("hash", tasks_payload(1, cost=40.0), job_id="pz")
    check(len([m for m in sent if m["type"] == "task"]) == 1, "task dispatched before pause")
    clock.advance(1.0)
    check(s.set_paused(True) is True, "set_paused(True) changes state")
    check(s.set_paused(True) is False, "pausing twice is a no-op")
    check(job["pause_started"] == clock(), "pause start time recorded on the running job")
    check(s.claim_for_host(timeout=0.0) is None, "host workers get no work while paused")
    clock.advance(5.0)
    pending_sent = []
    s.workers["w1"]["send"] = pending_sent.append
    s.pump()
    check(pending_sent == [], "nothing is dispatched while paused")
    check(s.set_paused(False) is True, "set_paused(False) resumes")
    check(abs(job["paused_seconds"] - 5.0) < 1e-9 and job["pause_started"] is None, "paused time is added to the job's paused_seconds")
    clock.advance(0.4)
    s.submit_result("w1", "pz-0", True, result={"v": 9}, ms=100)
    check(job["status"] == "done", "job finishes after resume")
    comp = job["comparison"]
    check(abs(comp["with_devices_seconds"] - 1.4) < 1e-6, "actual time excludes the paused 5 seconds", str(comp["with_devices_seconds"]))

    # Host-only job and comparison estimate from measured host speed.
    s2, c2, f2 = make_sched(host_workers=2)
    dev_sent = []
    s2.connect_worker("w1", dev_sent.append)
    j2 = s2.add_job("hash", tasks_payload(2, cost=100.0), job_id="ho", host_only=True)
    check(len(dev_sent) == 0, "host-only job sends no chunks to connected iPads")
    c1 = s2.claim_for_host()
    check(c1 and c1["task_id"] == "ho-0" and c1["payload"] == {"v": 0}, "host claims the first chunk")
    c2.advance(2.0)
    s2.submit_host_result("ho", "ho-0", True, result={"v": 0}, duration=2.0)
    c2s = s2.claim_for_host()
    check(c2s and c2s["task_id"] == "ho-1", "host claims the second chunk")
    c2.advance(2.0)
    s2.submit_host_result("ho", "ho-1", True, result={"v": 1}, duration=2.0)
    comp2 = j2["comparison"]
    check(j2["status"] == "done" and comp2["host_only"] is True and comp2["host_chunks"] == 2 and comp2["device_chunks"] == 0,
          "host-only job is marked as measured host-alone")
    check(abs(comp2["host_alone_seconds"] - 4.0) < 1e-6 and abs(comp2["with_devices_seconds"] - 4.0) < 1e-6 and comp2["speedup"] == 1.0,
          "host-only comparison reports the measured time for both sides", json.dumps(comp2))

    s3, c3, _ = make_sched(host_workers=2)
    sent3 = []
    s3.connect_worker("w1", sent3.append)
    j3 = s3.add_job("hash", tasks_payload(2, cost=100.0), job_id="mix")
    check(j3["tasks"][0]["lease_dev"] == "w1", "mixed job gives the first chunk to the iPad")
    host_task = s3.claim_for_host()
    check(host_task and host_task["task_id"] == "mix-1", "host worker claims the other chunk in parallel")
    c3.advance(2.0)
    s3.submit_host_result("mix", "mix-1", True, result={"v": 1}, duration=2.0)
    c3.advance(1.0)
    s3.submit_result("w1", "mix-0", True, result={"v": 0}, ms=100)
    comp3 = j3["comparison"]
    check(comp3["host_chunks"] == 1 and comp3["device_chunks"] == 1, "comparison counts one host chunk and one iPad chunk")
    check(abs(comp3["host_rate"] - 50.0) < 1e-6, "host rate is measured from the host chunk (100 units / 2 s)", str(comp3["host_rate"]))
    check(abs(comp3["host_alone_seconds"] - 2.0) < 1e-6, "host-alone estimate = 200 units / (50 per s x 2 workers) = 2.0 s", str(comp3["host_alone_seconds"]))
    check(abs(comp3["with_devices_seconds"] - 3.0) < 1e-6 and abs(comp3["speedup"] - round(2.0 / 3.0, 3)) < 1e-9,
          "speedup uses the actual wall time (3.0 s)", json.dumps(comp3))
    check(s3.status()["queue"] == {"pending": 0, "running": 0}, "queue is empty after the job")


# ── Job types: plan -> run op -> merge ──────────────────────────────────────

def run_job(job_type, opts, inputs, *, reverse=False):
    tasks = jobops.plan_job(job_type, opts, inputs)
    order = list(reversed(tasks)) if reverse else tasks
    ran = [(t["index"], jobops.run_host_task(job_type, opts, t["payload"])) for t in order]
    ran.sort(key=lambda x: x[0])
    job = {"id": "t", "type": job_type, "name": "test", "opts": opts, "inputs": inputs}
    result, out_files = jobops.finalize_job(job, [r for _, r in ran])
    return tasks, result, out_files


def test_job_hash():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        data = os.urandom(9000)
        f = td / "data.bin"
        f.write_bytes(data)
        inputs = [{"name": "data.bin", "path": str(f)}]
        tasks, res, out = run_job("hash", {"chunk_size": 4000, "texts": ["hello", "flux"]}, inputs, reverse=True)
        fi = res["files"][0]
        parts = [hashlib.sha256(data[i:i + 4000]).hexdigest() for i in range(0, 9000, 4000)]
        check(fi["size"] == 9000 and fi["sha256_parts"] == parts, "hash: per-chunk SHA-256 matches hashlib", str(fi.get("sha256_parts")))
        check(fi["sha256_combined"] == hashlib.sha256(b"".join(bytes.fromhex(p) for p in parts)).hexdigest(),
              "hash: combined digest matches SHA-256 of the concatenated chunk digests")
        check([t["text"] for t in res["texts"]] == ["hello", "flux"]
              and res["texts"][0]["sha256"] == hashlib.sha256(b"hello").hexdigest()
              and res["texts"][1]["sha256"] == hashlib.sha256(b"flux").hexdigest(),
              "hash: string hashes match hashlib")
        check(out == {}, "hash writes no output files")
        single = td / "one.txt"
        single.write_bytes(b"abc")
        _, res2, _ = run_job("hash", {}, [{"name": "one.txt", "path": str(single)}])
        check(res2["files"] == [{"name": "one.txt", "size": 3, "sha256": hashlib.sha256(b"abc").hexdigest()}],
              "hash: small file gives one plain sha256 entry")
        empty = td / "empty.bin"
        empty.write_bytes(b"")
        _, res3, _ = run_job("hash", {"chunk_size": 10}, [{"name": "empty.bin", "path": str(empty)}])
        check(res3["files"][0]["size"] == 0 and res3["files"][0]["sha256"] == hashlib.sha256(b"").hexdigest(),
              "hash: empty file hashes to the empty SHA-256")
        try:
            jobops.plan_job("hash", {}, [])
            check(False, "hash without inputs is rejected")
        except jobops.JobError:
            check(True, "hash without inputs is rejected")


def test_job_csv():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        rows = []
        for i in range(1, 31):
            name = 'Smith, "John"' if i == 3 else ("Line\nBreak" if i == 5 else f"User {i}")
            rows.append({"id": str(i), "name": name, "dept": "eng" if i % 2 == 0 else "sales", "score": str(i * 3)})
        text = "id,name,dept,score\n" + "".join(
            f"{r['id']},\"{r['name'].replace(chr(34), chr(34) * 2)}\",{r['dept']},{r['score']}\n" for r in rows)
        f = td / "data.csv"
        f.write_text(text, encoding="utf-8")
        inputs = [{"name": "data.csv", "path": str(f)}]
        opts = {"chunk_size": 130, "filter": "dept=eng", "transform": "name=upper", "select": "name,score"}
        tasks, res, _ = run_job("csv-parse", opts, inputs, reverse=True)
        want = [{"name": r["name"].upper(), "score": r["score"]} for r in rows if r["dept"] == "eng"]
        check(len(tasks) >= 2, "csv-parse produces more than one chunk", str(len(tasks)))
        check(res["rows"] == want and res["count"] == len(want), "csv-parse merges quoted commas/newlines, filter, transform and select",
              json.dumps(res["rows"][:2]))
        opts2 = {"filter": "score=9", "transform": "name=lower", "select": "id,name"}
        _, res2, _ = run_job("csv-parse", opts2, inputs)
        check(res2["rows"] == [{"id": "3", "name": 'smith, "john"'}], "csv-parse handles doubled quotes and equals filter", json.dumps(res2["rows"]))
        opts3 = {"transform": " name=trim ", "filter": "dept=sales", "select": "id"}
        check(len(run_job("csv-parse", opts3, inputs)[1]["rows"]) == 15, "csv-parse keeps all 15 sales rows")
        for bad, label in [({"filter": "nope=1"}, "filter on an unknown column"), ({"select": "id,nope"}, "select of an unknown column")]:
            try:
                jobops.plan_job("csv-parse", bad, inputs)
                check(False, "csv-parse rejects " + label)
            except jobops.JobError:
                check(True, "csv-parse rejects " + label)
        check(jobops.csv_parse_rows('a,"b,c","d""e"\n"multi\nline",x\n') == [["a", "b,c", 'd"e'], ["multi\nline", "x"]],
              "csv parser handles quotes, doubled quotes and newlines inside quotes")
        check(jobops.parse_filter("dept=eng") == {"col": "dept", "value": "eng"},
              "filter expressions parse COLUMN=VALUE")
        check(jobops.process_items([{"a": 1, "b": True}], {"filter": "a=1", "select": "b"}) == [{"b": True}],
              "filters compare numbers and booleans as strings")
        try:
            jobops.parse_filter("nonsense")
            check(False, "filter without '=' is rejected")
        except jobops.JobError:
            check(True, "filter without '=' is rejected")


def test_job_json():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        items = [{"id": i, "name": f"Item {i}", "dept": "eng" if i % 2 == 0 else "sales", "score": i * 2,
                  "meta": {"tags": ["a", "b]"], "note": "x , y"}} for i in range(1, 25)]
        f = td / "data.json"
        f.write_text(json.dumps(items), encoding="utf-8")
        opts = {"chunk_size": 200, "filter": "dept=sales", "transform": "name=lower", "select": "name,score"}
        tasks, res, _ = run_job("json-parse", opts, [{"name": "data.json", "path": str(f)}], reverse=True)
        want = [{"name": it["name"].lower(), "score": it["score"]} for it in items if it["dept"] == "sales"]
        check(len(tasks) >= 2, "json-parse produces several chunks", str(len(tasks)))
        check(res["items"] == want and res["count"] == len(want), "json-parse merges array items with filter, transform and select",
              json.dumps(res["items"][:2]))
        allr = run_job("json-parse", {}, [{"name": "data.json", "path": str(f)}])[1]
        check(allr["items"] == items, "json-parse without options returns every item with nested values intact")
        jl = td / "rows.jsonl"
        jl.write_text("".join(json.dumps({"id": i, "v": f"Row {i}"}) + "\n\n" for i in range(15)), encoding="utf-8")
        lt, lres, _ = run_job("json-parse", {"chunk_size": 60, "select": "id", "transform": "v=upper"}, [{"name": "rows.jsonl", "path": str(jl)}], reverse=True)
        check(len(lt) >= 2 and lres["items"] == [{"id": i} for i in range(15)], "json-parse merges JSON Lines chunks in order")
        check(jobops._json_array_elements('[1, {"a": "]"}, [2, 3], "x,y"]') == ['1', '{"a": "]"}', '[2, 3]', '"x,y"'],
              "JSON array splitter handles nested arrays and brackets in strings")
        bad = td / "bad.json"
        bad.write_text("{not json", encoding="utf-8")
        try:
            jobops.plan_job("json-parse", {}, [{"name": "bad.json", "path": str(bad)}])
            check(False, "json-parse rejects invalid JSON")
        except (jobops.JobError, json.JSONDecodeError):
            check(True, "json-parse rejects invalid JSON")


def test_job_text():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        lines = [f"Line {i} Running with words {i % 4}" for i in range(60)]
        lines[3] = "The quick brown fox jumps over the lazy dog"
        lines[17] = "The quick brown fox jumps over the lazy dog"
        lines.append("The quick brown fox jumps over the lazy dog")
        text = "\n".join(lines) + "\n"
        f = td / "text.txt"
        f.write_text(text, encoding="utf-8")
        inputs = [{"name": "text.txt", "path": str(f)}]
        check(jobops.tokenize_words("Hello, world! It's 2024 & don't stop.") == ["hello", "world", "it's", "2024", "don't", "stop"],
              "word tokenizer keeps apostrophes and drops punctuation")
        check(jobops.split_lines("a\r\nb\r\n") == ["a", "b"] and jobops.split_lines("") == [], "line splitter handles CRLF and empty text")

        wt, wc, _ = run_job("text", {"op": "wordcount", "chunk_size": 200}, inputs, reverse=True)
        all_words = re.findall(r"(?:[^\W_]|')+", text.lower())
        counts: dict[str, int] = {}
        for w in all_words:
            counts[w] = counts.get(w, 0) + 1
        check(len(wt) >= 3, "wordcount splits into chunks", str(len(wt)))
        check(wc["words"] == len(all_words) and wc["unique"] == len(counts) and wc["counts"] == dict(sorted(counts.items())),
              "wordcount merges totals and per-word counts across chunks", json.dumps({k: wc[k] for k in ("words", "unique")}))
        _, dd, _ = run_job("text", {"op": "dedupe", "chunk_size": 200}, inputs, reverse=True)
        uniq = list(dict.fromkeys(lines))
        check(dd["lines"] == uniq and dd["count"] == len(uniq), "dedupe keeps first-seen order across reversed chunks")
        _, rx, _ = run_job("text", {"op": "regex", "pattern": "[A-Za-z]+ing\\b", "chunk_size": 250}, inputs, reverse=True)
        want_rx = re.findall(r"[A-Za-z]+ing\b", text)
        check(rx["matches"] == want_rx and rx["count"] == len(want_rx), "regex returns all matches in order across chunks")
        _, rxi, _ = run_job("text", {"op": "regex", "pattern": "the QUICK", "ignore_case": True}, inputs)
        check(rxi["matches"] == ["The quick", "The quick", "The quick"], "regex ignore-case finds all three matches", str(rxi["matches"]))
        _, rx0, _ = run_job("text", {"op": "regex", "pattern": "zzz-not-there"}, inputs)
        check(rx0["count"] == 0 and rx0["matches"] == [], "regex with no matches returns an empty list")

        a = td / "a.txt"
        b = td / "b.txt"
        a.write_text("".join(f"line {i}\n" for i in range(20)) + "only a\n", encoding="utf-8")
        b.write_text("".join(f"line {i}\n" for i in range(20)) + "only b\n" + "extra b\n", encoding="utf-8")
        dtasks, dr, _ = run_job("text", {"op": "diff", "chunk_size": 40}, [{"name": "a.txt", "path": str(a)}, {"name": "b.txt", "path": str(b)}], reverse=True)
        check(len(dtasks) >= 4, "diff chunks both files", str(len(dtasks)))
        check(not dr["identical"] and dr["removed"] == 1 and dr["added"] == 2 and "-only a" in dr["diff"] and "+only b" in dr["diff"] and "+extra b" in dr["diff"],
              "diff reports added and removed lines from chunk hashes", json.dumps({k: dr[k] for k in ("added", "removed")}))
        same, ds, _ = run_job("text", {"op": "diff"}, [{"name": "a.txt", "path": str(a)}, {"name": "a.txt", "path": str(a)}])
        check(ds["identical"] and ds["added"] == 0 and ds["removed"] == 0, "diff of equal files reports identical")
        mid_a = td / "mid_a.txt"
        mid_b = td / "mid_b.txt"
        mid_a.write_text("".join(f"same {i}\n" for i in range(12)), encoding="utf-8")
        mid_b.write_text("".join(f"same {i}\n" for i in range(12)).replace("same 5\n", "changed 5\nsame 5b\n"), encoding="utf-8")
        _, dm, _ = run_job("text", {"op": "diff", "chunk_size": 30}, [{"name": "mid_a.txt", "path": str(mid_a)}, {"name": "mid_b.txt", "path": str(mid_b)}])
        check(dm["removed"] == 1 and dm["added"] == 2 and "@@" in dm["diff"] and " same 2" in dm["diff"],
              "diff shows context lines and hunk headers", dm["diff"][:120])
        try:
            jobops.plan_job("text", {"op": "diff", "chunk_size": 30}, [{"name": "a.txt", "path": str(a)}])
            check(False, "diff with one file is rejected")
        except jobops.JobError:
            check(True, "diff with one file is rejected")


def test_job_image():
    if not jobops.HOST_IMAGE_OK:
        skip("host image job", "Pillow is not installed (pip install pillow)")
        check(jobops.host_unavailable_reason("image") != "" and jobops.host_op_available("image") is False,
              "image host support reports why it is unavailable")
        return
    from PIL import Image
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        png = td / "pic.png"
        png.write_bytes(base64.b64decode(PNG64))
        check(jobops.image_target_size(64, 32, 32, None) == (32, 16) and jobops.image_target_size(64, 32, None, 10) == (64, 10)
              and jobops.image_target_size(400, 200, 1200, None) == (1200, 600), "image resize keeps aspect ratio unless height is given")
        check(jobops.image_output_name("dir/Pic Photo.PNG", 32, 16, "jpeg") == "Pic_Photo-32x16.jpg", "image output names are safe and sized")
        inputs = [{"name": "pic.png", "path": str(png)}]
        for fmt, ext in (("jpeg", "jpg"), ("png", "png"), ("webp", "webp")):
            tasks, res, out = run_job("image", {"width": 32, "format": fmt, "quality": 0.8}, inputs)
            img = res["images"][0]
            data = out.get(img["output"], b"")
            im = Image.open(io.BytesIO(data))
            check(img["output"] == f"pic-32x16.{ext}" and img["width"] == 32 and img["height"] == 16 and img["format"] == fmt
                  and im.size == (32, 16) and im.format == {"jpeg": "JPEG", "png": "PNG", "webp": "WEBP"}[fmt] and len(data) == img["bytes"],
                  f"image: host resizes and encodes {fmt}", f"{img.get('output')} {len(data)}")
        two = td / "two.png"
        two.write_bytes(base64.b64decode(PNG64))
        _, res2, out2 = run_job("image", {"height": 16, "format": "png"}, [{"name": "pic.png", "path": str(png)}, {"name": "sub/two.png", "path": str(two)}])
        check(res2["count"] == 2 and set(out2) == {"pic-1280x16.png", "two-1280x16.png"}, "image: one task per file and both outputs are returned", str(sorted(out2)))


def test_job_compress():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        data = (b"flux compute compressible data 0123456789\n" * 7000) + os.urandom(5000)
        f = td / "big.dat"
        f.write_bytes(data)
        inputs = [{"name": "big.dat", "path": str(f)}]
        gtasks, gres, gout = run_job("gzip", {"chunk_size": 100000}, inputs, reverse=True)
        gz = gout["big.dat.gz"]
        check(len(gtasks) == 3 and gres["bytes_in"] == len(data) and gres["bytes_out"] == len(gz) and gz != b"",
              "gzip: 3 chunks merge into one output file")
        check(gzip.decompress(gz) == data, "gzip: merged file decompresses to the original bytes")
        check(gres["ratio"] > 1 and gres["format"] == "gzip" and gres["name"] == "big.dat.gz", "gzip: ratio and format are reported")
        dtasks, dres, dout = run_job("deflate", {"chunk_size": 100000}, inputs, reverse=True)
        zl = dout["big.dat.zlib"]
        check(len(dtasks) == 3, "deflate: 3 chunks")
        check(zlib.decompress(zl) == data, "deflate: merged zlib file decompresses to the original bytes")
        check(zl[:2] == b"\x78\x9c" and dres["format"] == "zlib" and dres["bytes_out"] == len(zl), "deflate: output has a zlib header and matching size")
        empty = td / "empty.bin"
        empty.write_bytes(b"")
        _, eres, eout = run_job("gzip", {"chunk_size": 1000}, [{"name": "empty.bin", "path": str(empty)}])
        check(gzip.decompress(eout["empty.bin.gz"]) == b"" and eres["bytes_in"] == 0, "gzip: empty file works")
        try:
            jobops.plan_job("deflate", {"chunk_size": 3 * 1024 * 1024}, inputs)
            check(False, "deflate rejects a chunk bigger than the WASM buffer")
        except jobops.JobError:
            check(True, "deflate rejects a chunk bigger than the WASM buffer")


def test_job_ai():
    model = jobops.load_model()
    check(model["name"] == "flux-sentiment-tiny" and model["version"] == "1.0.0" and len(model["weights"]) == model["features"] == 2048,
          "model.json holds the 2048-feature tiny classifier")
    check(len(jobops.model_hash()) == 64 and jobops.model_hash() == hashlib.sha256((HOME / "model.json").read_bytes()).hexdigest(),
          "model hash matches the model file bytes (used as the device cache key)")
    cases = [("The app is fast and easy to use", "positive"), ("It crashes every time I open it", "negative"),
             ("Great battery life and a lovely screen", "positive"), ("The update is slow and broken", "negative"),
             ("Helpful support solved my problem quickly", "positive"), ("A terrible experience and a waste of money", "negative")]
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        f = td / "texts.txt"
        f.write_text("\n".join(c[0] for c in cases) + "\n", encoding="utf-8")
        tasks, res, _ = run_job("ai", {"chunk_size": 2}, [{"name": "texts.txt", "path": str(f)}], reverse=True)
        check(len(tasks) == 3, "ai splits 6 texts into 3 chunks of 2", str(len(tasks)))
        check([it["label"] for it in res["items"]] == [c[1] for c in cases], "ai labels all six sentences correctly",
              str([it["label"] for it in res["items"]]))
        check(res["count"] == 6 and res["model"] == "flux-sentiment-tiny" and res["model_version"] == "1.0.0"
              and all(0.0 <= it["prob"] <= 1.0 for it in res["items"]), "ai result lists model name, version and probabilities")
        _, res2, _ = run_job("ai", {"texts": ["I love this app", "This update is terrible and slow"]}, [])
        check([it["label"] for it in res2["items"]] == ["positive", "negative"], "ai accepts --text values without a file")
        one = jobops.classify_text("Great battery life and a lovely screen", model)
        check(one["label"] == "positive" and one["prob"] > 0.5, "classifier probability is above 0.5 for positive text", str(one))


# ── Pairing (shared Flux Link state) ────────────────────────────────────────

def load_script(name: str, path: Path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def test_pairing():
    fc = load_script("flux_compute_mod", CLI)
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        os.environ["FLUX_LINK_STATE"] = str(td / "link")
        code = fc.make_pair_code()
        st = json.loads((td / "link/state.json").read_text())
        check(len(code) == 6 and code.isdigit() and st["pair_code"] == code and st["pair_code_time"] > 0,
              "pair code is 6 digits and saved in the Flux Link state file")
        check(fc.check_pair_code(code) == (True, ""), "correct pair code is accepted")
        check(fc.check_pair_code("000000" if code != "000000" else "111111")[0] is False, "wrong pair code is rejected")
        bad, err = fc.pair_device("12", "evil", "16.7")
        check(bad is None and err == "bad pairing code", "pair_device refuses a wrong code")
        res, err = fc.pair_device(code, "  iPad   Matt ", "16.7")
        check(res is not None and res["device"] == "iPad Matt" and re.fullmatch(r"[0-9a-f]{32}", res["token"] or "") and res["ws"] == "/compute/ws",
              "pair_device returns device name and a 32-hex token")
        token = res["token"] if res else ""
        st2 = json.loads((td / "link/state.json").read_text())
        dev = (st2.get("devices") or {}).get("iPad Matt") or {}
        check(st2.get("pair_code") == "" and "pair_code_time" not in st2, "pair code is cleared after one use")
        check(dev.get("token") == token and st2["pair_keys"]["iPad Matt"] == hashlib.sha256(token.encode()).hexdigest(),
              "device token and hashed key use the Flux Link format")
        check(dev.get("type") == "light" and dev.get("ios") == "16.7" and dev.get("jobs") is True and "trusted_since" in dev,
              "device record has the fields Flux Link expects", json.dumps(sorted(dev))
              if isinstance(dev, dict) else "")
        again, err = fc.pair_device(code, "Second", "")
        check(again is None and "no pairing code" in err, "pair code cannot be used twice")
        check(fc.device_token_ok("iPad Matt", token) is True and fc.device_token_ok("iPad Matt", "x" * 32) is False
              and fc.device_token_ok("nobody", token) is False, "device token check accepts only the paired token")
        code2 = fc.make_pair_code()
        st = json.loads((td / "link/state.json").read_text())
        st["pair_code_time"] = time.time() - fc.PAIR_CODE_TTL - 1
        (td / "link/state.json").write_text(json.dumps(st))
        okx, errx = fc.check_pair_code(code2)
        check(okx is False and "expired" in errx, "pair code expires after 10 minutes", errx)
        st = json.loads((td / "link/state.json").read_text())
        check(st.get("pair_code", "") == "", "expired pair code is cleared from the state file")
        link = json.loads((td / "link/state.json").read_text())
        fc.pair_device(fc.make_pair_code(), "iPad Long " + "x" * 60, "")
        st = json.loads((td / "link/state.json").read_text())
        longest = max(st["devices"], key=len)
        check(len(longest) <= 40 and "iPad Long" in longest, "device names are trimmed to 40 characters", str(len(longest)))
        check(fc.clean_device_name(" \n\t ") == "device" and fc.clean_device_name("A\nB") == "A B" and fc.clean_device_name("A\x00B") == "AB",
              "device names tidy whitespace and drop control characters")

        # Pair codes made by Flux Link work here, and codes made here work with flux-link.
        os.environ["FLUX_LINK_STATE"] = str(td / "link2")
        env = dict(os.environ, FLUX_LINK_STATE=str(td / "link2"))
        out = subprocess.run([sys.executable, str(LINK_CLI), "pair", "iPad1"], env=env, capture_output=True, text=True, timeout=20)
        m = re.search(r"Pairing code:\s*(\d{6})", out.stdout)
        check(out.returncode == 0 and m is not None, "flux-link pair still prints a 6-digit code", out.stdout[-80:])
        lcode = m.group(1) if m else ""
        check(fc.check_pair_code(lcode) == (True, ""), "flux-compute accepts a pair code made by flux-link")
        r2, e2 = fc.pair_device(lcode, "iPad1", "16.7")
        check(r2 is not None and e2 == "", "pair_device consumes flux-link's code and adds the device to the same state")

        # flux-link's own HTTP server accepts a code made by flux-compute and its token check works.
        code3 = fc.make_pair_code()
        port = free_port()
        env3 = dict(os.environ, FLUX_LINK_STATE=str(td / "link2"), FLUX_LINK_DISCOVER_PORT=str(free_port()), FLUX_LINK_DISCOVER_HOST="127.0.0.1")
        log = open(td / "link-serve.log", "w")
        proc = subprocess.Popen([sys.executable, str(LINK_CLI), "serve", "--port", str(port), "--host", "127.0.0.1"],
                                env=env3, stdout=log, stderr=subprocess.STDOUT, cwd=str(ROOT))
        try:
            ok_up = wait_until(lambda: http_status("GET", f"http://127.0.0.1:{port}/devices")[0] in (200, 400, 403), 8.0)
            check(ok_up, "flux-link serve starts on the shared state")
            status, body = http_json("POST", f"http://127.0.0.1:{port}/pair", {"code": code3, "name": "iPad-Link", "ios": "16.7"})
            token3 = body.get("token") if isinstance(body, dict) else ""
            check(status == 200 and re.fullmatch(r"[0-9a-f]{32}", token3 or "") is not None,
                  "flux-link /pair accepts a pair code made by flux-compute", f"HTTP {status}")
            status_reuse, _ = http_json("POST", f"http://127.0.0.1:{port}/pair", {"code": code3, "name": "Evil", "ios": ""})
            check(status_reuse in (403, 400), "flux-link /pair still gives a token only once", f"HTTP {status_reuse}")
            check(fc.device_token_ok("iPad-Link", token3 or "") is True, "flux-compute accepts the token flux-link issued")
            status_dev, devs = http_json("GET", f"http://127.0.0.1:{port}/devices?device=iPad-Link&token={token3}")
            names = [d.get("name") for d in (devs.get("devices") or [])] if isinstance(devs, dict) else []
            check(status_dev == 200 and "iPad-Link" in names and "iPad1" in names,
                  "flux-link lists the device paired through flux-compute", str(names))
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
            log.close()


# ── Live server: HTTP + WebSocket ───────────────────────────────────────────

def free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def wait_until(fn, timeout: float = 15.0, interval: float = 0.08):
    end = time.time() + timeout
    last = None
    while time.time() < end:
        try:
            last = fn()
            if last:
                return last
        except Exception as exc:
            last = exc
        time.sleep(interval)
    return False


def http_json(method: str, url: str, data=None, *, raw: bytes | None = None, timeout: float = 30.0):
    body = raw if raw is not None else (json.dumps(data).encode("utf-8") if data is not None else None)
    headers = {"Content-Type": "application/json"} if data is not None else ({"Content-Type": "application/octet-stream"} if raw is not None else {})
    req = urllib.request.Request(url, data=body, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            text = resp.read().decode("utf-8", "replace")
            try:
                return resp.status, (json.loads(text) if text.strip() else {})
            except json.JSONDecodeError:
                return resp.status, text
    except urllib.error.HTTPError as exc:
        text = exc.read().decode("utf-8", "replace")
        try:
            return exc.code, (json.loads(text) if text.strip() else {})
        except json.JSONDecodeError:
            return exc.code, text


def http_status(method: str, url: str, timeout: float = 5.0) -> tuple[int, bytes]:
    try:
        with urllib.request.urlopen(urllib.request.Request(url, method=method), timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


class WSClient:
    """Minimal RFC 6455 client for the worker protocol."""

    def __init__(self, host: str, port: int, path: str, timeout: float = 5.0):
        self.sock = socket.create_connection((host, port), timeout=timeout)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        req = (f"GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
               f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n")
        self.sock.sendall(req.encode("ascii"))
        buf = b""
        while b"\r\n\r\n" not in buf:
            part = self.sock.recv(4096)
            if not part:
                break
            buf += part
        head, _, rest = buf.partition(b"\r\n\r\n")
        self.buf = rest
        self.headers = head.decode("latin1")
        parts = self.headers.split("\r\n")[0].split()
        self.status = int(parts[1]) if len(parts) > 1 else 0
        if self.status != 101:
            self.close()

    def _read(self, n: int) -> bytes:
        while len(self.buf) < n:
            part = self.sock.recv(max(4096, n - len(self.buf)))
            if not part:
                raise EOFError("socket closed")
            self.buf += part
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv_json(self, timeout: float = 4.0):
        self.sock.settimeout(timeout)
        while True:
            b1, b2 = self._read(2)
            opcode = b1 & 0x0F
            ln = b2 & 0x7F
            if ln == 126:
                ln = int.from_bytes(self._read(2), "big")
            elif ln == 127:
                ln = int.from_bytes(self._read(8), "big")
            payload = self._read(ln)
            if opcode == 1:
                return json.loads(payload.decode("utf-8"))
            if opcode == 8:
                raise EOFError("websocket closed by server")

    def send_json(self, obj) -> None:
        data = json.dumps(obj).encode("utf-8")
        mask = os.urandom(4)
        n = len(data)
        head = bytes([0x81])
        if n < 126:
            head += bytes([0x80 | n])
        elif n < 65536:
            head += bytes([0x80 | 126]) + n.to_bytes(2, "big")
        else:
            head += bytes([0x80 | 127]) + n.to_bytes(8, "big")
        self.sock.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass


class FakeIPad(threading.Thread):
    """A headless stand-in for the iPad worker page: uses the same protocol."""

    def __init__(self, host: str, port: int, device: str, token: str, *, delay: float = 0.0,
                 duplicate: bool = False, fail_first: int = 0, features: dict | None = None):
        super().__init__(daemon=True)
        self.host, self.port, self.device, self.token = host, port, device, token
        self.delay = delay
        self.duplicate = duplicate
        self.fail_first = fail_first
        self.features = features or {"wasm": True, "workers": True, "offscreen": True, "wake_lock": False, "model_cached": True}
        self.tasks: list[dict] = []
        self.results: list[dict] = []
        self.welcome: dict | None = None
        self.ws: WSClient | None = None
        self.stop_flag = threading.Event()
        self.error: Exception | None = None
        self.kill_after = 0
        self.lock = threading.Lock()
        self.ios = "16.7"

    def run(self) -> None:
        try:
            path = f"/compute/ws?device={urllib.parse.quote(self.device)}&token={urllib.parse.quote(self.token)}"
            self.ws = WSClient(self.host, self.port, path)
            if self.ws.status != 101:
                raise RuntimeError(f"websocket upgrade failed: {self.ws.headers.splitlines()[0] if self.ws.headers else self.ws.status}")
            self.ws.send_json({"type": "hello", "features": self.features, "ios": self.ios, "model_cached": True})
            last_hb = time.time()
            while not self.stop_flag.is_set():
                if time.time() - last_hb > 1.5:
                    last_hb = time.time()
                    self.ws.send_json({"type": "heartbeat"})
                try:
                    msg = self.ws.recv_json(timeout=0.15)
                except socket.timeout:
                    continue
                except (EOFError, OSError):
                    break
                kind = msg.get("type")
                if kind == "welcome":
                    self.welcome = msg
                elif kind == "task":
                    self.tasks.append(msg)
                    if self.kill_after > 0:
                        self.kill_after -= 1
                        if self.kill_after == 0:
                            self.ws.close()
                            break
                    if self.delay:
                        time.sleep(self.delay)
                    if self.fail_first > 0:
                        self.fail_first -= 1
                        self.ws.send_json({"type": "result", "id": msg["id"], "ok": False, "error": "simulated device error", "ms": 5})
                        continue
                    res = jobops.run_host_task(msg["job_type"], {}, msg["payload"])
                    self.ws.send_json({"type": "result", "id": msg["id"], "ok": True, "result": res, "ms": 25})
                    with self.lock:
                        self.results.append({"id": msg["id"], "result": res})
                    if self.duplicate:
                        self.ws.send_json({"type": "result", "id": msg["id"], "ok": True, "result": res, "ms": 25})
        except Exception as exc:
            self.error = exc

    def send(self, obj) -> None:
        if self.ws is not None:
            self.ws.send_json(obj)

    def stop(self) -> None:
        self.stop_flag.set()
        if self.ws is not None:
            self.ws.close()
        self.join(timeout=3)


class ServerHarness:
    def __init__(self, tmp: Path, *, host: str = "127.0.0.1", host_workers: int = 2):
        self.tmp = tmp
        self.port = free_port()
        self.base = f"http://127.0.0.1:{self.port}"
        self.env = dict(os.environ,
                        FLUX_LINK_STATE=str(tmp / "link"),
                        FLUX_COMPUTE_STATE=str(tmp / "compute"),
                        FLUX_COMPUTE_PORT=str(self.port),
                        FLUX_COMPUTE_URL=self.base,
                        PYTHONDONTWRITEBYTECODE="1")
        self.log_path = tmp / f"serve-{host_workers}-{self.port}.log"
        self.log = open(self.log_path, "w")
        self.proc = subprocess.Popen([sys.executable, str(CLI), "serve", "--port", str(self.port), "--host", host,
                                      "--host-workers", str(host_workers)],
                                     env=self.env, stdout=self.log, stderr=subprocess.STDOUT, cwd=str(ROOT))
        self.host = host

    def wait_up(self) -> bool:
        return bool(wait_until(lambda: http_status("GET", self.base + "/compute/api/status", timeout=1.0)[0] == 200, 20.0))

    def cli(self, *args, timeout: float = 90.0) -> subprocess.CompletedProcess:
        return subprocess.run([sys.executable, str(CLI), *args], env=self.env, capture_output=True, text=True, timeout=timeout, cwd=str(ROOT))

    def status(self) -> dict:
        return http_json("GET", self.base + "/compute/api/status")[1]

    def job(self, jid: str) -> dict:
        return http_json("GET", self.base + f"/compute/api/jobs/{jid}")[1]

    def wait_job(self, jid: str, timeout: float = 30.0) -> dict:
        def done():
            j = self.job(jid)
            if j.get("status") == "failed":
                raise RuntimeError("job failed: " + str(j.get("error")))
            return j if j.get("status") == "done" else None
        return wait_until(done, timeout) or {}

    def pair_http(self, name: str, code: str | None = None):
        if code is None:
            out = self.cli("pair", name)
            self.assert_cli_ok(out)
            m = re.search(r"Pairing code:\s*(\d{6})", out.stdout)
            code = m.group(1) if m else ""
        st, body = http_json("POST", self.base + "/compute/api/pair", {"code": code, "name": name, "ios": "16.7"})
        return st, body, code

    @staticmethod
    def assert_cli_ok(out):
        if out.returncode != 0:
            raise RuntimeError(f"CLI failed ({out.returncode}): {out.stderr or out.stdout}")

    def worker(self, name: str, token: str, **kw) -> FakeIPad:
        w = FakeIPad("127.0.0.1", self.port, name, token, **kw)
        w.start()
        return w

    def wait_worker(self, name: str, status: str = "idle", timeout: float = 8.0) -> bool:
        def ok():
            for w in self.status().get("workers", []):
                if w["name"] == name and w["status"] == status:
                    return True
            return False
        return bool(wait_until(ok, timeout))

    def close(self) -> None:
        self.proc.terminate()
        try:
            self.proc.wait(timeout=6)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        self.log.close()


def test_e2e_combined():
    tmp = Path(tempfile.mkdtemp(prefix="flux-compute-e2e-"))
    srv = ServerHarness(tmp, host="0.0.0.0", host_workers=2)
    fc = load_script("flux_compute_mod", CLI)
    w = None
    try:
        check(srv.wait_up(), "server starts and answers /compute/api/status")
        # Static pages and assets
        for path, needle in [("/compute", "Speed comparison"), ("/compute/worker", "Pair with your PC")]:
            code, body = http_status("GET", srv.base + path)
            check(code == 200 and needle.encode() in body, f"GET {path} serves the page")
        for path in ("/compute/jobs.js", "/compute/task-worker.js"):
            code, body = http_status("GET", srv.base + path)
            check(code == 200 and b"FluxJobs" in body and len(body) > 1000, f"GET {path} serves the worker script")
        for name in ("deflate.wasm", "infer.wasm"):
            code, body = http_status("GET", srv.base + "/compute/wasm/" + name)
            want = (HOME / "web" / name).read_bytes()
            check(code == 200 and body[:4] == b"\x00asm" and body == want, f"GET /compute/wasm/{name} matches the committed WASM binary")
        code, body = http_status("GET", srv.base + "/compute/model.json")
        check(code == 200 and hashlib.sha256(body).hexdigest() == jobops.model_hash(), "GET /compute/model.json matches the model hash sent to workers")
        code, _ = http_status("GET", srv.base + "/favicon.ico")
        check(code == 204, "favicon returns 204 (no console noise)")
        check(http_status("GET", srv.base + "/compute/api/status")[0] == 200, "status is readable over loopback")
        st = srv.status()
        check(st["version"] == "1.0.0" and st["host_workers"] == 2 and st["can_manage"] is True and st["workers"] == [],
              "fresh status reports version, host workers and no devices")
        out = srv.cli("status")
        check(out.returncode == 0 and "Flux Compute 1.0.0" in out.stdout and "No devices paired yet" in out.stdout, "CLI status works")
        out = srv.cli("--version")
        check(out.returncode == 0 and "1.0.0" in out.stdout, "CLI --version prints 1.0.0")
        out = srv.cli("pair", "iPad-1")
        m = re.search(r"Pairing code:\s*(\d{6})", out.stdout)
        check(out.returncode == 0 and m is not None and f":{srv.port}/compute/worker?code={m.group(1) if m else ''}" in out.stdout,
              "CLI pair prints a code and the worker URL with the server port", out.stdout.replace("\n", " | ")[:160])
        code = m.group(1) if m else ""
        link_state = json.loads((tmp / "link/state.json").read_text())
        check(link_state["pair_code"] == code, "CLI pair writes the code into the shared Flux Link state")
        st_code, info = http_json("GET", srv.base + "/compute/api/pair-code")
        check(st_code == 200 and info.get("code") == code and info.get("worker_url", "").endswith("code=" + code) and info.get("expires_in") == 600,
              "host API returns the active pair code and worker URL")
        st_code, info2 = http_json("POST", srv.base + "/compute/api/pair-code", {})
        code2 = info2.get("code", "") if isinstance(info2, dict) else ""
        st_code, info3 = http_json("GET", srv.base + "/compute/api/pair-code")
        check(st_code == 200 and info3.get("code") == code2 and code2 != code and len(code2) == 6,
              "POST /api/pair-code makes a fresh code (and its body does not break the next request)")

        bad_st, bad_body = http_json("POST", srv.base + "/compute/api/pair", {"code": "000000" if code2 != "000000" else "111111", "name": "evil"})
        check(bad_st == 403 and "error" in bad_body, "pairing with a wrong code returns 403")
        pair_st, pair_body, _ = srv.pair_http("iPad-1", code2)
        token = pair_body.get("token", "") if isinstance(pair_body, dict) else ""
        check(pair_st == 200 and pair_body.get("device") == "iPad-1" and len(token) == 32, "pairing over HTTP returns device and token")
        reuse_st, _ = http_json("POST", srv.base + "/compute/api/pair", {"code": code2, "name": "iPad-2", "ios": "16.7"})
        check(reuse_st == 403, "the pair code cannot be reused")

        ws_bad = WSClient("127.0.0.1", srv.port, "/compute/ws?device=iPad-1&token=deadbeef")
        check(ws_bad.status == 403, "WebSocket rejects a wrong device token", str(ws_bad.status))
        ws_unknown = WSClient("127.0.0.1", srv.port, "/compute/ws?device=Nobody&token=" + "0" * 32)
        check(ws_unknown.status == 403, "WebSocket rejects an unknown device", str(ws_unknown.status))

        w = srv.worker("iPad-1", token, delay=0.001)
        check(srv.wait_worker("iPad-1", "idle"), "fake iPad worker connects over WebSocket")
        ws_info = next(x for x in srv.status()["workers"] if x["name"] == "iPad-1")
        check(ws_info["meta"].get("features", {}).get("offscreen") is True and ws_info["meta"].get("ios") == "16.7"
              and w.welcome and w.welcome.get("model_sha256") == jobops.model_hash() and w.welcome.get("version") == "1.0.0",
              "worker gets welcome with version and model hash; host sees its features and iPadOS version", json.dumps(ws_info["meta"]))

        # host-only baseline through the CLI
        hf = tmp / "hostonly.bin"
        hf.write_bytes(bytes(i % 251 for i in range(10000)))
        out_json = tmp / "hostonly.json"
        out = srv.cli("run", "hash", str(hf), "--host-only", "--chunk-size", "3000", "--out", str(out_json))
        check(out.returncode == 0 and "host alone (measured)" in (out.stdout + out.stderr), "CLI --host-only run succeeds and prints a measured baseline",
              (out.stdout + out.stderr)[-160:])
        res = json.loads(out_json.read_text())
        parts = [hashlib.sha256(hf.read_bytes()[i:i + 3000]).hexdigest() for i in range(0, 10000, 3000)]
        check(res["files"][0]["sha256_parts"] == parts and len(parts) == 4, "host-only hash has the right chunk digests")
        st = srv.status()
        hj = next(j for j in st["jobs"] if j["name"] == "hostonly.bin")
        check(hj["host_only"] is True and hj["host_chunks"] == 4 and hj["device_chunks"] == 0 and hj["comparison"]["host_only"] is True
              and hj["comparison"]["host_alone_seconds"] > 0 and hj["comparison"]["speedup"] == 1.0,
              "host-only job comparison records measured host-alone time", json.dumps(hj["comparison"]))

        # mixed job: PC and iPad both work, iPad sends duplicate results
        w.delay = 0.03
        w.duplicate = True
        mf = tmp / "mixed.bin"
        mf.write_bytes(os.urandom(60000))
        mout = tmp / "mixed.json"
        out = srv.cli("run", "hash", str(mf), "--chunk-size", "5000", "--out", str(mout))
        check(out.returncode == 0, "mixed CLI hash job succeeds", (out.stderr or out.stdout)[-160:])
        res = json.loads(mout.read_text())
        check(res["files"][0]["sha256_combined"] != "" and res["files"][0]["size"] == 60000, "mixed job produces the combined hash")
        mixed = next(j for j in srv.status()["jobs"] if j["name"] == "mixed.bin")
        check(mixed["status"] == "done" and mixed["total"] == 12 and mixed["device_chunks"] >= 1 and mixed["host_chunks"] >= 1
              and mixed["device_chunks"] + mixed["host_chunks"] == 12,
              "mixed job splits 12 chunks between the iPad and the PC", json.dumps({k: mixed[k] for k in ("device_chunks", "host_chunks", "total")}))
        check(mixed["duplicates_ignored"] >= 1, "duplicate results from the iPad are ignored and counted", str(mixed["duplicates_ignored"]))
        comp = mixed["comparison"]
        check(comp["host_alone_seconds"] is not None and comp["host_alone_seconds"] > 0 and comp["with_devices_seconds"] > 0
              and comp["speedup"] is not None and comp["host_rate"] > 0,
              "mixed job shows host-alone estimate and speedup", json.dumps(comp))
        w.duplicate = False
        w.delay = 0.001
        ws_info = next(x for x in srv.status()["workers"] if x["name"] == "iPad-1")
        check(ws_info["tasks_done"] >= 1 and ws_info["work"].get("bytes", 0) >= 5000 and ws_info["speed"].get("bytes", 0) > 0
              and ws_info["last_seen"] > 0 and ws_info["duplicates"] >= 1,
              "worker row shows tasks done, work done, speed, last seen and duplicate count", json.dumps({k: ws_info[k] for k in ("tasks_done", "work", "speed")}))

        # retry: first device task fails, the job still finishes
        w.fail_first = 1
        rf = tmp / "retry.bin"
        rf.write_bytes(os.urandom(20000))
        out = srv.cli("run", "hash", str(rf), "--chunk-size", "5000", "--out", str(tmp / "retry.json"))
        rj = next(j for j in srv.status()["jobs"] if j["name"] == "retry.bin")
        check(out.returncode == 0 and rj["status"] == "done" and rj["retries"] >= 1 and rj["failed"] == 0,
              "a failed device chunk is retried and the job still finishes", json.dumps({k: rj[k] for k in ("retries", "failed", "status")}))
        check(json.loads((tmp / "retry.json").read_text())["files"][0]["sha256_combined"] is not None, "retried job result is correct")
        check(w.error is None, "fake worker thread saw no errors", repr(w.error))

        # other job types over the live stack: CSV, text diff, gzip + zip download, AI
        csvp = tmp / "rows.csv"
        csvp.write_text("name,dept\n" + "".join(f"user{i},{'eng' if i % 2 == 0 else 'sales'}\n" for i in range(24)), encoding="utf-8")
        out = srv.cli("run", "csv-parse", str(csvp), "--filter", "dept=eng", "--select", "name", "--chunk-size", "80", "--out", str(tmp / "csv.json"))
        csv_res = json.loads((tmp / "csv.json").read_text()) if out.returncode == 0 else {}
        check(out.returncode == 0 and csv_res.get("count") == 12 and csv_res["rows"][0] == {"name": "user0"},
              "csv-parse runs over HTTP/WebSocket", str(csv_res.get("count") if csv_res else out.stderr))
        a = tmp / "a.txt"
        b = tmp / "b.txt"
        a.write_text("one\ntwo\nthree\nfour\n", encoding="utf-8")
        b.write_text("one\nTWO\nthree\nfour\nfive\n", encoding="utf-8")
        out = srv.cli("run", "text", str(a), str(b), "--op", "diff", "--chunk-size", "8", "--out", str(tmp / "diff.json"))
        diff_res = json.loads((tmp / "diff.json").read_text()) if out.returncode == 0 else {}
        check(out.returncode == 0 and diff_res.get("added") == 2 and diff_res.get("removed") == 1 and not diff_res.get("identical"),
              "text diff runs over HTTP/WebSocket", str({k: diff_res.get(k) for k in ("added", "removed")}) if diff_res else out.stderr[-120:])

        gzf = tmp / "big.dat"
        gzdata = (b"compress this repeated line of text! 0123456789\n" * 9000)
        gzf.write_bytes(gzdata)
        gzout = tmp / "big.dat.gz"
        out = srv.cli("run", "gzip", str(gzf), "--chunk-size", "100000", "--out", str(gzout))
        check(out.returncode == 0 and gzip.decompress(gzout.read_bytes()) == gzdata, "gzip runs over HTTP/WebSocket and decompresses to the original")
        gzjob = next(j for j in srv.status()["jobs"] if j["name"] == "big.dat" and j["type"] == "gzip")
        want_chunks = (len(gzdata) + 99999) // 100000
        check(gzjob["out_files"] == ["big.dat.gz"] and gzjob["device_chunks"] + gzjob["host_chunks"] == gzjob["total"]
              and gzjob["total"] == want_chunks and want_chunks >= 4,
              "gzip job lists its output file and all chunks", json.dumps({k: gzjob[k] for k in ("out_files", "total")}))
        zst, zdata = http_status("GET", srv.base + f"/compute/api/jobs/{gzjob['id']}/download")
        names = zipfile.ZipFile(io.BytesIO(zdata)).namelist() if zst == 200 else []
        check(zst == 200 and "result.json" in names and "out/big.dat.gz" in names
              and zipfile.ZipFile(io.BytesIO(zdata)).read("out/big.dat.gz") == gzout.read_bytes(),
              "job download is a zip with result.json and the output file", str(names))
        rst, rbody = http_json("GET", srv.base + f"/compute/api/jobs/{gzjob['id']}/result")
        check(rst == 200 and rbody.get("bytes_in") == len(gzdata) and rbody.get("bytes_out") == gzout.stat().st_size,
              "job result JSON is stored on the host and downloadable")
        aif = tmp / "ai.txt"
        aif.write_text("The app is fast and easy to use\nIt crashes every time I open it\n", encoding="utf-8")
        out = srv.cli("run", "ai", str(aif), "--out", str(tmp / "ai.json"))
        ai_res = json.loads((tmp / "ai.json").read_text()) if out.returncode == 0 else {}
        check(out.returncode == 0 and [i["label"] for i in ai_res.get("items", [])] == ["positive", "negative"]
              and ai_res.get("model") == "flux-sentiment-tiny", "ai classifier runs over HTTP/WebSocket", str(ai_res)[:120])

        # bench with the fake iPad connected
        w.delay = 0.0
        out = srv.cli("bench", "--size", "0.25", "--chunk-size", "65536")
        hm = re.search(r"Host alone \(measured\):\s+([\d.]+) s", out.stdout)
        wm = re.search(r"With iPads \(measured\):\s+([\d.]+) s", out.stdout)
        check(out.returncode == 0 and hm and wm and re.search(r"Speedup with iPads:\s+([\d.]+)x", out.stdout) is not None,
              "bench prints measured host-alone and with-iPads times", out.stdout.replace("\n", " | ")[:200])
        bench = srv.status().get("bench") or {}
        check(bench.get("size_bytes") == 262144 and bench.get("chunks") == 4 and bench.get("host_workers") == 2
              and bench.get("host_alone_seconds", 0) > 0 and bench.get("with_devices_seconds", 0) > 0
              and bench.get("device_chunks", 0) >= 1 and bench.get("host_chunks", 0) >= 1 and bench.get("speedup", 0) > 0,
              "bench result is stored for the host page (host and iPad both did chunks)", json.dumps(bench))

        # host Pause/Start over HTTP
        pst, pbody = http_json("POST", srv.base + "/compute/api/control", {"action": "pause"})
        check(pst == 200 and pbody.get("paused") is True and srv.status()["paused"] is True, "control pause pauses the queue")
        w.delay = 0.0
        out = srv.cli("run", "hash", "--text", "paused text", "--no-wait")
        m = re.search(r"queued (\S+):", out.stdout)
        paused_id = m.group(1) if m else ""
        time.sleep(0.6)
        pj = srv.job(paused_id) if paused_id else {}
        check(pj.get("status") == "running" and pj.get("pending") == 1 and pj.get("running") == 0 and pj.get("done") == 0,
              "a job waits in the queue while the host is paused (no device or host chunks sent)", json.dumps({k: pj.get(k) for k in ("pending", "running", "done")}))
        sst, sbody = http_json("POST", srv.base + "/compute/api/control", {"action": "start"})
        done = srv.wait_job(paused_id)
        check(sst == 200 and sbody.get("paused") is False and done.get("status") == "done", "control start resumes the job")
        rst, rbody = http_json("GET", srv.base + f"/compute/api/jobs/{paused_id}/result")
        check(rst == 200 and rbody["texts"][0]["sha256"] == hashlib.sha256(b"paused text").hexdigest(), "paused/resumed job has the right result")

        bad_st, _ = http_json("POST", srv.base + "/compute/api/control", {"action": "bogus"})
        check(bad_st == 400, "control rejects an unknown action")
        bad_st, _ = http_json("POST", srv.base + "/compute/api/jobs", {"type": "nope"})
        check(bad_st == 400, "job creation rejects an unknown type")
        bad_st, _ = http_json("GET", srv.base + "/compute/api/jobs/doesnotexist")
        check(bad_st == 404, "unknown job id returns 404")

        # Loopback-only guard through the LAN address (skipped if this machine cannot reach its own LAN IP)
        lan = fc.lan_ip()
        if lan and lan not in ("127.0.0.1", "localhost"):
            try:
                lres = http_json("GET", f"http://{lan}:{srv.port}/compute/api/status", timeout=4.0)
                remote_ok = lres[0] == 200
            except Exception:
                remote_ok = False
            if remote_ok:
                lst, lst_body = lres
                check(lst == 200 and lst_body.get("can_manage") is False, "status via the LAN address is read-only (can_manage false)")
                jst, _ = http_json("POST", f"http://{lan}:{srv.port}/compute/api/jobs", {"type": "hash", "opts": {"texts": ["x"]}}, timeout=4.0)
                check(jst == 403, "creating jobs via the LAN address is refused (403)", str(jst))
                pst2, _ = http_json("GET", f"http://{lan}:{srv.port}/compute/api/pair-code", timeout=4.0)
                check(pst2 == 403, "reading the pair code via the LAN address is refused (403)", str(pst2))
                pst3, _ = http_json("POST", f"http://{lan}:{srv.port}/compute/api/pair-code", {}, timeout=4.0)
                check(pst3 == 403, "making a pair code via the LAN address is refused (403)", str(pst3))
                rst, _ = http_json("POST", f"http://{lan}:{srv.port}/compute/api/control", {"action": "pause"}, timeout=4.0)
                check(rst == 403, "pause/start via the LAN address is refused (403)", str(rst))
                cst, cbody = http_status("GET", f"http://{lan}:{srv.port}/compute")
                check(cst == 200 and b"Speed comparison" in cbody, "host page opens read-only from the LAN address")
                dst, _ = http_json("GET", f"http://{lan}:{srv.port}/compute/api/jobs/{paused_id}/result", timeout=4.0)
                check(dst == 403, "job results via the LAN address are refused (403)", str(dst))
            else:
                skip("LAN address read-only checks", "could not connect to own LAN IP")

        # Pair failure rate limit (do this last: it blocks pairing from 127.0.0.1 for a minute)
        limited = False
        for i in range(14):
            st_bad, _ = http_json("POST", srv.base + "/compute/api/pair", {"code": f"{i:06d}" if f"{i:06d}" != "000000" else "999999", "name": "x"})
            if st_bad == 429:
                limited = True
                break
        check(limited, "pairing is rate limited after repeated wrong codes (HTTP 429)")
        st_after, _ = http_json("POST", srv.base + "/compute/api/pair", {"code": "123456", "name": "x"})
        check(st_after == 429, "a rate-limited address cannot keep guessing codes", str(st_after))
    finally:
        if w is not None:
            w.stop()
        srv.close()
        shutil.rmtree(tmp, ignore_errors=True)


def test_e2e_device_only():
    tmp = Path(tempfile.mkdtemp(prefix="flux-compute-solo-"))
    srv = ServerHarness(tmp, host="127.0.0.1", host_workers=0)
    w = w2 = None
    try:
        check(srv.wait_up(), "device-only server starts (host workers 0)")
        st, body, _ = srv.pair_http("iPad-Solo")
        token = body.get("token", "") if isinstance(body, dict) else ""
        check(st == 200 and len(token) == 32, "iPad-Solo pairs")
        w = srv.worker("iPad-Solo", token, delay=0.02)
        check(srv.wait_worker("iPad-Solo", "idle"), "iPad-Solo connects")

        data = os.urandom(40000)
        f = tmp / "solo.bin"
        f.write_bytes(data)
        out = srv.cli("run", "hash", str(f), "--chunk-size", "10000", "--out", str(tmp / "solo.json"))
        check(out.returncode == 0, "device-only hash job succeeds", (out.stderr or out.stdout)[-140:])
        res = json.loads((tmp / "solo.json").read_text())
        parts = [hashlib.sha256(data[i:i + 10000]).hexdigest() for i in range(0, 40000, 10000)]
        check(res["files"][0]["sha256_parts"] == parts, "device-only hash chunks match hashlib")
        st = srv.status()
        sj = next(j for j in st["jobs"] if j["name"] == "solo.bin")
        check(sj["device_chunks"] == 4 and sj["host_chunks"] == 0 and sj["comparison"]["host_alone_seconds"] is None
              and sj["comparison"]["with_devices_seconds"] > 0,
              "all 4 chunks ran on the iPad and the comparison has no host estimate", json.dumps(sj["comparison"]))
        check("host estimate not available" in (out.stdout + out.stderr), "CLI says when there is no host estimate")

        host_only = srv.cli("run", "hash", "--text", "x", "--host-only")
        check(host_only.returncode != 0 and "host-only" in (host_only.stdout + host_only.stderr).lower(),
              "host-only job is refused when host workers are 0", (host_only.stderr or host_only.stdout)[-100:])

        # Paused worker gets nothing; resume sends the chunk.
        w.send({"type": "paused", "reason": "hidden"})
        check(srv.wait_worker("iPad-Solo", "paused"), "host marks the worker paused when the page says it is hidden")
        out = srv.cli("run", "hash", "--text", "hidden tab text", "--no-wait")
        m = re.search(r"queued (\S+):", out.stdout)
        pj_id = m.group(1) if m else ""
        time.sleep(0.6)
        pj = srv.job(pj_id) if pj_id else {}
        check(pj.get("status") == "running" and pj.get("pending") == 1 and pj.get("running") == 0,
              "no chunk is sent to a paused iPad", json.dumps({k: pj.get(k) for k in ("pending", "running", "done")}))
        w.send({"type": "resumed"})
        done = srv.wait_job(pj_id)
        check(done.get("status") == "done" and done.get("device_chunks") == 1 and done.get("done") == 1,
              "resumed iPad gets the queued chunk and finishes it")
        rst, rbody = http_json("GET", srv.base + f"/compute/api/jobs/{pj_id}/result")
        check(rst == 200 and rbody["texts"][0]["sha256"] == hashlib.sha256(b"hidden tab text").hexdigest(), "hidden-tab job result is correct")

        # Disconnect mid-chunk: the chunk goes back to the queue; a reconnected worker finishes it.
        w.delay = 0.02
        w.kill_after = 1
        big = os.urandom(60000)
        bf = tmp / "drop.bin"
        bf.write_bytes(big)
        out = srv.cli("run", "hash", str(bf), "--chunk-size", "10000", "--no-wait")
        m = re.search(r"queued (\S+):", out.stdout)
        drop_id = m.group(1) if m else ""
        check(wait_until(lambda: any(j["id"] == drop_id and j["pending"] == 6 for j in srv.status()["jobs"]), 5.0),
              "worker drops its connection after taking one chunk; the chunk is back in the queue")
        dropped = srv.job(drop_id)
        check(dropped["pending"] == 6 and dropped["running"] == 0 and dropped["done"] == 0 and dropped["retries"] >= 1,
              "abandoned chunk is pending again and counted as a retry", json.dumps({k: dropped.get(k) for k in ("pending", "running", "done", "retries")}))
        w.stop()
        w = None
        w2 = srv.worker("iPad-Solo", token, delay=0.005)
        done = srv.wait_job(drop_id)
        check(done.get("status") == "done" and done.get("device_chunks") == 6 and done.get("done") == 6 and done.get("retries", 0) >= 1,
              "reconnected iPad finishes all 6 chunks of the dropped job", json.dumps({k: done.get(k) for k in ("done", "retries", "device_chunks")}))
        rst, rbody = http_json("GET", srv.base + f"/compute/api/jobs/{drop_id}/result")
        pts = [hashlib.sha256(big[i:i + 10000]).hexdigest() for i in range(0, 60000, 10000)]
        check(rst == 200 and rbody["files"][0]["sha256_parts"] == pts, "job result after reconnect is correct")
        w2.stop()
        w2 = None
        check(wait_until(lambda: not any(x["name"] == "iPad-Solo" and x["connected"] for x in srv.status()["workers"]), 5.0),
              "offline worker shows as not connected")
        check("iPad-Solo: offline" in srv.cli("status").stdout, "CLI status shows the iPad offline")
    finally:
        for x in (w, w2):
            if x is not None:
                x.stop()
        srv.close()
        shutil.rmtree(tmp, ignore_errors=True)


def test_cli_helpers():
    fc = load_script("flux_compute_mod_cli", CLI)
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        (td / "files" / "sub").mkdir(parents=True)
        (td / "files" / "b.txt").write_text("b")
        (td / "files" / "sub" / "a.txt").write_text("a")
        inputs = fc.collect_inputs([str(td / "files")])
        check([n for n, _ in inputs] == ["files/b.txt", "files/sub/a.txt"], "collect_inputs walks a folder in sorted order",
              str([n for n, _ in inputs]))
        one = fc.collect_inputs([str(td / "files" / "b.txt")])
        check([n for n, _ in one] == ["b.txt"], "collect_inputs uses the plain file name for a single file")
        try:
            fc.collect_inputs([str(td / "missing")])
            check(False, "collect_inputs rejects a missing path")
        except fc.CliError:
            check(True, "collect_inputs rejects a missing path")
        check(fc.clean_device_name("A" * 80) == "A" * 40, "device names are capped at 40 characters")
        check(fc.fmt_seconds(None) == "n/a" and fc.fmt_seconds(1.234) == "1.23 s", "seconds formatting")
        check(fc.default_host_workers() >= 1 and fc.default_host_workers() <= 8, "default host workers stay between 1 and 8")
        check(fc.VERSION == "1.0.0" and jobops.VERSION == "1.0.0" and scheduler.VERSION == "1.0.0",
              "server, job code and scheduler all report version 1.0.0")


def main() -> int:
    for fn in (test_scheduler_chunking, test_scheduler_dispatch_and_dedupe, test_scheduler_retry_backoff,
               test_scheduler_disconnect_and_timeouts, test_scheduler_pause_and_host_compare,
               test_job_hash, test_job_csv, test_job_json, test_job_text, test_job_image, test_job_compress, test_job_ai,
               test_pairing, test_e2e_combined, test_e2e_device_only, test_cli_helpers):
        run_section(fn)
    print(f"\nFlux Compute tests: {PASS} passed, {FAIL} failed, {SKIP} skipped")
    return 1 if FAIL else 0


if __name__ == "__main__":
    raise SystemExit(main())
