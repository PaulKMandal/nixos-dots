#!/usr/bin/env python3
"""Saves every picture made in the image dashboard.

  dashboard_server.py OUT SD_SERVER [ARGS...]    (PORT and SWAP_URL come from the environment)

Passes requests on to sd-server, and follows each new job itself until its result is in OUT,
so closing the tab loses nothing. Meanwhile it keeps one request open through llama-swap,
which stops llama-swap from unloading the dashboard for being idle or for another model.
"""
import base64, ctypes, http.client, json, os, re, signal, socket, subprocess, sys, threading, time, urllib.request, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

OUT = Path(sys.argv[1])
SWAP = os.environ.get("SWAP_URL")
JOBS = "/sdcpp/v1/jobs/"
SAVED = {}  # job id -> {"done": Event, "files": [...], "folder": ..., "error": ...}


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


SD = free_port()


def folder():
    """OUT as the user knows it."""
    link = Path.home() / "Pictures/ai-chat"
    path = link if link.exists() and link.samefile(OUT) else OUT
    return re.sub(r"^/home/[^/]+", "~", str(path))


def write(name, data):
    part = OUT / f".{name}.part"
    try:
        part.write_bytes(data)
        part.rename(OUT / name)
    finally:
        part.unlink(missing_ok=True)


def follow(job, entry):
    misses = 0
    try:
        while True:
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{SD}{JOBS}{job}", timeout=60) as r:
                    s = json.load(r)
                misses = 0
            except OSError as e:
                misses += 1
                if misses > 20:
                    raise RuntimeError(f"lost contact with sd-server: {e}") from None
                time.sleep(0.5)
                continue
            if s["status"] in ("completed", "failed", "cancelled"):
                break
            time.sleep(0.5)
        result = s.get("result") or {}
        ext = {"jpeg": "jpg"}.get(result.get("output_format"), result.get("output_format") or "png")
        stamp = f"dashboard-{time.strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:6]}"
        parts = [i["b64_json"] for i in result.get("images") or []] or ([result["b64_json"]] if result.get("b64_json") else [])
        for n, data in enumerate(parts, 1):
            name = f"{stamp}{f'-{n}' if len(parts) > 1 else ''}.{ext}"
            write(name, base64.b64decode(data))
            entry["files"].append(name)
    except Exception as e:
        entry["error"] = getattr(e, "strerror", None) or str(e)
        print(f"could not save a picture: {e}", flush=True)
    finally:
        entry["done"].set()


def hold(job):
    """Keeps this server busy in llama-swap's eyes until the job is saved."""
    while SWAP and not SAVED[job]["done"].is_set():
        try:
            urllib.request.urlopen(f"{SWAP}/upstream/image-dashboard/saved/{job}", timeout=7200).read()
        except OSError:
            time.sleep(1)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):  # prompts stay private
        pass

    def send(self, code, kind, body):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def handle_any(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path.startswith("/saved/"):  # answers once the job's pictures are on disk
            entry = SAVED.get(self.path.removeprefix("/saved/"))
            if entry:
                entry["done"].wait()
            return self.send(200 if entry else 404, "application/json",
                             json.dumps({k: v for k, v in (entry or {}).items() if k != "done"}).encode())
        c = http.client.HTTPConnection("127.0.0.1", SD)
        try:
            skip = ("connection", "content-length", "accept-encoding", "transfer-encoding")
            c.request(self.command, self.path, body, {k: v for k, v in self.headers.items() if k.lower() not in skip})
            r = c.getresponse()
            data = r.read()
        except OSError:
            return self.send(503, "application/json", b'{"error":"starting"}')
        if self.command == "POST" and re.fullmatch(r"/sdcpp/v1/(img|vid)_gen", self.path) and r.status < 300:
            job = json.loads(data)["id"]
            SAVED[job] = {"done": threading.Event(), "files": [], "folder": folder()}
            threading.Thread(target=follow, args=(job, SAVED[job]), daemon=True).start()
            threading.Thread(target=hold, args=(job,), daemon=True).start()
        self.send(r.status, r.getheader("Content-Type", "application/octet-stream"), data)

    do_GET = do_HEAD = do_POST = do_PUT = do_DELETE = do_OPTIONS = handle_any


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    child = subprocess.Popen([*sys.argv[2:], "--listen-ip", "127.0.0.1", "--listen-port", str(SD)],
                             preexec_fn=lambda: ctypes.CDLL(None).prctl(1, signal.SIGKILL))
    threading.Thread(target=lambda: (child.wait(), os._exit(1)), daemon=True).start()
    signal.signal(signal.SIGTERM, lambda *a: (child.terminate(), os._exit(0)))
    ThreadingHTTPServer(("127.0.0.1", int(os.environ["PORT"])), Handler).serve_forever()
