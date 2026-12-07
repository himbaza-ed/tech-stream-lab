#!/usr/bin/env python3
"""TechStream's deliberately buggy web server.

Standard library only, so the instance needs nothing beyond the OS Python.

Normal endpoints (always open):
  GET /          200, JSON describing this instance
  GET /work      200 after a small amount of simulated work (use this for traffic)
  GET /health    200 always. The ALB health check. It is exempt from fault
                 injection on purpose, so chaos produces 5xx *errors* for the
                 alarm to catch instead of the ALB quietly replacing instances.

Fault injection (needs the X-Chaos-Token header; disabled if CHAOS_TOKEN is unset):
  GET  /chaos/status
  POST /chaos/errors?rate=0.8&duration=300   fail this fraction of requests with HTTP 500
  POST /chaos/latency?ms=1500&duration=300   add this much delay to every request
  POST /chaos/cpu?seconds=120&workers=2      burn CPU in child processes
  POST /chaos/reset                          clear every fault

Fault state is per instance and in memory. A restart of the service clears it,
which is what makes "restart the service" a real remediation. Errors and
latency expire on their own after `duration` seconds (default 300, max 3600) so
a forgotten chaos run does not linger.
"""

import hmac
import json
import os
import random
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(os.environ.get("PORT", "8080"))
CHAOS_TOKEN = os.environ.get("CHAOS_TOKEN", "")
HOSTNAME = socket.gethostname()

DEFAULT_DURATION = 300
MAX_DURATION = 3600
MAX_CPU_SECONDS = 600
MAX_LATENCY_MS = 30000

_lock = threading.Lock()
_faults = {
    "error_rate": 0.0,
    "errors_until": 0.0,
    "latency_ms": 0,
    "latency_until": 0.0,
}
_cpu_procs = []


def _clamp(value, low, high):
    return max(low, min(high, value))


def _active_faults():
    """Current fault settings, treating expired ones as cleared."""
    now = time.time()
    with _lock:
        error_rate = _faults["error_rate"] if now < _faults["errors_until"] else 0.0
        latency_ms = _faults["latency_ms"] if now < _faults["latency_until"] else 0
        _cpu_procs[:] = [p for p in _cpu_procs if p.poll() is None]
        cpu_workers = len(_cpu_procs)
    return error_rate, latency_ms, cpu_workers


def _reset_faults():
    with _lock:
        _faults.update(error_rate=0.0, errors_until=0.0, latency_ms=0, latency_until=0.0)
        for proc in _cpu_procs:
            proc.kill()
        _cpu_procs.clear()


def _start_cpu_burn(seconds, workers):
    with _lock:
        # Replace any burn already running. Repeated calls (the chaos script keeps
        # calling until it has reached every instance) must not stack workers.
        for proc in _cpu_procs:
            proc.kill()
        _cpu_procs.clear()
        for _ in range(workers):
            # Each worker stops itself at the deadline; /chaos/reset and a service
            # restart (which kills the whole cgroup) end them early.
            burn = f"import time\nend = time.time() + {int(seconds)}\nwhile time.time() < end: pass"
            _cpu_procs.append(subprocess.Popen([sys.executable, "-c", burn]))


class Handler(BaseHTTPRequestHandler):
    server_version = "techstream-app"
    protocol_version = "HTTP/1.1"

    # ---- plumbing -----------------------------------------------------------

    def _send(self, status, body):
        payload = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)
        self._status = status

    def log_message(self, fmt, *args):  # silence the default stderr access log
        pass

    def _log(self, started):
        # One JSON object per line: the CloudWatch agent ships this file as-is.
        record = {
            "ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "host": HOSTNAME,
            "method": self.command,
            "path": self.path.split("?", 1)[0],
            "status": getattr(self, "_status", 0),
            "ms": round((time.time() - started) * 1000, 1),
        }
        print(json.dumps(record), flush=True)

    def _authorised(self):
        if not CHAOS_TOKEN:
            return False
        supplied = self.headers.get("X-Chaos-Token", "")
        return hmac.compare_digest(supplied.encode(), CHAOS_TOKEN.encode())

    # ---- routing ------------------------------------------------------------

    def _dispatch(self):
        started = time.time()
        self._status = 0
        try:
            # Drain any request body, or it would be misread as the next request
            # on a keep-alive connection.
            try:
                length = int(self.headers.get("Content-Length", 0))
            except ValueError:
                length = 0
            if length > 0:
                self.rfile.read(min(length, 1_000_000))

            url = urlparse(self.path)
            query = parse_qs(url.query)
            if url.path.startswith("/chaos/"):
                self._chaos(url.path, query)
            elif url.path == "/health":
                self._send(200, {"status": "ok"})
            else:
                self._app(url.path)
        except Exception as exc:  # a crashing handler is itself a 500
            try:
                self._send(500, {"error": type(exc).__name__})
            except Exception:
                pass
        finally:
            self._log(started)

    def _app(self, path):
        error_rate, latency_ms, _ = _active_faults()
        if latency_ms:
            time.sleep(latency_ms / 1000)
        if error_rate and random.random() < error_rate:
            self._send(500, {"error": "injected failure"})
            return
        if path == "/":
            self._send(200, {"service": "techstream-app", "host": HOSTNAME})
        elif path == "/work":
            time.sleep(random.uniform(0.005, 0.03))
            self._send(200, {"result": "done", "host": HOSTNAME})
        else:
            self._send(404, {"error": "not found"})

    def _chaos(self, path, query):
        if not self._authorised():
            self._send(403, {"error": "forbidden"})
            return

        def number(name, default, cast=float):
            try:
                return cast(query[name][0])
            except (KeyError, ValueError, IndexError):
                return default

        if path == "/chaos/status" and self.command == "GET":
            error_rate, latency_ms, cpu_workers = _active_faults()
            self._send(200, {
                "host": HOSTNAME,
                "error_rate": error_rate,
                "latency_ms": latency_ms,
                "cpu_workers": cpu_workers,
            })
            return
        if self.command != "POST":
            self._send(405, {"error": "use POST"})
            return

        duration = _clamp(number("duration", DEFAULT_DURATION, int), 1, MAX_DURATION)
        if path == "/chaos/errors":
            rate = _clamp(number("rate", 1.0), 0.0, 1.0)
            with _lock:
                _faults.update(error_rate=rate, errors_until=time.time() + duration)
            self._send(200, {"host": HOSTNAME, "error_rate": rate, "duration": duration})
        elif path == "/chaos/latency":
            ms = _clamp(number("ms", 1000, int), 0, MAX_LATENCY_MS)
            with _lock:
                _faults.update(latency_ms=ms, latency_until=time.time() + duration)
            self._send(200, {"host": HOSTNAME, "latency_ms": ms, "duration": duration})
        elif path == "/chaos/cpu":
            seconds = _clamp(number("seconds", 120, int), 1, MAX_CPU_SECONDS)
            workers = _clamp(number("workers", os.cpu_count() or 1, int), 1, os.cpu_count() or 1)
            _start_cpu_burn(seconds, workers)
            self._send(200, {"host": HOSTNAME, "cpu_workers": workers, "seconds": seconds})
        elif path == "/chaos/reset":
            _reset_faults()
            self._send(200, {"host": HOSTNAME, "reset": True})
        else:
            self._send(404, {"error": "not found"})

    # Other methods (HEAD, PUT, ...) get the base class's 501.
    do_GET = do_POST = _dispatch


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
