"""Flux Compute scheduler: queue, leases, retries, dedupe and job stats.

Pure Python, no I/O. The server (flux-compute) owns sockets and files and
passes a `finalizer(job, ordered_results) -> (result, out_files)` callback
and a `send(message)` callback per worker. Unit tests drive this directly
with a fake clock.
"""
from __future__ import annotations

import threading
import time
import uuid

VERSION = "1.0.0"


class Scheduler:
    def __init__(self, *, clock=time.time, finalizer=None, on_change=None, host_workers=4,
                 lease_timeout=20.0, heartbeat_timeout=15.0, max_attempts=3,
                 backoff_base=0.5, backoff_max=8.0, version=VERSION):
        self.version = version
        self.clock = clock
        self.finalizer = finalizer
        self.on_change = on_change
        self.host_workers = max(0, int(host_workers))
        self.lease_timeout = float(lease_timeout)
        self.heartbeat_timeout = float(heartbeat_timeout)
        self.max_attempts = max(1, int(max_attempts))
        self.backoff_base = float(backoff_base)
        self.backoff_max = float(backoff_max)
        self.lock = threading.RLock()
        self.cond = threading.Condition(self.lock)
        self.host_cond = self.cond  # host threads wait for work here
        self.jobs: list[dict] = []
        self.jobs_by_id: dict[str, dict] = {}
        self.workers: dict[str, dict] = {}
        self.paused = False

    # ── Lookups ────────────────────────────────────────────────────────────
    def _find_task_locked(self, task_id: str):
        for job in self.jobs:
            for task in job["tasks"]:
                if task["id"] == task_id:
                    return job, task
        return None, None

    def job(self, job_id: str):
        with self.lock:
            return self.jobs_by_id.get(job_id)

    def _active_pause_locked(self, job: dict, now: float) -> float:
        total = float(job.get("paused_seconds", 0.0))
        if job.get("pause_started"):
            total += max(0.0, now - job["pause_started"])
        return total

    def _comparison_locked(self, job: dict, now: float) -> dict:
        total_cost = float(job["total_cost"])
        end = job.get("finished") or now
        actual = max(0.001, end - job["started"] - self._active_pause_locked(job, now))
        host_chunks = int(job["host_done"])
        device_chunks = int(job["devices_done"])
        host_cost = float(job["host_cost_done"])
        host_seconds = float(job["host_seconds_sum"])
        host_rate = (host_cost / host_seconds) if host_seconds > 0 and host_cost > 0 else 0.0
        hw = int(job.get("host_workers") or self.host_workers)
        base = {"host_chunks": host_chunks, "device_chunks": device_chunks,
                "host_work": round(host_cost, 3), "device_work": round(float(job["device_cost_done"]), 3),
                "unit": job["unit"], "host_workers": hw, "host_rate": round(host_rate, 3)}
        if job.get("host_only"):
            return dict(base, host_only=True, host_alone_seconds=round(actual, 3), host_alone_measured=True,
                        with_devices_seconds=round(actual, 3), speedup=1.0)
        host_alone = (total_cost / (host_rate * hw)) if (host_rate > 0 and hw > 0) else None
        return dict(base, host_only=False,
                    host_alone_seconds=round(host_alone, 3) if host_alone is not None else None,
                    host_alone_measured=False, with_devices_seconds=round(actual, 3),
                    speedup=round(host_alone / actual, 3) if host_alone is not None else None)

    # ── Workers ────────────────────────────────────────────────────────────
    def _new_worker(self, name: str) -> dict:
        return {"name": name, "connected": False, "paused": False, "send": None, "last_seen": 0.0,
                "connected_since": 0.0, "current_task": None, "task_started": 0.0, "tasks_done": 0,
                "failed_tasks": 0, "duplicates": 0, "work": {}, "recent": [], "avg_ms": 0.0,
                "meta": {}, "status_reason": ""}

    def connect_worker(self, name: str, send_fn, meta: dict | None = None):
        with self.lock:
            now = self.clock()
            w = self.workers.get(name)
            if w is None:
                w = self._new_worker(name)
                self.workers[name] = w
            else:
                for job in self.jobs:
                    if job["status"] != "running":
                        continue
                    for task in job["tasks"]:
                        if task["status"] == "leased" and task.get("lease_dev") == name:
                            self._requeue_task_locked(job, task, now, "device reconnected", backoff=False)
                w["current_task"] = None
            w["connected"] = True
            w["paused"] = False
            w["send"] = send_fn
            w["last_seen"] = now
            w["connected_since"] = now
            w["status_reason"] = ""
            if meta:
                w["meta"] = dict(meta)
            messages = self._pump_locked(now)
            self.host_cond.notify_all()
        self._send_messages(messages)

    def disconnect_worker(self, name: str, reason: str = "disconnected"):
        with self.lock:
            now = self.clock()
            w = self.workers.get(name)
            if not w or not w["connected"]:
                return
            self._mark_disconnected_locked(name, now, reason)
            messages = self._pump_locked(now)
            self.host_cond.notify_all()
        self._send_messages(messages)

    def _mark_disconnected_locked(self, name: str, now: float, reason: str = "disconnected"):
        w = self.workers.get(name)
        if not w or not w["connected"]:
            return
        w["connected"] = False
        w["paused"] = False
        w["send"] = None
        w["current_task"] = None
        w["status_reason"] = reason
        for job in self.jobs:
            if job["status"] != "running":
                continue
            for task in job["tasks"]:
                if task["status"] == "leased" and task.get("lease_dev") == name:
                    self._requeue_task_locked(job, task, now, "device " + reason, backoff=False)

    def worker_paused(self, name: str, reason: str = "hidden"):
        with self.lock:
            now = self.clock()
            w = self.workers.get(name)
            if not w or not w["connected"]:
                return
            w["paused"] = True
            w["last_seen"] = now
            w["status_reason"] = reason
            for job in self.jobs:
                if job["status"] != "running":
                    continue
                for task in job["tasks"]:
                    if task["status"] == "leased" and task.get("lease_dev") == name:
                        w["current_task"] = None
                        self._requeue_task_locked(job, task, now, "device paused", backoff=False)
            messages = self._pump_locked(now)
            self.host_cond.notify_all()
        self._send_messages(messages)

    def worker_resumed(self, name: str):
        with self.lock:
            now = self.clock()
            w = self.workers.get(name)
            if not w or not w["connected"]:
                return
            w["paused"] = False
            w["last_seen"] = now
            w["status_reason"] = ""
            messages = self._pump_locked(now)
            self.host_cond.notify_all()
        self._send_messages(messages)

    def heartbeat(self, name: str):
        with self.lock:
            w = self.workers.get(name)
            if w and w["connected"]:
                w["last_seen"] = self.clock()

    # ── Dispatch ───────────────────────────────────────────────────────────
    def _pump_locked(self, now: float) -> list:
        messages = []
        if self.paused:
            self.host_cond.notify_all()
            return messages
        for job in self.jobs:
            if job["status"] != "running" or job.get("host_only"):
                continue
            for name in sorted(self.workers):
                w = self.workers[name]
                if not w["connected"] or w["paused"] or w["current_task"]:
                    continue
                task = None
                for t in job["tasks"]:
                    if t["status"] == "pending" and not t.get("host_only") and t["available_at"] <= now:
                        task = t
                        break
                if task is None:
                    break
                task["status"] = "leased"
                task["lease_dev"] = name
                task["lease_until"] = now + self.lease_timeout
                task["started_at"] = now
                w["current_task"] = task["id"]
                w["task_started"] = now
                messages.append((w.get("send"), name, {
                    "type": "task", "id": task["id"], "job": job["id"], "job_type": job["type"],
                    "index": task["index"], "cost": task["cost"], "unit": task["unit"],
                    "payload": task["payload"],
                }))
        self.host_cond.notify_all()
        return messages

    def _send_messages(self, messages: list) -> None:
        for item in messages:
            send, name, msg = item
            if send is None:
                continue
            try:
                send(msg)
            except Exception:
                with self.lock:
                    now = self.clock()
                    self._mark_disconnected_locked(name, now, "send failed")
                    more = self._pump_locked(now)
                self._send_messages(more)

    def pump(self):
        with self.lock:
            messages = self._pump_locked(self.clock())
        self._send_messages(messages)

    def broadcast(self, message: dict):
        with self.lock:
            targets = [(w.get("send"), name) for name, w in sorted(self.workers.items()) if w["connected"] and w.get("send")]
        for send, name in targets:
            try:
                send(message)
            except Exception:
                with self.lock:
                    self._mark_disconnected_locked(name, self.clock(), "send failed")

    # ── Host side ──────────────────────────────────────────────────────────
    def claim_for_host(self, timeout: float = 0.0):
        """Claim one pending task for a host worker. Returns None when idle."""
        start = time.time()
        with self.cond:
            while True:
                if not self.paused:
                    now = self.clock()
                    for job in self.jobs:
                        if job["status"] != "running" or not job.get("host_enabled", True):
                            continue
                        for task in job["tasks"]:
                            if task["status"] == "pending" and task["available_at"] <= now:
                                task["status"] = "leased"
                                task["lease_dev"] = "host"
                                task["lease_until"] = None
                                task["started_at"] = now
                                return {"job_id": job["id"], "task_id": task["id"], "job_type": job["type"],
                                        "opts": job.get("opts") or {}, "payload": task["payload"],
                                        "index": task["index"], "cost": task["cost"], "unit": task["unit"]}
                if timeout <= 0:
                    return None
                remaining = timeout - (time.time() - start)
                if remaining <= 0:
                    return None
                self.cond.wait(min(remaining, 0.5))

    def submit_host_result(self, job_id: str, task_id: str, ok: bool, result=None, duration: float = 0.0, error: str = ""):
        tickets = []
        with self.lock:
            now = self.clock()
            job = self.jobs_by_id.get(job_id)
            task = None
            if job:
                for t in job["tasks"]:
                    if t["id"] == task_id:
                        task = t
                        break
            if job is None or task is None or task["status"] == "done":
                if job is not None:
                    job["duplicates_ignored"] += 1
                return {"accepted": False}
            if task["status"] != "leased" or task.get("lease_dev") != "host":
                job["stale_results"] = job.get("stale_results", 0) + 1
                return {"accepted": False, "stale": True}
            duration = max(1e-6, float(duration or 0.0))
            task["lease_dev"] = None
            task["lease_until"] = None
            if ok:
                task["status"] = "done"
                task["result"] = result
                task["error"] = None
                job["done"] += 1
                job["host_done"] += 1
                job["host_cost_done"] += task["cost"]
                job["host_seconds_sum"] += duration
            else:
                task["status"] = "failed"
                task["error"] = str(error or "host task failed")[:600]
                job["failed"] += 1
                job["error"] = task["error"]
            messages = self._pump_locked(now)
            ticket = self._take_finalize_locked(job)
            if ticket:
                tickets.append(ticket)
        self._send_messages(messages)
        for ticket in tickets:
            self._finish_finalize(ticket)
        return {"accepted": True}

    # ── Worker results ─────────────────────────────────────────────────────
    def submit_result(self, name: str, task_id: str, ok: bool, result=None, error: str = "", ms=None):
        tickets = []
        with self.lock:
            now = self.clock()
            worker = self.workers.get(name)
            job, task = self._find_task_locked(task_id)
            if job is None or worker is None:
                return {"accepted": False, "ignored": True}
            worker["last_seen"] = now
            if task["status"] == "done":
                job["duplicates_ignored"] += 1
                worker["duplicates"] = worker.get("duplicates", 0) + 1
                return {"accepted": False, "duplicate": True}
            if task["status"] != "leased" or task.get("lease_dev") != name:
                job["stale_results"] = job.get("stale_results", 0) + 1
                if worker.get("current_task") == task_id:
                    worker["current_task"] = None
                return {"accepted": False, "stale": True}
            if ms not in (None, ""):
                try:
                    seconds = max(0.001, float(ms) / 1000.0)
                except (TypeError, ValueError):
                    seconds = max(0.001, now - float(task.get("started_at") or now))
            else:
                seconds = max(0.001, now - float(task.get("started_at") or now))
            if worker.get("current_task") == task_id:
                worker["current_task"] = None
            task["lease_dev"] = None
            task["lease_until"] = None
            if ok:
                task["status"] = "done"
                task["result"] = result
                task["error"] = None
                job["done"] += 1
                job["devices_done"] += 1
                job["device_cost_done"] += task["cost"]
                worker["tasks_done"] += 1
                unit = task["unit"]
                worker["work"][unit] = worker["work"].get(unit, 0.0) + float(task["cost"])
                worker["recent"].append((unit, float(task["cost"]), seconds))
                worker["recent"] = worker["recent"][-20:]
                prev = float(worker.get("avg_ms", 0.0))
                worker["avg_ms"] = seconds * 1000.0 if prev <= 0 else prev * 0.7 + seconds * 1000.0 * 0.3
            else:
                msg = str(error or "worker task failed")[:600]
                task["error"] = msg
                task["attempts"] += 1
                task["failures"] += 1
                job["retries"] += 1
                worker["failed_tasks"] += 1
                if job.get("host_enabled", True) and task["attempts"] >= self.max_attempts:
                    task["status"] = "pending"
                    task["host_only"] = True
                    task["available_at"] = now
                elif not job.get("host_enabled", True) and task["attempts"] >= self.max_attempts:
                    task["status"] = "failed"
                    job["failed"] += 1
                    job["error"] = msg
                else:
                    delay = min(self.backoff_max, self.backoff_base * (2 ** max(0, task["failures"] - 1)))
                    task["status"] = "pending"
                    task["available_at"] = now + delay
            messages = self._pump_locked(now)
            ticket = self._take_finalize_locked(job)
            if ticket:
                tickets.append(ticket)
        self._send_messages(messages)
        for ticket in tickets:
            self._finish_finalize(ticket)
        return {"accepted": True}

    def _requeue_task_locked(self, job: dict, task: dict, now: float, reason: str, backoff: bool = False, count_retry: bool = True):
        prev_dev = task.get("lease_dev")
        if prev_dev and prev_dev != "host":
            w = self.workers.get(prev_dev)
            if w and w.get("current_task") == task["id"]:
                w["current_task"] = None
        task["lease_dev"] = None
        task["lease_until"] = None
        task["started_at"] = 0.0
        task["attempts"] += 1
        task["last_error"] = reason
        if count_retry:
            job["retries"] += 1
        if job.get("host_enabled", True) and task["attempts"] >= self.max_attempts:
            task["host_only"] = True
            task["available_at"] = now
        else:
            if backoff:
                fail_n = max(1, task.get("failures", 1))
                task["available_at"] = now + min(self.backoff_max, self.backoff_base * (2 ** (fail_n - 1)))
            else:
                task["available_at"] = now
        task["status"] = "pending"

    def tick(self):
        tickets = []
        with self.lock:
            now = self.clock()
            for job in self.jobs:
                if job["status"] != "running":
                    continue
                for task in job["tasks"]:
                    if (task["status"] == "leased" and task.get("lease_dev") != "host"
                            and task.get("lease_until") is not None and task["lease_until"] <= now):
                        self._requeue_task_locked(job, task, now, "lease timeout", backoff=False)
            for name, w in list(self.workers.items()):
                if w["connected"] and now - w["last_seen"] > self.heartbeat_timeout:
                    self._mark_disconnected_locked(name, now, "heartbeat timeout")
            messages = self._pump_locked(now)
            self.host_cond.notify_all()
        self._send_messages(messages)
        return messages

    # ── Jobs ───────────────────────────────────────────────────────────────
    def add_job(self, job_type: str, tasks: list[dict], *, name: str = "", opts: dict | None = None,
                job_id: str | None = None, inputs: list[dict] | None = None, host_only: bool = False,
                host_enabled: bool = True):
        now = self.clock()
        job_id = job_id or uuid.uuid4().hex[:8]
        task_objs = []
        for i, t in enumerate(tasks):
            index = int(t.get("index", i))
            task_objs.append({
                "id": f"{job_id}-{index}", "job_id": job_id, "index": index,
                "cost": float(t.get("cost", 0.0)), "unit": t.get("unit", "units"),
                "payload": t["payload"], "status": "pending", "attempts": 0, "failures": 0,
                "available_at": now, "lease_dev": None, "lease_until": None, "result": None,
                "error": None, "host_only": bool(host_only), "started_at": 0.0,
            })
        total_cost = sum(t["cost"] for t in task_objs)
        unit = task_objs[0]["unit"] if task_objs else (opts or {}).get("unit", "units")
        job = {
            "id": job_id, "type": job_type, "name": name or job_type, "opts": opts or {}, "status": "running",
            "created": now, "started": now, "finished": None, "paused_seconds": 0.0,
            "pause_started": now if self.paused else None, "tasks": task_objs, "total": len(task_objs),
            "done": 0, "failed": 0, "retries": 0, "duplicates_ignored": 0, "stale_results": 0,
            "devices_done": 0, "host_done": 0, "host_only": bool(host_only),
            "host_enabled": bool(host_enabled), "host_workers": self.host_workers,
            "total_cost": total_cost, "unit": unit, "host_cost_done": 0.0, "host_seconds_sum": 0.0,
            "device_cost_done": 0.0, "error": "", "result": None, "out_files": [],
            "finalizing": False, "inputs": inputs or [], "comparison": None, "last_host_claim": 0.0,
        }
        with self.lock:
            self.jobs.append(job)
            self.jobs_by_id[job_id] = job
            messages = self._pump_locked(now)
            self.host_cond.notify_all()
            ticket = self._take_finalize_locked(job)
        self._send_messages(messages)
        if ticket:
            self._finish_finalize(ticket)
        return job

    def _take_finalize_locked(self, job: dict):
        if job.get("finalizing") or job["status"] != "running":
            return None
        if any(t["status"] in ("pending", "leased") for t in job["tasks"]):
            return None
        now = self.clock()
        job["finalizing"] = True
        job["finished"] = now
        if job.get("pause_started"):
            job["paused_seconds"] += max(0.0, now - job["pause_started"])
            job["pause_started"] = None
        failed = job["failed"] > 0
        job["status"] = "merging"
        job["comparison"] = self._comparison_locked(job, now)
        results = [t["result"] for t in sorted(job["tasks"], key=lambda t: t["index"]) if t["status"] == "done"]
        errors = [t.get("error") for t in job["tasks"] if t["status"] == "failed" and t.get("error")]
        return {"job_id": job["id"], "results": results, "failed": failed, "errors": errors}

    def _finish_finalize(self, ticket: dict):
        job_id = ticket["job_id"]
        err = ""
        result = None
        out_names: list[str] = []
        if ticket["failed"]:
            err = ticket["errors"][0] if ticket["errors"] else "one or more task operations failed"
        else:
            try:
                with self.lock:
                    job = self.jobs_by_id[job_id]
                    job_view = {"id": job["id"], "type": job["type"], "name": job["name"],
                                "opts": job["opts"], "inputs": job["inputs"]}
                if self.finalizer is not None:
                    result, out_names = self.finalizer(job_view, ticket["results"])
                else:
                    result, out_names = {}, []
            except Exception as exc:
                err = str(exc)
        with self.lock:
            job = self.jobs_by_id[job_id]
            job["finalizing"] = False
            if err:
                job["status"] = "failed"
                job["error"] = err
            else:
                job["status"] = "done"
                job["result"] = result
                job["out_files"] = list(out_names or [])
            if self.on_change:
                cb = self.on_change
            else:
                cb = None
        if cb:
            cb(job)

    def set_paused(self, paused: bool):
        with self.lock:
            paused = bool(paused)
            if self.paused == paused:
                return False
            now = self.clock()
            self.paused = paused
            for job in self.jobs:
                if job["status"] != "running":
                    continue
                if paused:
                    if not job.get("pause_started"):
                        job["pause_started"] = now
                else:
                    if job.get("pause_started"):
                        job["paused_seconds"] += max(0.0, now - job["pause_started"])
                        job["pause_started"] = None
            messages = self._pump_locked(now)
            self.host_cond.notify_all()
        self._send_messages(messages)
        return True

    # ── Snapshots for the web page and API ─────────────────────────────────
    def _job_public_locked(self, job: dict, now: float) -> dict:
        pending = sum(1 for t in job["tasks"] if t["status"] == "pending")
        leased = sum(1 for t in job["tasks"] if t["status"] == "leased")
        comp = job.get("comparison")
        if comp is None and job["status"] in ("running", "merging"):
            comp = self._comparison_locked(job, now)
        return {
            "id": job["id"], "type": job["type"], "name": job["name"], "status": job["status"],
            "created": job["created"], "started": job["started"], "finished": job["finished"],
            "total": job["total"], "done": job["done"], "failed": job["failed"],
            "pending": pending, "running": leased, "retries": job["retries"],
            "duplicates_ignored": job["duplicates_ignored"], "stale_results": job.get("stale_results", 0),
            "host_only": job.get("host_only", False), "host_enabled": job.get("host_enabled", True),
            "comparison": comp, "out_files": list(job.get("out_files") or []),
            "result_ready": job["status"] == "done" and job.get("result") is not None,
            "error": job.get("error", ""), "progress": (round((job["done"] + job["failed"]) / job["total"], 3) if job["total"] else 1.0),
            "host_chunks": job["host_done"], "device_chunks": job["devices_done"],
        }

    def workers_snapshot(self) -> list[dict]:
        now = self.clock()
        out = []
        with self.lock:
            for name in sorted(self.workers):
                w = self.workers[name]
                cur = None
                if w.get("current_task"):
                    job, task = self._find_task_locked(w["current_task"])
                    if job and task:
                        cur = {"id": task["id"], "job": job["id"], "job_type": job["type"],
                               "index": task["index"], "cost": task["cost"], "unit": task["unit"]}
                totals: dict[str, float] = {}
                sec_sum = 0.0
                for unit, cost, sec in w.get("recent", []):
                    totals[unit] = totals.get(unit, 0.0) + cost
                    sec_sum += sec
                speed = {u: round(v / sec_sum, 2) if sec_sum > 0 else 0.0 for u, v in totals.items()}
                if not w["connected"]:
                    status = "offline"
                elif w["paused"]:
                    status = "paused"
                elif cur:
                    status = "working"
                else:
                    status = "idle"
                out.append({
                    "name": name, "status": status, "connected": w["connected"], "paused": w["paused"],
                    "current_task": cur, "tasks_done": w["tasks_done"], "failed_tasks": w["failed_tasks"],
                    "duplicates": w.get("duplicates", 0), "work": {u: round(v, 2) for u, v in w["work"].items()},
                    "speed": speed, "last_seen": w["last_seen"], "avg_ms": round(w.get("avg_ms", 0.0), 1),
                    "status_reason": w.get("status_reason", ""), "meta": w.get("meta", {}),
                })
        return out

    def jobs_snapshot(self) -> list[dict]:
        now = self.clock()
        with self.lock:
            return [self._job_public_locked(j, now) for j in reversed(self.jobs)]

    def job_detail(self, job_id: str):
        with self.lock:
            job = self.jobs_by_id.get(job_id)
            if not job:
                return None
            now = self.clock()
            pub = self._job_public_locked(job, now)
            pub["tasks"] = [{"id": t["id"], "index": t["index"], "status": t["status"],
                             "attempts": t["attempts"], "lease_dev": t.get("lease_dev"),
                             "error": t.get("error"), "cost": t["cost"], "unit": t["unit"]}
                            for t in job["tasks"]]
            return pub

    def status(self) -> dict:
        now = self.clock()
        with self.lock:
            jobs = [self._job_public_locked(j, now) for j in reversed(self.jobs)]
            pending = sum(j["pending"] for j in jobs)
            running = sum(j["running"] for j in jobs)
            totals = {
                "device_chunks": sum(j["device_chunks"] for j in jobs),
                "host_chunks": sum(j["host_chunks"] for j in jobs),
                "duplicates_ignored": sum(j["duplicates_ignored"] for j in jobs),
                "retries": sum(j["retries"] for j in jobs),
            }
        return {"version": self.version, "paused": self.paused, "now": now, "host_workers": self.host_workers,
                "workers": self.workers_snapshot(), "jobs": jobs,
                "queue": {"pending": pending, "running": running}, "totals": totals}
