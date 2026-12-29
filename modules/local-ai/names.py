"""Neutral names for the user's own models and LoRAs, kept in DATA/names.json.

  {"neutral": true, "names": {"loras/z-image/Some_File": "z-image-lora-1"}, "models": {"my-some-file": "models/..."}}

While "neutral" is true the programs show the second name instead of the file name. The page
/names on llama-swap's port switches it and renames (llama-swap-names.patch); it takes effect at
once. The files themselves are never renamed, and either name works when typed.
"""
import contextlib, fcntl, json, os, re
from pathlib import Path


class Names:
    def __init__(self, data):
        self.file, self.seen, self.table = Path(data) / "names.json", None, {}

    def read(self):
        try:
            s = self.file.stat()
            if self.seen != (s.st_mtime_ns, s.st_ino):
                self.table, self.seen = json.loads(self.file.read_text()), (s.st_mtime_ns, s.st_ino)
        except (OSError, ValueError):
            pass  # missing, or being edited by hand
        t = self.table if isinstance(self.table, dict) else {}
        return {"neutral": True, "names": {}, "models": {}, **t}

    @contextlib.contextmanager
    def change(self):
        with open(self.file.with_name("names.lock"), "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            t = self.read()
            before = json.dumps(t)
            yield t
            if json.dumps(t) != before or not self.file.exists():
                new = self.file.with_name("names.json.part")
                new.write_text(json.dumps(t, indent=1, ensure_ascii=False))
                os.replace(new, self.file)

    def add(self, keys):
        """Give each of "models/<folder>/<file name>" and "loras/..." a neutral name, once.
        The LoRAs that come with the programs have one already."""
        keys = [k for k in keys if not k.split("/", 2)[2].startswith(("style-", "ready-"))]
        known = self.read()["names"]
        if all(k in known for k in keys):
            return known
        with self.change() as t:
            for k in keys:
                if k not in t["names"]:
                    what, folder, _ = k.split("/", 2)
                    base, n = f"{folder}-{'lora' if what == 'loras' else 'custom'}", 1
                    while f"{base}-{n}" in t["names"].values():
                        n += 1
                    t["names"][k] = f"{base}-{n}"
            return t["names"]

    def swap(self, text, back=False):
        """File names in a text to neutral ones, if those are to be shown; back always works."""
        t = self.read()
        if not (back or t["neutral"]) or not t["names"]:
            return text
        pairs = {k.split("/", 2)[2]: v for k, v in t["names"].items()}
        if back:
            pairs = {v: k for k, v in pairs.items()}
        some = "|".join(re.escape(k) for k in sorted(pairs, key=len, reverse=True))
        return re.sub(rf"(?<![\w-])(?:{some})(?![\w-])", lambda m: pairs[m[0]], text)

    def swap_all(self, value, back=False, skip=()):
        """The same for every string in a JSON value, except pictures and the keys in skip."""
        if isinstance(value, str):
            return value if len(value) > 2000 else self.swap(value, back)
        if isinstance(value, list):
            return [self.swap_all(v, back, skip) for v in value]
        if isinstance(value, dict):
            return {k: v if k in skip else self.swap_all(v, back, skip) for k, v in value.items()}
        return value
