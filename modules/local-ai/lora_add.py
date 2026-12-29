"""lora-add FILE_OR_URL [--private] [--for MODEL] [--name NAME]

Installs a LoRA for the local image models: works out which model it was made for,
renames parts that stable-diffusion.cpp would not recognise, and saves it in ~/LoRAs.
With --private it goes into the mounted vault, where only private-ai sees it.
Also repairs a file that is already in one of those folders, in place.
"""
import argparse, json, os, re, shutil, struct, subprocess, sys, tempfile
from pathlib import Path

SHARED = Path("/var/tmp/qwen4/models/loras")
VAULT = Path.home() / "Vault"
MODELS = ("z-image", "flux-klein", "flux-klein-9b", "chroma", "sensenova")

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


def main():
    ap = argparse.ArgumentParser(prog="lora-add", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source", metavar="FILE_OR_URL")
    ap.add_argument("--for", dest="model", choices=MODELS, help="skip the detection")
    ap.add_argument("--name", help="name to use in <lora:name:0.8>")
    ap.add_argument("--private", action="store_true", help="install into the vault")
    a = ap.parse_args()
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
        name = re.sub(r"[^\w.-]+", "-", a.name or stem).strip("-.") or "lora"
        dest = root / model / f"{name}.safetensors"
        if dest.exists() and dest.resolve() != src:
            sys.exit(f"lora-add: {dest} already exists; choose another --name")
        if meta:
            fixed = {"__metadata__": meta, **fixed}
        head = json.dumps(fixed, separators=(",", ":")).encode()
        head += b" " * (-len(head) % 8)
        new = Path(tmp) / "new"
        with open(src, "rb") as i, open(new, "wb") as o:
            i.seek(start)
            o.write(struct.pack("<Q", len(head)) + head)
            shutil.copyfileobj(i, o, 16 << 20)
        dest.parent.mkdir(exist_ok=True)
        new.chmod(0o600 if root.is_relative_to(VAULT) else 0o644)
        os.replace(new, dest)
    print(f"Installed for {model}" + (f" ({changed} parts renamed)" if changed else "") + f". Use it with: <lora:{name}:0.8>")
    if model == "chroma" and not a.model:
        print("Note: this may be a FLUX.1 LoRA. Those share most parts with Chroma but do not always work well.")


main()
