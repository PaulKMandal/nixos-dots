"""lora-add FILE_OR_URL [--private] [--for MODEL] [--name NAME]
lora-add FILE --out NEW_FILE

Installs a LoRA for the local image models: works out which model it was made for,
renames parts that stable-diffusion.cpp would not recognise, and saves it in ~/LoRAs.
With --private it goes into the mounted vault, where only private-ai sees it.
Also repairs a file that is already in one of those folders, in place.
With --out it only writes a repaired copy.
"""
import argparse, json, os, re, shutil, struct, subprocess, sys, tempfile
from pathlib import Path

SHARED = Path("/var/tmp/qwen4/models/loras")
VAULT = Path.home() / "Vault"
MODELS = ("z-image", "flux-klein", "flux-klein-9b", "qwen-image-2.1", "qwen-image-edit", "chroma", "sensenova")

# Diffusers names for FLUX.2 that stable-diffusion.cpp (1203) does not translate.
FLUX2 = [
    (r"single_transformer_blocks\.(\d+)\.attn\.to_qkv_mlp_proj\.", r"single_blocks.\1.linear1."),
    (r"single_transformer_blocks\.(\d+)\.attn\.to_out\.(?:0\.)?", r"single_blocks.\1.linear2."),
    (r"(?<!single_)transformer_blocks\.(\d+)\.attn\.to_add_out\.", r"double_blocks.\1.txt_attn.proj."),
    (r"(?<!single_)transformer_blocks\.(\d+)\.attn\.to_out\.(?:0\.)?", r"double_blocks.\1.img_attn.proj."),
    (r"(?<!single_)transformer_blocks\.(\d+)\.ff\.linear_in\.", r"double_blocks.\1.img_mlp.0."),
    (r"(?<!single_)transformer_blocks\.(\d+)\.ff\.linear_out\.", r"double_blocks.\1.img_mlp.2."),
    (r"(?<!single_)transformer_blocks\.(\d+)\.ff_context\.linear_in\.", r"double_blocks.\1.txt_mlp.0."),
    (r"(?<!single_)transformer_blocks\.(\d+)\.ff_context\.linear_out\.", r"double_blocks.\1.txt_mlp.2."),
]


def read_header(path):
    with open(path, "rb") as f:
        size = os.path.getsize(path)
        n = struct.unpack("<Q", f.read(8))[0] if size > 8 else 0
        if not 2 <= n <= min(size - 8, 100 << 20):
            sys.exit("lora-add: this is not a .safetensors file")
        try:
            return json.loads(f.read(n)), 8 + n
        except ValueError:
            sys.exit("lora-add: this is not a .safetensors file")


def guess(tensors):
    """Which model family the shapes belong to, or None."""
    names = " ".join(tensors)
    if not re.search(r"lora|lokr|loha", names, re.I):
        sys.exit("lora-add: this file has no LoRA in it (is it a whole model?)")
    dims = {d for t in tensors.values() for d in t["shape"]}
    if re.search(r"(^|[ .])layers[._]\d+[._](attention|feed_forward|adaLN)", names) and 3840 in dims:
        return "z-image"
    if "language_model" in names:
        return "sensenova"
    if re.search(r"(?<!single_)transformer_blocks[._]\d+[._]", names) and re.search(r"img_mlp[._](gate_up|proj|out)|attn[._]to_out", names) and 4096 in dims and not re.search(r"single_|ff[._]|add_[qkv]_proj|to_add_out", names):
        return "qwen-image-2.1"
    if re.search(r"add_[qkv]_proj", names) and 3072 in dims and "img_mlp" in names:
        return "qwen-image-edit"
    if re.search(r"double_blocks|single_blocks|transformer_blocks", names):
        if dims & {18432, 27648}:
            return "flux-klein"
        if 55296 in dims:  # first: dev and 9B also have a size in common
            sys.exit("lora-add: this LoRA is for FLUX.2 dev, which is not installed")
        if dims & {24576, 36864}:
            return "flux-klein-9b"
        if dims & {12288, 15360, 21504}:
            return "chroma"
    return None


def rename(key):
    new = key.removeprefix("base_model.model.")
    for old, to in FLUX2:
        if re.search(old, new):
            new = re.sub(old, to, new).removeprefix("transformer.")
            break
    if re.match(r"(double_|single_blocks|single_stream|final_layer|img_in|txt_in|time_in)", new):
        new = "diffusion_model." + new
    return new.replace(".lora.down.weight", ".lora_A.weight").replace(".lora.up.weight", ".lora_B.weight")


NUMBER = {"F64": "<d", "F32": "<f", "F16": "<e"}
# Bytes per number of every type a LoRA comes in.
WIDTH = {"F64": 8, "F32": 4, "F16": 2, "BF16": 2}


def fuse(tensors, read):
    """Qwen-Image 2.1 files have the two halves of the MLP input, gate_layer and proj, as one matrix
    (gate_up, in that order). LoRAs that change them separately get the same change as one:
    down = [gate; proj], up = [gate 0; 0 proj]. tensors is {name: info}, read(name) gives the bytes.
    Returns what to write as {name: (type, shape, bytes or None for "copy")}."""
    out = {k: (v["dtype"], v["shape"], None) for k, v in tensors.items()}
    joined = 0
    for key in list(tensors):
        m = re.fullmatch(r"(.*img_mlp[._])gate_layer(\.lora_(?:down|A)(?:\.default)?\.weight)", key)
        if not m:
            continue
        part = {"gate": m[1] + "gate_layer", "proj": m[1] + "proj"}
        down, up = m[2], m[2].replace("lora_down", "lora_up").replace("lora_A", "lora_B")
        names = [part[p] + s for p in part for s in (down, up)]
        if any(n not in tensors for n in names):
            sys.exit(f"lora-add: {m[1]} is incomplete in this LoRA; nothing was installed")
        gd, gu, pd, pu = (tensors[n] for n in names)
        kind = gd["dtype"]
        if any(t["dtype"] != kind or len(t["shape"]) != 2 for t in (gd, gu, pd, pu)) or kind not in WIDTH:
            sys.exit(f"lora-add: {m[1]} has a layout this program does not know; nothing was installed")
        (gr, width), (gh, _), (pr, _), (ph, _) = gd["shape"], gu["shape"], pd["shape"], pu["shape"]
        alphas = [value(tensors[p + ".alpha"]["dtype"], read(p + ".alpha")) if p + ".alpha" in tensors else None for p in part.values()]
        if (alphas[0] is None) != (alphas[1] is None) or (alphas[0] is not None and alphas[0] / gr != alphas[1] / pr):
            sys.exit(f"lora-add: the halves of {m[1]} have different strengths; nothing was installed")
        # stable-diffusion.cpp does not know gate_up in the lora_unet_ style of names.
        new = re.sub(r"^lora_unet_transformer_blocks_(\d+)_img_mlp_$", r"diffusion_model.transformer_blocks.\1.img_mlp.", m[1]) + "gate_up"
        w = WIDTH[kind]
        g, p = read(names[1]), read(names[3])
        rows = [g[i * gr * w:(i + 1) * gr * w] + bytes(pr * w) for i in range(gh)]
        rows += [bytes(gr * w) + p[i * pr * w:(i + 1) * pr * w] for i in range(ph)]
        out[new + down] = (kind, [gr + pr, width], read(names[0]) + read(names[2]))
        out[new + up] = (kind, [gh + ph, gr + pr], b"".join(rows))
        if alphas[0] is not None:  # the strength is alpha / rank
            out[new + ".alpha"] = ("F32", [], struct.pack("<f", alphas[0] / gr * (gr + pr)))
        for n in names + [p + ".alpha" for p in part.values()]:
            out.pop(n, None)
        joined += 1
    return out, joined


def at(f, tensors, start, name):
    a, b = tensors[name]["data_offsets"]
    f.seek(start + a)
    return f.read(b - a)


def value(kind, data):
    if kind == "BF16":
        return struct.unpack("<f", b"\0\0" + data)[0]
    return struct.unpack(NUMBER[kind], data)[0]


def write(out, meta, src, tensors, start, new):
    """A .safetensors file of what fuse() returned. Copies stay as they are."""
    head, at = {"__metadata__": meta} if meta else {}, 0
    for name, (kind, shape, data) in out.items():
        size = len(data) if data is not None else tensors[name]["data_offsets"][1] - tensors[name]["data_offsets"][0]
        head[name] = {"dtype": kind, "shape": shape, "data_offsets": [at, at + size]}
        at += size
    head = json.dumps(head, separators=(",", ":")).encode()
    head += b" " * (-len(head) % 8)
    with open(src, "rb") as i, open(new, "wb") as o:
        o.write(struct.pack("<Q", len(head)) + head)
        for name, (_, _, data) in out.items():
            if data is None:
                a, b = tensors[name]["data_offsets"]
                i.seek(start + a)
                data = i.read(b - a)
            o.write(data)


def main():
    ap = argparse.ArgumentParser(prog="lora-add", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source", metavar="FILE_OR_URL")
    ap.add_argument("--for", dest="model", choices=MODELS, help="skip the detection")
    ap.add_argument("--name", help="name to use in <lora:name:0.8>")
    ap.add_argument("--private", action="store_true", help="install into the vault")
    ap.add_argument("--out", help="only write a repaired copy to this file")
    a = ap.parse_args()
    if a.out:
        header, start = read_header(a.source)
        meta = header.pop("__metadata__", None)
        with open(a.source, "rb") as f:
            out, joined = fuse(header, lambda k: at(f, header, start, k))
            write(out, meta, a.source, header, start, a.out)
        return print(f"{joined} parts joined")
    here = Path(a.source).expanduser().resolve()
    installed = here.is_file() and here.parent.name in MODELS and here.parent.parent.name == "loras"
    root = here.parent.parent if installed and not a.private else SHARED
    if a.private:
        if not os.path.ismount(VAULT):
            sys.exit("lora-add: the vault is not mounted; run vault-mount first")
        root = VAULT / "private-ai/loras"
    if root.is_relative_to(VAULT):
        os.umask(0o077)
        # The vault is an image file on /home; if /home fills up, the vault can be damaged.
        if shutil.disk_usage(Path.home() / "Documents").free < 5 << 30:
            sys.exit("lora-add: /home has under 5 GB free; not writing to the vault")
    root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        if re.match(r"https?://", a.source):
            url = re.sub(r"(huggingface\.co/[^?]+)/blob/", r"\1/resolve/", a.source)
            src = Path(tmp) / "download"
            subprocess.run(["curl", "-fL", "--retry", "5", "--max-filesize", "4G", "-o", str(src), "--", url], check=True)
            stem = Path(url.split("?")[0]).stem
        else:
            src = here
            stem = src.stem
        header, start = read_header(src)
        meta = header.pop("__metadata__", None)
        model = a.model or guess(header) or (here.parent.name if installed else None)
        if not model:
            sys.exit(f"lora-add: cannot tell which model this is for; add --for with one of: {', '.join(MODELS)}")
        fixed = {(rename(k) if model.startswith("flux-klein") else k): v for k, v in header.items()}
        if len(fixed) != len(header):
            sys.exit("lora-add: two parts would get the same name; nothing was installed")
        changed = sum(k not in header for k in fixed)
        with open(src, "rb") as f:
            out, joined = fuse(fixed, lambda k: at(f, fixed, start, k)) if model == "qwen-image-2.1" else ({k: (v["dtype"], v["shape"], None) for k, v in fixed.items()}, 0)
        name = re.sub(r"[^\w.-]+", "-", a.name or stem).strip("-.") or "lora"
        dest = root / model / f"{name}.safetensors"
        if dest.exists() and dest.resolve() != src:
            sys.exit(f"lora-add: {dest} already exists; choose another --name")
        new = Path(tmp) / "new"
        write(out, meta, src, fixed, start, new)
        dest.parent.mkdir(exist_ok=True)
        new.chmod(0o600 if root.is_relative_to(VAULT) else 0o644)
        os.replace(new, dest)
    print(f"Installed for {model}" + (f" ({changed} parts renamed)" if changed else "") + (f" ({joined} parts joined)" if joined else "") + f". Use it with: <lora:{name}:0.8>")
    if model == "chroma" and not a.model:
        print("Note: this may be a FLUX.1 LoRA. Those share most parts with Chroma but do not always work well.")


main()
