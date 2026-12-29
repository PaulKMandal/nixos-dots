#!/usr/bin/env python3
"""Puts a stable-diffusion.cpp model in the chat model list, with progress and Stop.

  image_server.py NAME DEFAULT_SIZE SD_SERVER [ARGS...]

Starts sd-server and draws whatever is asked in the chat. With an "-edit" NAME it
edits the attached image, or the last one in the chat. A model called "...-remix"
redraws that image instead: --strength 0.3 stays close to it, 0.9 is nearly new.
LoRAs: <lora:name:0.8> anywhere in the prompt; --loras lists them. Styles: --style
watercolor anywhere; --styles lists them. The Image
button's /v1/images/* requests are passed straight through.
"""
import base64, collections, ctypes, http.client, io, json, os, re, signal, socket, subprocess, sys, threading, time, urllib.error, urllib.request
from http.server import ThreadingHTTPServer

from PIL import Image, ImageOps

import sensenova_server as chat

NAME, SIZE = sys.argv[1], chat.size_of(sys.argv[2])
STAGES = {"conditioning": "Reading the prompt", "vae_decode": "Finishing the image"}


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


SD = free_port()
READY = threading.Event()
LOG = collections.deque(maxlen=500)  # sd-server only reports LoRAs that do not fit in its log
FAMILY = os.path.basename(sys.argv[sys.argv.index("--lora-model-dir") + 1]) if "--lora-model-dir" in sys.argv else ""
LORA_FOLDER = chat.lora_folder(FAMILY, os.path.isdir(f"/tmp/loras/{FAMILY}/vault"))


def warm_up():
    """sd-server loads its model with the first picture, so draw a tiny one before reporting ready."""
    try:
        while True:
            try:
                sd("/v1/models")
                break
            except OSError:
                time.sleep(0.2)
        job = "/sdcpp/v1/jobs/" + sd("/sdcpp/v1/img_gen", {"prompt": "a", "width": 64, "height": 64, "seed": 1,
                                                           "sample_params": {"sample_steps": 1}})["id"]
        while (s := sd(job))["status"] not in ("completed", "failed", "cancelled"):
            time.sleep(0.1)
        if s["status"] != "completed":
            raise RuntimeError(s.get("error"))
    except Exception as e:
        print(f"could not load the model: {e}", flush=True)
        os._exit(1)  # llama-swap then reports the failure at once
    READY.set()


def installed_loras():
    found = sorted(sd("/sdapi/v1/loras"), key=lambda l: l["path"].startswith("vault/"))
    return {l["name"]: l["path"] for l in found}  # the vault's wins


def lora_problems():
    """Warnings for LoRAs that the model only partly understands."""
    best = {}
    for line in LOG:
        if m := re.search(r"\((\d+) / (\d+)\) LoRA tensors have been applied, lora_file_path = (.*\.safetensors)", line):
            f = os.path.basename(m[3])
            best[f] = max(best.get(f, 0), int(m[1]) / max(1, int(m[2])))
    return "".join(f"\n\n**{f}**: only {b:.0%} of this LoRA was used. Try repairing it with `lora-add` and the file's path."
                   for f, b in best.items() if b < 0.95)


def sd(path, body=None):
    req = urllib.request.Request(f"http://127.0.0.1:{SD}{path}", None if body is None else json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        raise RuntimeError(e.read().decode(errors="replace")[:300]) from None


def draw(prompt, refs, size, seed, note, stopped, loras=(), strength=None):
    if refs and not size:
        w, h = refs[0].size
        k = min(1, (SIZE[0] * SIZE[1] / (w * h)) ** 0.5)  # shrink big pictures, never enlarge
        size = tuple(max(256, round(v * k / 32) * 32) for v in (w, h))
    width, height = size or SIZE
    if strength:
        fitted = ImageOps.fit(refs[0], (width, height))
        pictures = {"init_image": base64.b64encode(chat.png(fitted)).decode(), "strength": strength}
    else:
        pictures = {"ref_images": [base64.b64encode(chat.png(i)).decode() for i in refs]}
    LOG.clear()
    job = "/sdcpp/v1/jobs/" + sd("/sdcpp/v1/img_gen", {
        "prompt": prompt, "width": width, "height": height, "seed": seed, "embed_image_metadata": False,
        "lora": [{"path": p, "multiplier": k} for p, k in loras], **pictures})["id"]
    last, cancelled = None, False
    note(f"Drawing at {width}x{height}")
    while True:
        s = sd(job)
        if s["status"] == "completed":
            return Image.open(io.BytesIO(base64.b64decode(s["result"]["images"][0]["b64_json"]))).convert("RGB")
        if s["status"] == "cancelled":
            return None
        if s["status"] == "failed":
            error = json.dumps(s.get("error"))
            if m := re.search(r"([^/']+)\.safetensors' has no matching model weights", error):
                raise ValueError(f"the LoRA \"{m[1]}\" was made for a different model")
            raise RuntimeError(error)
        if stopped() and not cancelled:
            sd(job + "/cancel", {})
            cancelled = True
        p = s.get("progress") or {}
        text = STAGES.get(p.get("stage"))
        if p.get("stage") == "sampling" and p.get("total"):
            text = f"Step {p['completed']} of {p['total']}"
            if p["completed"] > 1:  # the stage clock starts when the first step ends
                left = p["stage_elapsed_ms"] / 1000 / (p["completed"] - 1) * (p["total"] - p["completed"])
                text += f", about {left:.0f} s left"
        if text and text.split(",")[0] != last:
            last = text.split(",")[0]
            note(text)
        time.sleep(0.5)


class Handler(chat.Handler):
    def answer(self, r, put, stopped):
        messages = r["messages"]
        if canned := chat.housekeeping(messages, "Image"):
            return put({"content": canned})
        text = chat.last_text(messages)
        if chat.asks_for_loras(text):
            return put({"content": chat.lora_help(installed_loras(), LORA_FOLDER)})
        if chat.asks_for_styles(text):
            return put({"content": chat.style_help()})
        remix, edit = r.get("model", "").endswith("-remix"), NAME.endswith("-edit")
        strength = 0.6 if remix else None
        if remix and (m := re.search(r"\s--strength\s+([\d.]+)", text)):
            strength, text = min(1, max(0.05, float(m[1]))), text[: m.start()] + text[m.end():]
        prompt, size, seed, loras = chat.split_prompt(text, edit and not remix, installed_loras(), LORA_FOLDER)
        if not prompt:
            raise ValueError("please type a prompt")
        refs = chat.latest_images(messages) if edit or remix else []
        if (edit or remix) and not refs:
            raise ValueError("attach an image first")
        note = lambda t: put({"reasoning_content": t + "\n\n"})
        with chat.LOCK:
            if stopped():
                return
            img = draw(prompt, refs, size, seed, note, stopped, loras, strength)
            problems = lora_problems() if loras else ""
        if img:
            name = chat.save(img, NAME)
            put(chat.pictures([img]))
            put({"content": f"*{name}*{problems}"})

    def do_GET(self):
        if self.path == "/health":
            return self.reply({"status": "ok"} if READY.is_set() else {"status": "loading"}, 200 if READY.is_set() else 503)
        self.forward()

    def do_POST(self):
        if self.path != "/v1/chat/completions":
            return self.forward()
        try:
            self.chat(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        except (ValueError, KeyError) as e:
            self.reply({"error": {"message": str(e)}}, 400)

    def forward(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        c = http.client.HTTPConnection("127.0.0.1", SD)
        try:
            c.request(self.command, self.path, body, {k: v for k, v in self.headers.items() if k.lower() in ("content-type", "accept")})
            r = c.getresponse()
            data = r.read()
        except OSError as e:
            return self.reply({"error": {"message": str(e)}}, 503)
        if self.path.startswith("/v1/images/") and r.status == 200:  # the Image button
            for i in json.loads(data).get("data") or []:
                if i.get("b64_json"):
                    chat.save(Image.open(io.BytesIO(base64.b64decode(i["b64_json"]))), NAME)
        self.send_response(r.status)
        self.send_header("Content-Type", r.getheader("Content-Type", "application/json"))
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    die_with_parent = lambda: ctypes.CDLL(None).prctl(1, signal.SIGKILL)
    child = subprocess.Popen([*sys.argv[3:], "--listen-ip", "127.0.0.1", "--listen-port", str(SD)], preexec_fn=die_with_parent,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")

    def follow_log():
        for line in child.stdout:
            LOG.append(line)
            print(line, end="", flush=True)
        os._exit(1)  # sd-server died; llama-swap starts a new pair

    threading.Thread(target=follow_log, daemon=True).start()
    threading.Thread(target=warm_up, daemon=True).start()
    signal.signal(signal.SIGTERM, lambda *a: (child.terminate(), os._exit(0)))
    ThreadingHTTPServer(("127.0.0.1", int(os.environ["PORT"])), Handler).serve_forever()
