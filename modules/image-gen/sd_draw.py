"""Runs sd-cli with easy LoRA tags. Used by imagine and image-edit.

  sd_draw.py LORA_DIR --loras
  sd_draw.py LORA_DIR PROMPT [SD_CLI_ARGS...]

<lora:NAME:STRENGTH> works as in the chat UI (../local-ai/image_server.py): strength
defaults to 1, case is ignored, and any unique part of the name will do.
"""
import math, os, re, subprocess, sys

EXTENSIONS = (".safetensors", ".gguf", ".ckpt", ".pt")


def installed(folder):
    """Relative path of each LoRA file, with its name."""
    found = {}
    for root, _, files in os.walk(folder, followlinks=True):
        for f in files:
            stem, ext = os.path.splitext(f)
            if ext.lower() in EXTENSIONS:
                found[os.path.relpath(os.path.join(root, f), folder)] = stem
    return found


def listing(folder):
    names = sorted(installed(folder).values(), key=str.lower)
    if not names:
        return f"No LoRAs are installed for this model. Put .safetensors files in {folder}"
    return "LoRAs for this model:\n" + "".join(f"  <lora:{n}:0.8>\n" for n in names) + f"Folder: {folder}"


def resolve(prompt, folder):
    """Rewrites the tags to the full form sd-cli needs."""
    def tag(m):
        body = re.fullmatch(r"<lora:([^:>]+)(?::([^:>]*))?>", m[0])
        if not body:
            raise ValueError(f"cannot read {m[0]}; write <lora:NAME> or <lora:NAME:0.8>")
        name, strength = body[1].strip(), body[2] or "1"
        want = name.lower().removesuffix(".safetensors")
        known = installed(folder)
        hits = [p for p, n in known.items() if n.lower() == want] or [p for p, n in known.items() if want in n.lower()]
        if len(hits) != 1:
            raise ValueError(f'{"more than one" if hits else "no"} LoRA matches "{name}".\n{listing(folder)}')
        try:
            value = float(strength)
        except ValueError:
            value = math.nan
        if not math.isfinite(value):
            raise ValueError(f"the strength in {m[0]} must be a number such as 0.8")
        return f"<lora:{hits[0]}:{value:g}>"
    return re.sub(r"<lora:[^>]*>?", tag, prompt)


def main():
    folder, prompt, *args = sys.argv[1:]
    if prompt == "--loras":
        print(listing(folder))
        return 0
    try:
        prompt = resolve(prompt, folder)
    except ValueError as e:
        print(e, file=sys.stderr)
        return 1
    p = subprocess.Popen(["sd-cli", "--lora-model-dir", folder, "-p", prompt, *args],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log = b""
    try:
        while chunk := os.read(p.stdout.fileno(), 65536):  # unbuffered, for the progress bar
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
            log += chunk
        code = p.wait()
    except KeyboardInterrupt:
        p.wait()
        return 130
    text = log.decode(errors="replace")
    for path in re.findall(r"LoRA '(.*?)' has no matching model weights", text):
        print(f"\n{os.path.basename(path)} was made for a different model, so nothing was drawn.", file=sys.stderr)
    for done, total, path in dict.fromkeys(re.findall(
            r"\((\d+) / (\d+)\) LoRA tensors have been applied, lora_file_path = (.*?)(?: ---|\x1b|\n|$)", text)):
        if int(done) < int(total):
            print(f"\nWarning: only {done} of {total} parts of {os.path.basename(path)} fit this model.", file=sys.stderr)
    return code if code >= 0 else 128 - code


sys.exit(main())
