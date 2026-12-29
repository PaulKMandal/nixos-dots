#!/usr/bin/env python3
"""OpenAI-style server around SenseNova-U1.6-ROCm's U16 class (kept loaded).

Chat models, one loaded model behind all of them:
  sensenova-chat      chat that can see images, and draws or edits when asked to
  sensenova-chat-abl  the same with most refusals removed
  sensenova-draw      text -> image
  sensenova-edit      edits the attached image, or the last one it made in this chat
  sensenova-ask       answers a question about that image
  sensenova-tutorial  illustrated text (slow: about 0.4 s per token)
Prompts may end with --size 768x512 and/or --seed 7. <lora:name:0.8> anywhere uses a
LoRA for that message; --loras lists them. --style anime anywhere picks a style for the
picture; --styles lists them.
Also: /v1/images/generations and /v1/images/edits.
"""
import base64, email.parser, email.policy, io, json, os, queue, random, re, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from PIL import Image, ImageOps

OUT = Path(os.environ.get("U16_OUT", "/images"))
MODES = ("chat", "chat-abl", "draw", "edit", "ask", "tutorial")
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


def save(img, prefix="sensenova"):
    name = f"{prefix}-{time.strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:6]}"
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


LORA_TAG = r"<lora:([^:>]+)(?::([^>]*))?>"


def lora_help(known, folder):
    if not known:
        return f"No LoRAs are installed for this model. Put .safetensors files in {folder}"
    return "LoRAs for this model:\n\n" + "\n".join(f"- `<lora:{n}:0.8>`" for n in sorted(known)) + f"\n\nFolder: {folder}"


def asks_for_loras(text):
    return re.fullmatch(r"\s*(--|/)?loras?\s*", text)


def asks_for_styles(text):
    return re.fullmatch(r"\s*--styles\s*", text)


def take_loras(prompt, known, folder):
    """Splits <lora:name:strength> tags off the prompt; known maps names to paths."""
    out = []
    for name, strength in re.findall(LORA_TAG, prompt):
        want = name.strip().lower().removesuffix(".safetensors")
        hits = [n for n in known if n.lower() == want] or [n for n in known if want in n.lower()]
        if len(hits) != 1:
            raise ValueError(f"{'more than one' if hits else 'no'} LoRA matches \"{name}\".\n\n{lora_help(known, folder)}\n")
        try:
            out.append((known[hits[0]], float(strength or 1)))
        except ValueError:
            raise ValueError(f"the strength in <lora:{name}:{strength}> must be a number such as 0.8") from None
    return re.sub(r"\s*" + LORA_TAG, "", prompt).strip(), out


def lora_folder(family, private):
    return f"~/Vault/private-ai/loras/{family} or ~/LoRAs/{family}" if private else f"~/LoRAs/{family}"


LORA_FOLDER = lora_folder("sensenova", os.path.isdir("/tmp/loras/vault"))


def installed_loras():
    root = Path(os.environ.get("U16_LORAS", "/tmp/loras"))
    found = sorted(root.rglob("*.safetensors"), key=lambda p: p.is_relative_to(root / "vault"))
    return {p.stem: str(p) for p in found}  # the vault's wins


STYLE_TAG = r"(?:^|\s)--style(?:\s+(\"[^\"]*\"|[^\s-]\S*))?(?=\s|$)"
STYLES = json.loads(Path(os.environ.get("STYLES") or Path(__file__).with_name("styles.json")).read_text())


def style_help():
    groups = {}
    for s in STYLES:
        groups.setdefault(s["group"], []).append(f"`{s['id']}`")
    return ("End a prompt with, for example, `--style watercolor`. To restyle a picture, attach it.\n\n"
            + "\n".join(f"- **{g}**: {', '.join(names)}" for g, names in groups.items()))


def take_style(prompt):
    """Splits --style NAME off the prompt."""
    m = re.search(STYLE_TAG, prompt)
    if not m:
        return prompt, None
    want = re.sub(r"[\s_]+", "-", (m[1] or "").strip('" ').lower())
    hits = [s for s in STYLES if s["id"] == want] or [s for s in STYLES if want and want in s["id"]]
    if len(hits) != 1:
        raise ValueError(f"{'more than one' if hits else 'no'} style matches \"{want}\".\n\n{style_help()}\n")
    return (prompt[: m.start()] + prompt[m.end():]).strip(), hits[0]


def apply_style(prompt, style, editing):  # same wording as ../image-gen/webui/styles.ts
    prompt = prompt.strip()
    start = re.sub(r"[\s.,]+$", "", prompt)
    if not editing:
        return f"{start}. Style: {style['text']}" if prompt else ""
    return (f"{start}. " if prompt else "") + f"Redraw the whole picture as {style['text']}. Keep the same subjects, poses and composition."


def split_prompt(prompt, editing=False, loras=None, folder=None):
    """(prompt, size, seed, LoRAs)"""
    prompt, chosen = take_loras(prompt, installed_loras() if loras is None else loras, folder or LORA_FOLDER)
    prompt, style = take_style(prompt)
    prompt, size, seed = options(" " + prompt)
    if not style:
        return prompt, size, seed, chosen
    prompt = apply_style(prompt, style, editing)
    # Some models draw a style better with a LoRA, see ../image-gen/webui/styles.ts.
    lora, file = style.get("loras", {}).get((folder or "").rsplit("/", 1)[-1]), (loras or {}).get(f"style-{style['id']}")
    if lora and file:
        chosen.append((file, lora["strength"]))
        if prompt and lora.get("start"):
            prompt = f"{lora['start']} {prompt}"
    return prompt, size, seed, chosen


PICTURE = r"[a-z0-9.-]+-\d{8}-\d{6}-[0-9a-f]{6}"  # file name of a picture made here


def clean(text, role):
    """Drop the file tags Open WebUI puts before messages with attachments, and copies of them in replies."""
    if role == "user":
        return re.sub(r"\A\s*<attached_files>.*?</attached_files>\s*", "", text, flags=re.S)
    return re.sub(r"</?attached_files>\s*|<file type=\"[^>]*/>\s*", "", text) if role == "assistant" else text


def parts(msg):
    c = msg.get("content") or ""
    role = msg.get("role")
    if isinstance(c, str):
        return clean(c, role), []
    text = clean(" ".join(p.get("text", "") for p in c if p.get("type") == "text"), role)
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
            for name in reversed(re.findall(PICTURE, text)):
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


def converse(r, emit, stopped, abliterated):
    """Emits text as it is written, until done or stopped(). True if the user wants a picture instead."""
    history, made = [], []
    for msg in r["messages"]:
        role, (text, imgs) = msg.get("role"), parts(msg)
        if role == "assistant":  # show the model pictures made here along with the next question
            made += latest_images([msg])
            text = re.sub(rf"\*{PICTURE}\*\s*", "", text)  # captions, which it might copy
        elif role == "user":
            imgs, made = made + imgs, []
        else:
            role = "system"
        history.append((role, re.sub(r"\s*" + LORA_TAG, "", text), imgs if role == "user" else []))
    loras = take_loras(last_text(r["messages"]), installed_loras(), LORA_FOLDER)[1]
    think = bool((r.get("chat_template_kwargs") or {}).get("enable_thinking"))
    limit = r.get("max_tokens") or r.get("max_completion_tokens") or 2048
    temperature, top_p = r.get("temperature"), r.get("top_p")
    with LOCK:
        if stopped():
            return
        U.use_loras(loras)
        reply = U.chat(history, max_new_tokens=max(1, min(8192, int(limit))), think=think,
                       temperature=0.7 if temperature is None else float(temperature),
                       top_p=0.9 if top_p is None else float(top_p), abliterated=abliterated, may_draw=True)
        try:
            for piece in reply:
                emit(piece)
                if stopped():
                    return
        finally:
            reply.close()
        if U.wants_picture:
            return True
        if U.cut_off:
            emit("\n\n*(Stopped at the length limit. Say \"continue\" for more.)*")


def last_text(messages):
    return parts(next(m for m in reversed(messages) if m.get("role") == "user"))[0]


def housekeeping(messages, tag):
    """Answer when Open WebUI asks for a title, tags or follow-ups, else None."""
    text = last_text(messages)
    if not text.lstrip().startswith("### Task:"):
        return None
    m = re.findall(r"^\s*USER:\s*(.+)$", text, re.M)
    return json.dumps({"title": (m[0] if m else tag)[:50], "tags": [tag], "follow_ups": [], "queries": []})


def pictures(imgs):
    return {"images": [{"type": "image_url", "image_url": {"url": "data:image/png;base64," + base64.b64encode(png(i)).decode()}} for i in imgs]}


def duration(seconds):
    seconds = round(seconds)
    return f"{seconds} s" if seconds < 60 else f"{seconds // 60} min {seconds % 60} s"


def step_note(done, total, elapsed, average):
    """One progress line; average is None until two steps are done, as the first includes preparation."""
    text = f"Step {done} of {total}, {duration(elapsed)} so far"
    if average is not None:
        text += f", {average:.1f} s per step"
        if done < total:
            text += f", about {duration(average * (total - done))} left"
    return text


def time_steps(note):
    """Report every drawing step of the model to note()."""
    import torch

    total, start = U._sampling(None)["num_steps"], time.time()
    done, first = 0, 0.0
    U.model.__dict__.pop("unpatchify", None)
    step = U.model.unpatchify  # called once at the end of each step

    def timed(*a, **k):
        nonlocal done, first
        out = step(*a, **k)
        if torch.cuda.is_available():
            torch.cuda.synchronize()  # the GPU works behind Python, so wait for it
        now, done = time.time(), done % total + 1  # starts again for the next picture
        if done == 1:
            first = now
        note(step_note(done, total, now - start, (now - first) / (done - 1) if done > 1 else None))
        return out

    U.model.__dict__["unpatchify"] = timed


def chat(mode, messages, note=lambda t: None):
    """Returns (text, [PIL images])."""
    text = last_text(messages)
    prompt, size, seed, loras = split_prompt(text, mode == "edit")
    if not prompt:
        raise ValueError("please type a prompt")
    imgs = [] if mode == "draw" else latest_images(messages)
    if mode in ("edit", "ask") and not imgs:
        raise ValueError("attach an image first")
    with LOCK:
        U.use_loras(loras)
        time_steps(note)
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
                prompt, size, seed, loras = split_prompt(r["prompt"])
                with LOCK:
                    U.use_loras(loras)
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
                prompt, size, seed, loras = split_prompt(fields["prompt"], True)
                with LOCK:
                    U.use_loras(loras)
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

    def answer(self, r, put, stopped):
        """Pass {"content": ...} and {"images": ...} pieces to put()."""
        model, messages = r.get("model", ""), r["messages"]
        mode = model.removeprefix("sensenova-")
        if mode not in MODES:
            raise ValueError(f"unknown model {model}")
        if canned := housekeeping(messages, "SenseNova"):
            return put({"content": canned})
        if asks_for_loras(last_text(messages)):
            return put({"content": lora_help(installed_loras(), LORA_FOLDER)})
        if asks_for_styles(last_text(messages)):
            return put({"content": style_help()})
        if mode.startswith("chat"):
            wants_style = re.search(STYLE_TAG, last_text(messages))  # only makes sense for a picture
            if not wants_style and not converse(r, lambda t: put({"content": t}), stopped, mode == "chat-abl") or stopped():
                return
            mode = "edit" if latest_images(messages) else "draw"
            put({"reasoning_content": "Editing the picture...\n" if mode == "edit" else "Drawing the picture...\n"})
        text, imgs = chat(mode, messages, lambda t: put({"reasoning_content": t}))
        names = [save(i) for i in imgs]
        caption = "  \n".join(f"*{n}*" for n in names)  # also lets a follow-up edit find the image
        if imgs:
            put(pictures(imgs))
        put({"content": "\n\n".join(x for x in (text, caption) if x)})

    def chat(self, r):
        model = r.get("model", "")
        base = {"id": f"chatcmpl-{uuid.uuid4().hex}", "created": int(time.time()), "model": model}
        done = queue.Queue()  # pieces from answer(), then None
        gone = threading.Event()  # set when the reader has disconnected or pressed Stop

        def work():
            try:
                self.answer(r, done.put, gone.is_set)
            except ValueError as e:
                done.put({"content": f"Sorry: {e}."})
            except Exception as e:
                done.put({"content": f"Failed: {failure(e)}"})
            finally:
                done.put(None)

        threading.Thread(target=work, daemon=True).start()
        if not r.get("stream"):
            msg = {"role": "assistant", "content": ""}
            for piece in iter(done.get, None):
                msg["content"] += piece.pop("content", "")
                piece.pop("reasoning_content", None)  # progress
                msg.update(piece)
            return self.reply({**base, "object": "chat.completion", "choices": [{"index": 0, "message": msg, "finish_reason": "stop"}]})
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        def write(o):
            self.wfile.write(f"data: {json.dumps({**base, 'object': 'chat.completion.chunk', **o})}\n\n".encode())
            self.wfile.flush()

        def send(delta, finish=None):
            write({"choices": [{"index": 0, "delta": delta, "finish_reason": finish}]})

        def status(text, done=False):  # Open WebUI shows this above the reply; it is not part of the chat
            write({"choices": [], "event": {"type": "status", "data": {"description": text.strip(), "done": done}}})

        start, progress, average = time.time(), False, ""
        try:
            send({"role": "assistant", "content": ""})
            while True:
                try:
                    piece = done.get(timeout=5)
                except queue.Empty:
                    self.wfile.write(b": working\n\n")
                    self.wfile.flush()
                    continue
                if piece is None:
                    break
                if text := piece.pop("reasoning_content", None):
                    status(text)
                    progress = True
                    if m := re.search(r", [\d.]+ s per step", text):
                        average = m[0]
                if piece:
                    send(piece)
            if progress:
                status(f"Took {duration(time.time() - start)}{average}", True)
            send({}, "stop")
            self.wfile.write(b"data: [DONE]\n\n")
        except OSError:
            pass
        finally:
            gone.set()


if __name__ == "__main__":
    sys.path.insert(0, "/app")
    from u16 import U16

    U = U16(dense="all")
    ThreadingHTTPServer(("127.0.0.1", int(os.environ["PORT"])), Handler).serve_forever()
