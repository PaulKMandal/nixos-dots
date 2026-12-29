"""make_config.py BASE DATA LORAS RECIPES QWEN3_8B: the llama-swap config for one run, on stdout.

Adds an entry named my-... for each model file in DATA/models/{chat,z-image,flux-klein,flux-klein-9b,chroma}.
flux-klein is for FLUX.2 klein 4B; 9B files put there by mistake are recognized.
Image models also get a "Ready: my ..." recipe for the dashboard, in DATA/dashboard/recipes.
"""
import json, re, shlex, struct, sys
from pathlib import Path

base, data, loras, recipes, qwen3_8b = sys.argv[1:]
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


def is_klein_9b(path):
    """FLUX.2 klein 9B is 4096 wide (4B: 3072) and needs the bigger text encoder."""
    if path.suffix.lower() == ".safetensors":
        try:
            with open(path, "rb") as f:
                header = json.loads(f.read(min(struct.unpack("<Q", f.read(8))[0], 100 << 20)))
            for name, t in header.items():
                if name.endswith(("img_in.weight", "x_embedder.weight")):
                    return 4096 in t["shape"]
        except (OSError, ValueError, struct.error, KeyError, TypeError, AttributeError):
            pass  # unreadable: go by the name
    return bool(re.search(r"(?<!\d)9b", path.name, re.I))


def is_base(path):
    """The klein versions that were not distilled need more steps and real guidance."""
    return bool(re.search(r"(?<![a-z])base(?![a-z])", path.name, re.I)) and not re.search(r"turbo|distill|lightning|[48]-?steps?", path.name, re.I)


recipe_dir = Path(data) / "dashboard/recipes"
recipe_dir.mkdir(parents=True, exist_ok=True)
for old in recipe_dir.glob("05-my-*.json"):
    old.unlink()
templates = json.loads(Path(recipes).read_text())


def add_recipe(path, name, like, big):
    r = json.loads(json.dumps(templates[like]))
    # The browser remembers the files per id, so a file moved to another folder needs a new one.
    r["id"] = f"05-{name}-in-" + re.sub(r"[^a-z0-9]+", "-", path.parent.name.lower())
    r["name"] = f"Ready: my {path.stem}" + (" (edit pictures)" if like == "02-flux-klein-edit" else "")
    r["description"] = "Your own model from the vault. LoRAs: " + ("flux-klein-9b/" if big else r["description"].split("LoRAs: ")[-1])
    r["models"]["diffusion_model"] = "diffusion_models/my/" + path.relative_to(Path(data) / "models").as_posix()
    if big:
        r["models"]["llm"] = "text_encoders/Qwen3-8B-Q8_0.gguf"
    if like == "02-flux-klein-edit" and is_base(path):
        r["defaults"].update(steps=20, cfg_scale=4)
    (recipe_dir / (r["id"] + ".json")).write_text(json.dumps(r))


for kind in ("z-image", "flux-klein", "flux-klein-9b", "chroma"):
    for path in files(kind, ".gguf", ".safetensors"):
        fast = kind != "chroma" or re.search(r"flash|turbo|schnell", path.name, re.I)
        klein = kind.startswith("flux-klein")
        like = models["flux-klein" if klein else kind if fast else "chroma-hd"]
        words = shlex.split(like["cmd"])
        words[words.index("--diffusion-model") + 1] = str(path)
        at = next(i for i, w in enumerate(words) if w.endswith("image_server.py")) + 1
        big = klein and is_klein_9b(path)
        if big:
            words[words.index("--llm") + 1] = qwen3_8b
            words[words.index("--lora-model-dir") + 1] = loras + "/flux-klein-9b"
        if path.suffix.lower() == ".safetensors":  # fp8 would unpack to 16-bit and be several times slower
            words += ["--tensor-type-rules", r"^model\.=q8_0"]
        gb = max(like["capacities"]["gpu_gb"], round(path.stat().st_size / 1e9 + (14 if big else 10)))
        recipe = "02-flux-klein-edit" if klein else "01-z-image" if kind == "z-image" else "03-chroma" if fast else "04-chroma-hd"

        def entry(name):
            add_recipe(path, name, recipe, big)
            words[at] = name + ("-edit" if klein else "")
            return {"cmd": shlex.join(words).replace("'PORT=${PORT}'", "PORT=${PORT}"), "ttl": like["ttl"],
                    "capacities": {"gpu_gb": min(limit, gb)}}

        add(path, entry)

json.dump(config, sys.stdout)
