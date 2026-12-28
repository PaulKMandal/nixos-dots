#!/usr/bin/env python3
"""OpenAI-style server around SenseNova-U1.6-ROCm's U16 class (kept loaded).

Chat models, one loaded model behind all four:
  sensenova-draw      text -> image
  sensenova-edit      edits the attached image, or the last one it made in this chat
  sensenova-ask       answers a question about that image
  sensenova-tutorial  illustrated text (slow: about 0.4 s per token)
Prompts may end with --size 768x512 and/or --seed 7.
Also: /v1/images/generations and /v1/images/edits.
"""
import base64, email.parser, email.policy, io, json, os, queue, random, re, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from PIL import Image, ImageOps

OUT = Path(os.environ.get("U16_OUT", "/images"))
MODES = ("draw", "edit", "ask", "tutorial")
LOCK = threading.Lock()  # U16 keeps per-request state
U = None


def load_image(data):
    img = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
    img.thumbnail((1536, 1536))  # very large photos push memory use towards the GPU limit
    return img


def png(img):
    b = io.BytesIO()
    img.save(b, "PNG")
    return b.getvalue()


def save(img):
    name = f"sensenova-{time.strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:6]}"
    (OUT / f"{name}.png").write_bytes(png(img))
    return name


def size_of(text, default=(1024, 1024)):
    m = re.fullmatch(r"(\d+)x(\d+)", text or "")
    if not m:
        return default
    w, h = (max(256, min(2048, round(int(v) / 32) * 32)) for v in m.groups())
    if w * h > 1536 * 1536:
        raise ValueError("size is too large; stay at or below about 1536x1536")
    return w, h


def options(prompt):
    size = seed = None
    while m := re.search(r"\s--(size|seed)\s+(\S+)\s*$", prompt):
        if m[1] == "size":
            size = size_of(m[2], None)
            if size is None:
                raise ValueError("--size must look like 768x512")
        else:
            seed = int(m[2])
        prompt = prompt[: m.start()]
    return prompt.strip(), size, random.randrange(2**31) if seed is None else seed


def parts(msg):
    c = msg.get("content") or ""
    if isinstance(c, str):
        return c, []
    text = " ".join(p.get("text", "") for p in c if p.get("type") == "text")
    imgs = []
    for p in c:
        if p.get("type") == "image_url":
            url = p["image_url"]["url"]
            if not url.startswith("data:"):
                raise ValueError("images must be attached, not linked")
            imgs.append(load_image(base64.b64decode(url.split(",", 1)[1])))
    return text, imgs


def latest_images(messages):
    """Images of the newest message that has any, whether attached or made here."""
    for msg in reversed(messages):
        text, imgs = parts(msg)
        if imgs:
            return imgs
        if msg.get("role") == "assistant":
            for name in reversed(re.findall(r"sensenova-\d{8}-\d{6}-[0-9a-f]{6}", text)):
                f = OUT / f"{name}.png"
                if f.exists():
                    return [load_image(f.read_bytes())]
    return []


def failure(e):
    """Message for an unexpected error. After a GPU reset this process can never use
    the GPU again, so exit once the reply is out; llama-swap starts a new one."""
    if type(e).__name__ == "AcceleratorError" or "HIP error" in str(e):
        if "out of memory" not in str(e).lower():
            threading.Timer(2, os._exit, (1,)).start()
            return "The GPU was reset. Try again in a minute."
    return f"{type(e).__name__}: {e}"


def chat(mode, messages):
    """Returns (text, [PIL images])."""
    last = next(m for m in reversed(messages) if m.get("role") == "user")
    text = parts(last)[0]
    if text.lstrip().startswith("### Task:"):  # Open WebUI asking for a title, tags or follow-ups
        m = re.findall(r"^\s*USER:\s*(.+)$", text, re.M)
        return json.dumps({"title": (m[0] if m else "SenseNova")[:50], "tags": ["SenseNova"], "follow_ups": [], "queries": []}), []
    prompt, size, seed = options(text)
    if not prompt:
        raise ValueError("please type a prompt")
    imgs = [] if mode == "draw" else latest_images(messages)
    if mode in ("edit", "ask") and not imgs:
        raise ValueError("attach an image first")
    with LOCK:
        if mode == "draw":
            return "", [U.t2i(prompt, size or (1024, 1024), seed=seed)[0]]
        if mode == "edit":
            return "", [U.edit(prompt, imgs, size, seed=seed)]
        if mode == "ask":
            return U.ask(prompt, imgs[0]), []
        text, out = U.interleave(prompt, imgs, size or (512, 512), seed=seed)
        return text.replace("<image>", "").strip(), out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):  # never log requests: prompts stay private
        pass

    def reply(self, obj, code=200):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        if self.path == "/health":
            return self.reply({"status": "ok"})
        if self.path == "/v1/models":
            return self.reply({"object": "list", "data": [{"id": f"sensenova-{m}", "object": "model"} for m in MODES]})
        self.reply({"error": {"message": "not found"}}, 404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        try:
            if self.path == "/v1/chat/completions":
                return self.chat(json.loads(body))
            if self.path == "/v1/images/generations":
                r = json.loads(body)
                prompt, size, seed = options(r["prompt"])
                with LOCK:
                    imgs = [U.t2i(prompt, size or size_of(r.get("size")), seed=seed + i)[0]
                            for i in range(max(1, min(4, int(r.get("n") or 1))))]
            elif self.path == "/v1/images/edits":
                head = f"Content-Type: {self.headers['Content-Type']}\r\n\r\n".encode()
                fields, files = {}, []
                for p in email.parser.BytesParser(policy=email.policy.HTTP).parsebytes(head + body).iter_parts():
                    name, data = p.get_param("name", header="content-disposition"), p.get_payload(decode=True)
                    if name in ("image", "image[]"):
                        files.append(load_image(data))
                    elif name != "mask":
                        fields[name] = data.decode()
                if not files:
                    raise ValueError("no image given")
                prompt, size, seed = options(fields["prompt"])
                with LOCK:
                    imgs = [U.edit(prompt, files, size or size_of(fields.get("size"), None), seed=seed)]
            else:
                return self.reply({"error": {"message": "not found"}}, 404)
            for i in imgs:
                save(i)
            self.reply({"created": int(time.time()), "data": [{"b64_json": base64.b64encode(png(i)).decode()} for i in imgs]})
        except (ValueError, KeyError, StopIteration) as e:
            self.reply({"error": {"message": str(e) or "bad request"}}, 400)
        except BrokenPipeError:
            pass
        except Exception as e:
            self.reply({"error": {"message": failure(e)}}, 500)

    def chat(self, r):
        model = r.get("model", "")
        mode = model.rpartition("-")[2]
        if mode not in MODES:
            raise ValueError(f"unknown model {model}")
        base = {"id": f"chatcmpl-{uuid.uuid4().hex}", "created": int(time.time()), "model": model}
        done = queue.Queue()

        def work():
            try:
                text, imgs = chat(mode, r["messages"])
                names = [save(i) for i in imgs]
                caption = "  \n".join(f"*{n}*" for n in names)  # also lets a follow-up edit find the image
                urls = [{"type": "image_url", "image_url": {"url": "data:image/png;base64," + base64.b64encode(png(i)).decode()}} for i in imgs]
                done.put(("\n\n".join(x for x in (text, caption) if x), urls))
            except ValueError as e:
                done.put((f"SenseNova: {e}.", []))
            except Exception as e:
                done.put((f"SenseNova failed: {failure(e)}", []))

        threading.Thread(target=work, daemon=True).start()
        if not r.get("stream"):
            text, urls = done.get()
            msg = {"role": "assistant", "content": text, **({"images": urls} if urls else {})}
            return self.reply({**base, "object": "chat.completion", "choices": [{"index": 0, "message": msg, "finish_reason": "stop"}]})
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        def send(delta, finish=None):
            o = {**base, "object": "chat.completion.chunk", "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
            self.wfile.write(f"data: {json.dumps(o)}\n\n".encode())
            self.wfile.flush()

        send({"role": "assistant", "content": ""})
        while True:
            try:
                text, urls = done.get(timeout=10)
                break
            except queue.Empty:
                self.wfile.write(b": working\n\n")
                self.wfile.flush()
        if urls:
            send({"images": urls})
        if text:
            send({"content": text})
        send({}, "stop")
        self.wfile.write(b"data: [DONE]\n\n")


if __name__ == "__main__":
    sys.path.insert(0, "/app")
    from u16 import U16

    U = U16(dense="all")
    ThreadingHTTPServer(("127.0.0.1", int(os.environ["PORT"])), Handler).serve_forever()
