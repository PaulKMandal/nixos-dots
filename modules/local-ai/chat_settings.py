"""chat_settings.py WEBUI.db LAST.json: bring Open WebUI's stored settings up to date before it starts.

Open WebUI copies its environment into the database at the first start and never looks at it again,
so new links and models would not arrive. The links are always replaced; IMAGE_EDIT_MODEL only if
the stored one is the default from before, not something chosen in the settings.
"""
import json, os, sqlite3, sys
from pathlib import Path

db, last = map(Path, sys.argv[1:])
if db.exists():
    was = json.loads(last.read_text()) if last.exists() else {"images.edit.model": "flux-klein"}
    model = os.environ["IMAGE_EDIT_MODEL"]
    with sqlite3.connect(db, timeout=10) as c:
        now = {k: json.loads(v) for k, v in c.execute("select key, value from config where key in ('ui.banners', 'images.edit.model')")}
        links = json.loads(os.environ["WEBUI_BANNERS"])
        new = {"ui.banners": links + [b for b in now.get("ui.banners") or [] if b.get("id") != "links"]}
        if now.get("images.edit.model") == was["images.edit.model"]:
            new["images.edit.model"] = model
        for k, v in new.items():
            if k in now and now[k] != v:
                c.execute("update config set value = ? where key = ?", (json.dumps(v), k))
last.write_text(json.dumps({"images.edit.model": os.environ["IMAGE_EDIT_MODEL"]}))
