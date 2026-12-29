"""unpack_fp8.py IN OUT: "fp8 scaled" safetensors as plain 16-bit (bf16).

Such files keep an 8-bit weight and a separate scale. sd-cli copies both as they are, and a LoRA
merged into the 8-bit weight then has the wrong strength.
"""
import json
import struct
import sys

import numpy as np


def fp8(b):  # float8_e4m3fn
    s, e, m = -1.0 if b & 128 else 1.0, b >> 3 & 15, b & 7
    return s * (m / 8 * 2.0**-6 if e == 0 else float("nan") if e == 15 and m == 7 else (1 + m / 8) * 2.0 ** (e - 7))


TABLE = np.array([fp8(b) for b in range(256)], np.float32)


def bf16(x):  # rounds to nearest even
    u = np.asarray(x, np.float32).view(np.uint32)
    return ((u + 0x7FFF + (u >> 16 & 1)) >> 16).astype("<u2")


def main(source, target):
    with open(source, "rb") as f:
        size = struct.unpack("<Q", f.read(8))[0]
        head = json.loads(f.read(size))
    data = np.memmap(source, np.uint8, "r", 8 + size)
    head.pop("__metadata__", None)
    raw = lambda k: data[slice(*head[k]["data_offsets"])]
    number = {"F32": "<f4", "F16": "<f2"}

    def scale(k):
        s = k.removesuffix("weight") + "scale_weight"
        if s not in head:
            sys.exit(f"{k} has no scale")
        t = head[s]["dtype"]
        v = (raw(s).view("<u2").astype(np.uint32) << 16).view(np.float32) if t == "BF16" else raw(s).view(number[t])
        if v.size != 1:
            sys.exit(f"{s}: {v.size} values, expected one")
        return float(v[0])

    keep = [k for k in head if k != "scaled_fp8" and not k.endswith((".scale_weight", ".scale_input"))]
    out, at = {}, 0
    for k in keep:
        packed = head[k]["dtype"] == "F8_E4M3"
        n = raw(k).size * (2 if packed else 1)
        out[k] = {"dtype": "BF16" if packed else head[k]["dtype"], "shape": head[k]["shape"], "data_offsets": [at, at + n]}
        at += n
    text = json.dumps(out).encode()
    text += b" " * (-len(text) % 8)
    count = 0
    with open(target, "wb") as f:
        f.write(struct.pack("<Q", len(text)) + text)
        for k in keep:
            if head[k]["dtype"] == "F8_E4M3":
                bf16(TABLE * scale(k))[raw(k)].tofile(f)
                count += 1
            else:
                raw(k).tofile(f)
    print(f"{count} weights unpacked")


main(*sys.argv[1:])
