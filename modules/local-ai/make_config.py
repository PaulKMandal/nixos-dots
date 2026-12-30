"""make_config.py BASE DATA LORAS RECIPES: the llama-swap config for one run, on stdout.

Adds an entry named my-... for each model file in DATA/models/{chat,z-image,flux-klein,flux-klein-9b,qwen-image-2.1,qwen-image-edit,chroma}.
flux-klein is for FLUX.2 klein 4B; 9B files put there by mistake are recognized.
The names shown for them are in DATA/names.json, see names.py. Image models also get a "Ready: my ..." recipe for the dashboard, in DATA/dashboard/recipes.
"""
import json, re, shlex, struct, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))  # python -I leaves it out
from names import Names

base, data, loras, recipes = sys.argv[1:]
text = Path(base).read_text().replace("@DATA@", data).replace("@LORAS@", loras)
config = json.loads(text)
names, keys = Names(data), {}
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
    keys[name] = f"models/{path.relative_to(Path(data) / 'models').parts[0]}/{path.stem}"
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
                            "metadata": {"writes_prompts": bool(image)},  # Enhance shows it the picture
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
    return bool(re.search(r"(?<![a-z])base(?![a-z])", path.name, re.I)) and not is_fast(path)


def is_fast(path):
    return bool(re.search(r"turbo|distill|lightning|rapid|[48]-?steps?", path.name, re.I))


recipe_dir = Path(data) / "dashboard/recipes"
recipe_dir.mkdir(parents=True, exist_ok=True)
for old in recipe_dir.glob("05-my-*.json"):
    old.unlink()
templates = json.loads(Path(recipes).read_text())


def add_recipe(path, name, like, base_steps):
    r = json.loads(json.dumps(templates[like]))
    # The browser remembers the files per id, so a file moved to another folder needs a new one.
    r["id"] = f"05-my-{names.add([keys[name]])[keys[name]]}-in-" + re.sub(r"[^a-z0-9]+", "-", path.parent.name.lower())
    r["name"] = f"Ready: my {path.stem}" + (" (edit pictures)" if "ref_images" in r["features"] else "")
    r["description"] = "Your own model from the vault. LoRAs: " + r["description"].split("LoRAs: ")[-1]
    r["models"]["diffusion_model"] = "diffusion_models/my/" + path.relative_to(Path(data) / "models").as_posix()
    if base_steps:
        r["defaults"].update(steps=base_steps[0], cfg_scale=base_steps[1])
        r["defaults"].pop("custom_sigmas", None)
    (recipe_dir / (r["id"] + ".json")).write_text(json.dumps(r))


def like_what(kind, path):
    """The built-in model to copy, its dashboard recipe, and (steps, CFG) if this one is not a fast version."""
    if kind == "z-image":
        return "z-image", "01-z-image", None
    if kind == "chroma":
        fast = re.search(r"flash|turbo|schnell", path.name, re.I)
        return ("chroma", "03-chroma", None) if fast else ("chroma-hd", "04-chroma-hd", None)
    if kind == "qwen-image-2.1":
        return "qwen-edit", "02b-qwen-edit", None if is_fast(path) else (40, 1)
    if kind == "qwen-image-edit":
        return "qwen-2511", "02e-qwen-2511", None if is_fast(path) else (40, 4)
    slow = (20, 4) if is_base(path) else None
    return ("flux-klein-9b", "00-flux-klein-9b-edit", slow) if is_klein_9b(path) else ("flux-klein", "06-flux-klein-4b-edit", slow)


own_editors = []  # the user's fast klein 9B models, for image-agent
for kind in ("z-image", "flux-klein", "flux-klein-9b", "qwen-image-2.1", "qwen-image-edit", "chroma"):
    for path in files(kind, ".gguf", ".safetensors"):
        model, recipe, base_steps = like_what(kind, path)
        like = models[model]
        words = shlex.split(like["cmd"])
        words[words.index("--diffusion-model") + 1] = str(path)
        at = next(i for i, w in enumerate(words) if w.endswith("image_server.py")) + 1
        if base_steps:
            words[words.index("--steps") + 1] = str(base_steps[0])
            words += ["--cfg-scale", str(base_steps[1])]  # the last one counts
            if "--sigmas" in words:
                at_sigmas = words.index("--sigmas")
                del words[at_sigmas:at_sigmas + 2]
        if path.suffix.lower() == ".safetensors":  # fp8 would unpack to 16-bit and be several times slower
            words += ["--tensor-type-rules", r"^model\.=q8_0"]
        # Those with --max-vram stay within it, whatever the size of the file.
        gb = like["capacities"]["gpu_gb"] if "--max-vram" in words else max(like["capacities"]["gpu_gb"], round(path.stat().st_size / 1e9 + 10))

        def entry(name):
            add_recipe(path, name, recipe, base_steps)
            # Saved pictures always get the neutral name.
            words[at] = names.add([keys[name]])[keys[name]] + ("-edit" if words[at].endswith("-edit") else "")
            return {"cmd": shlex.join(words).replace("'PORT=${PORT}'", "PORT=${PORT}"), "ttl": like["ttl"],
                    "capacities": {"gpu_gb": min(limit, gb)}}

        add(path, entry)
        if recipe == "00-flux-klein-9b-edit" and not base_steps:
            own_editors.append(next(reversed(models)))

# image-agent starts with the first editor and changes to "second" when that fails twice.
(Path(data) / "agent.json").write_text(json.dumps({
    "draw": "z-image-abl", "second": "qwen-omni", "editors": [*(own_editors or ["flux-klein-9b"]), "qwen-omni", "qwen-2511-custom"]}))

names.add(list(keys.values()))
with names.change() as t:
    t["models"] = keys

json.dump(config, sys.stdout)
