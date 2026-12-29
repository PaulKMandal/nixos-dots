"""make_config.py BASE DATA LORAS: the llama-swap config for one run, on stdout.

Adds an entry named my-... for each model file in DATA/models/{chat,z-image,flux-klein,chroma}.
"""
import json, re, shlex, sys
from pathlib import Path

base, data, loras = sys.argv[1:]
text = Path(base).read_text().replace("@DATA@", data).replace("@LORAS@", loras)
config = json.loads(text)
models, limit = config["models"], config["routing"]["router"]["settings"]["capacity"]["pools"]["gpu_gb"]


def files(kind, *suffixes):
    root = Path(data) / "models" / kind
    for p in sorted(root.rglob("*")) if root.is_dir() else []:
        part = re.search(r"-(\d{5})-of-\d{5}$", p.stem)
        if p.is_file() and p.suffix.lower() in suffixes and "mmproj" not in p.name.lower() and not (part and part[1] != "00001"):
            yield p


def add(path, entry):
    name = "my-" + (re.sub(r"[^a-z0-9.]+", "-", re.sub(r"-00001-of-\d+$", "", path.stem).lower()).strip("-.") or "model")
    while name in models:
        name += "-2"
    models[name] = entry(name)


def mmproj(path):
    """The image-input file that belongs to a chat model, if there is one."""
    near = [p for p in path.parent.glob("*.gguf") if "mmproj" in p.name.lower()]
    if path.parent.name != "chat":  # its own subfolder
        return near[0] if near else None
    key = lambda s: re.sub(r"[^a-z0-9]|mmproj|gguf|b?f16|f32|q\d\w*", "", s.lower())
    return next((p for p in near if key(p.stem) and key(path.stem).startswith(key(p.stem))), None)


for path in files("chat", ".gguf"):
    parts = path.parent.glob(re.sub(r"-00001-of-", "-*-of-", path.name)) if "-00001-of-" in path.name else [path]
    gb = sum(p.stat().st_size for p in parts) / 1e9
    image = mmproj(path)
    env = f"env MMPROJ={shlex.quote(str(image))} " if image else ""
    chat = models["qwen36"]
    add(path, lambda name: {**chat, "cmd": env + chat["cmd"].replace(" qwen36", " " + shlex.quote(str(path))),
                            "capacities": {"gpu_gb": min(limit, round(gb * 1.15 + 5))}})

for kind in ("z-image", "flux-klein", "chroma"):
    for path in files(kind, ".gguf", ".safetensors"):
        fast = kind != "chroma" or re.search(r"flash|turbo|schnell", path.name, re.I)
        like = models[kind if fast else "chroma-hd"]
        words = shlex.split(like["cmd"])
        words[words.index("--diffusion-model") + 1] = str(path)
        at = next(i for i, w in enumerate(words) if w.endswith("image_server.py")) + 1
        gb = max(like["capacities"]["gpu_gb"], round(path.stat().st_size / 1e9 + 10))

        def entry(name):
            words[at] = name + ("-edit" if kind == "flux-klein" else "")
            return {"cmd": shlex.join(words).replace("'PORT=${PORT}'", "PORT=${PORT}"), "ttl": like["ttl"],
                    "capacities": {"gpu_gb": min(limit, gb)}}

        add(path, entry)

json.dump(config, sys.stdout)
