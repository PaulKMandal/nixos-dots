#!/usr/bin/env python3
"""Saves every picture made in the image dashboard.

  dashboard_server.py OUT SD_SERVER [ARGS...]    (PORT and SWAP_URL come from the environment)

Passes requests on to sd-server, and follows each new job itself until its result is in OUT,
so closing the tab loses nothing. Meanwhile it keeps one request open through llama-swap,
which stops llama-swap from unloading the dashboard for being idle or for another model.

Each job is also kept in OUT/unfinished/<job>/ until its result is saved: the request, and the
picture so far after every step. If sd-server goes away halfway, the next start draws the job
again under its old id, so an open page simply continues. sd-server cannot continue from a step.
A job that ends without a result leaves its folder, for the pictures in it.
"""
import base64, collections, ctypes, http.client, json, os, random, re, shutil, signal, socket, subprocess, sys, threading, time, urllib.request, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from names import Names

OUT = Path(sys.argv[1])
NAMES = Names(OUT.parent)
PROMPTS = ("prompt", "negative_prompt")
SWAP = os.environ.get("SWAP_URL")
JOBS = "/sdcpp/v1/jobs/"
WORK = OUT / "unfinished"
MAX_TRIES = 3  # a job that brings sd-server down must not do so forever
NOW = {}  # job id the page knows -> sd-server's id, for jobs that were started again
SAVED = {}  # job id -> {"done": Event, "files": [...], "folder": ..., "error": ...}


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


SD = free_port()
READY = threading.Event()  # unfinished jobs have been started again
ERRORS = collections.deque(maxlen=50)  # (time, text) of sd-server's recent error lines


def follow_log(pipe):
    for line in pipe:
        print(line, end="", flush=True)
        if m := re.match(r"(?:\x1b\[\w*)*\[E\] (.*?)(?: --- \S+:\d+)?\s*$", line):
            ERRORS.append((time.time(), m[1][:300]))
    os._exit(1)  # sd-server ended; llama-swap starts a new pair


def explain(data, since):
    """sd-server answers bad requests with "invalid generation parameters" and only logs why."""
    time.sleep(0.2)  # its log line can arrive just after the answer
    reasons = list(dict.fromkeys(text for t, text in ERRORS if t >= since))
    try:
        error = json.loads(data)
    except ValueError:
        return data
    if reasons and isinstance(error.get("error"), str):
        error["error"] += ": " + "; ".join(reasons)
    return json.dumps(error).encode()


def translate(data, back=False):
    """File names in sd-server's JSON to the names the page should show, or back."""
    try:
        value = json.loads(data)
        if not back and isinstance(value, dict) and isinstance(value.get("loras"), list):  # name the new ones
            paths = [str(l.get("path", "")) for l in value["loras"] if isinstance(l, dict)]
            NAMES.add([f"loras/{p.split('/')[0]}/{Path(p).stem}" for p in paths if "/" in p])
        return json.dumps(NAMES.swap_all(value, back, PROMPTS)).encode()
    except (ValueError, OSError):
        return data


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


def sd(path, body=None):
    req = urllib.request.Request(f"http://127.0.0.1:{SD}{path}", body, {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def put(path, data):
    """Written completely or not at all."""
    new = path.with_name(path.name + ".part")
    new.write_bytes(data)
    new.rename(path)


def remember(job, path, body):
    """Keep what is needed to draw this job again."""
    try:
        (WORK / job).mkdir(parents=True, exist_ok=True)
        put(WORK / job / "job.json", json.dumps({"path": path, "tries": 1}).encode())
        put(WORK / job / "request.json", body)
    except OSError as e:
        print(f"could not keep the job on disk: {e}", flush=True)


def with_previews(body):
    """Ask for the picture after each step, and settle the seed so that a second try is the same."""
    try:
        r = json.loads(body)
        if r.get("preview") in (None, "none"):
            r["preview"], r["preview_interval"] = "proj", 1
        if r.get("seed", -1) < 0:
            r["seed"] = random.randrange(2**31)
        return json.dumps(r).encode()
    except (ValueError, AttributeError, TypeError):
        return body  # sd-server explains what is wrong with it


def watch(job):
    SAVED[job] = {"done": threading.Event(), "files": [], "folder": folder()}
    threading.Thread(target=follow, args=(job, SAVED[job]), daemon=True).start()
    threading.Thread(target=hold, args=(job,), daemon=True).start()


def resume():
    """Draw the jobs again that were cut off when this server last stopped."""
    for f in sorted(WORK.glob("*/job.json"), key=lambda f: f.stat().st_mtime):
        job = f.parent.name
        try:
            info = json.loads(f.read_text())
            if info["tries"] >= MAX_TRIES:
                f.unlink()
                print(f"giving up on {job} after {MAX_TRIES} tries", flush=True)
                continue
            put(f, json.dumps({**info, "tries": info["tries"] + 1}).encode())
            NOW[job] = sd(info["path"], (f.parent / "request.json").read_bytes())["id"]
            print(f"started {job} again", flush=True)
            watch(job)
        except (OSError, ValueError, KeyError) as e:
            print(f"could not start {job} again: {e}", flush=True)


def follow(job, entry):
    misses, last = 0, 0
    try:
        while True:
            try:
                s = sd(JOBS + NOW.get(job, job))
                misses = 0
            except OSError as e:
                misses += 1
                if misses > 20:
                    raise RuntimeError(f"lost contact with sd-server: {e}") from None
                time.sleep(0.5)
                continue
            if s["status"] in ("completed", "failed", "cancelled"):
                break
            p = s.get("preview") or {}
            if p.get("b64_json") and p["step"] != last and (WORK / job).is_dir():
                last = p["step"]
                try:
                    put(WORK / job / f"step-{last:03}-of-{p['total_steps']}.png", base64.b64decode(p["b64_json"]))
                except OSError:
                    pass  # the drawing itself matters more
            time.sleep(0.5)
        result = s.get("result") or {}
        ext = {"jpeg": "jpg"}.get(result.get("output_format"), result.get("output_format") or "png")
        stamp = f"dashboard-{time.strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:6]}"
        parts = [i["b64_json"] for i in result.get("images") or []] or ([result["b64_json"]] if result.get("b64_json") else [])
        for n, data in enumerate(parts, 1):
            name = f"{stamp}{f'-{n}' if len(parts) > 1 else ''}.{ext}"
            write(name, base64.b64decode(data))
            entry["files"].append(name)
        if parts:
            shutil.rmtree(WORK / job, ignore_errors=True)
        else:  # failed or cancelled: nothing to start again, but keep the steps, if any
            for f in ("job.json", "request.json"):
                (WORK / job / f).unlink(missing_ok=True)
            if (WORK / job).is_dir() and not any((WORK / job).iterdir()):
                (WORK / job).rmdir()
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
        if self.path == "/shown-names":  # file names read from a picture, as the page may show them
            return self.send(200, "application/json", translate(body))
        if self.path == "/latest-job":
            READY.wait(30)
            running = [j for j, e in list(SAVED.items()) if not e["done"].is_set()]
            return self.send(200, "application/json", json.dumps({"id": (running or list(SAVED) or [""])[0 if running else -1]}).encode())
        c, start = http.client.HTTPConnection("127.0.0.1", SD), time.time()
        starts = self.command == "POST" and re.fullmatch(r"/sdcpp/v1/(img|vid)_gen", self.path)
        if self.command == "POST" and body:
            body = translate(body, back=True)
        if starts and starts[1] == "img":
            body = with_previews(body)
        path, job = self.path, None
        if m := re.fullmatch(JOBS + r"([\w-]+)(/cancel)?", self.path):
            READY.wait(30)  # until unfinished jobs have been started again
            job = m[1]
            path = JOBS + NOW.get(job, job) + (m[2] or "")
        try:
            skip = ("connection", "content-length", "accept-encoding", "transfer-encoding")
            c.request(self.command, path, body, {k: v for k, v in self.headers.items() if k.lower() not in skip})
            r = c.getresponse()
            data = r.read()
        except OSError:
            return self.send(503, "application/json", b'{"error":"starting"}')
        if starts and r.status < 300:
            new = json.loads(data)["id"]
            remember(new, self.path, body)
            watch(new)
        elif job and m[2] and r.status < 300:  # cancelled: never start it again, even if stopped before it ends
            for f in ("job.json", "request.json"):
                (WORK / job / f).unlink(missing_ok=True)
        if job in NOW:
            data = data.replace(NOW[job].encode(), job.encode())
        if self.command == "POST" and r.status >= 400:
            data = explain(data, start)
        if "json" in r.getheader("Content-Type", ""):
            data = translate(data)
        self.send(r.status, r.getheader("Content-Type", "application/octet-stream"), data)

    do_GET = do_HEAD = do_POST = do_PUT = do_DELETE = do_OPTIONS = handle_any


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    child = subprocess.Popen([*sys.argv[2:], "--listen-ip", "127.0.0.1", "--listen-port", str(SD)],
                             preexec_fn=lambda: ctypes.CDLL(None).prctl(1, signal.SIGKILL),
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    threading.Thread(target=follow_log, args=(child.stdout,), daemon=True).start()

    def begin():
        for _ in range(300):
            try:
                sd("/sdcpp/v1/capabilities")
                resume()
                break
            except OSError:
                time.sleep(0.1)
        READY.set()

    threading.Thread(target=begin, daemon=True).start()
    signal.signal(signal.SIGTERM, lambda *a: (child.terminate(), os._exit(0)))
    ThreadingHTTPServer(("127.0.0.1", int(os.environ["PORT"])), Handler).serve_forever()
