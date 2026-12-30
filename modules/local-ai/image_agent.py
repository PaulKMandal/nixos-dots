#!/usr/bin/env python3
"""The chat model "image-agent": makes or edits a picture, looks at the result and tries again.

  image_agent.py AGENT.json    {"draw": model, "second": model, "editors": [model, ...]}
  (PORT, SWAP_URL and ENHANCE, the rules in ../image-gen/webui/enhance.json, come from the environment)

This program is in charge, not a model: small vision models miss mistakes and invent others when
asked what is wrong with a picture. The chat model EYES only writes the instruction and answers narrow
questions about one picture at a time; code compares the answers. Arms and hands are left to the
user, since no model here could judge them. Every try is shown, whatever the verdict.
In the chat: --tries 1..5, --editor NAME, "use try 1", and everything the image models know
(--style, --seed, --size, <lora:name:0.8>).
"""
import base64, http.client, itertools, json, os, re, sys, urllib.parse
from http.server import ThreadingHTTPServer
from pathlib import Path

import sensenova_server as chat
from names import Names

AGENT = json.loads(Path(sys.argv[1]).read_text())
SWAP = urllib.parse.urlsplit(os.environ["SWAP_URL"])
RULES = json.loads(Path(os.environ["ENHANCE"]).read_text())
NAMES = Names(chat.OUT.parent)
EYES = "prompt-writer"


class Stopped(Exception):
    pass


def stream(body, stopped):
    """Chunks of a chat completion. Closing the connection makes the model stop."""
    c = http.client.HTTPConnection(SWAP.hostname or "127.0.0.1", SWAP.port, timeout=1800)
    try:
        c.request("POST", "/v1/chat/completions", json.dumps({**body, "stream": True}), {"Content-Type": "application/json"})
        r = c.getresponse()
        if r.status != 200:
            raise RuntimeError(f"{body['model']} answered {r.status}: {r.read(300).decode(errors='replace')}")
        for line in r:
            if stopped():
                raise Stopped
            if line.startswith(b"data: {"):
                piece = json.loads(line[6:])
                if piece.get("error"):
                    raise RuntimeError(str(piece["error"])[:300])
                yield piece
    finally:
        c.close()


def picture(img):
    img = img.copy()
    img.thumbnail((1536, 1536))  # the model does not see more than that
    return {"type": "image_url", "image_url": {"url": "data:image/png;base64," + base64.b64encode(chat.png(img)).decode()}}


def words(text):
    return {"type": "text", "text": text}


def ask(system, content, stopped, schema=None, limit=1500, put=None):
    """The whole answer: text, or the filled-in form. With put, text also goes to the chat as it comes."""
    body = {"model": EYES, "temperature": 0.1, "max_tokens": limit, "chat_template_kwargs": {"enable_thinking": False},
            "messages": [{"role": "system", "content": system}, *(content if put else [{"role": "user", "content": content}])]}
    if schema:
        body["response_format"] = {"type": "json_schema", "json_schema": {"name": "form", "strict": True, "schema": schema}}
    text = ""
    for p in stream(body, stopped):
        for c in p.get("choices", []):
            if new := c.get("delta", {}).get("content"):
                text += new
                if put:
                    put({"content": new})
    if not schema:
        return text.strip()
    try:
        return json.loads(text[text.index("{"): text.rindex("}") + 1])
    except ValueError:
        raise RuntimeError("the chat model did not fill in its form; please try again") from None


def paint(model, prompt, img, stopped, note):
    """(picture, its file name, remarks) from an image model; img is the picture to edit, if any"""
    out, text = None, ""
    body = {"model": model, "messages": [{"role": "user", "content": prompt if img is None else [
        {"type": "image_url", "image_url": {"url": "data:image/png;base64," + base64.b64encode(chat.png(img)).decode()}}, words(prompt)]}]}
    for p in stream(body, stopped):
        status = (p.get("event") or {}).get("data", {})
        if status.get("description") and not status.get("done"):
            note(status["description"])
        for c in p.get("choices", []):
            d = c.get("delta", {})
            text += d.get("content") or ""
            for i in d.get("images") or []:
                out = chat.load_image(base64.b64decode(i["image_url"]["url"].split(",", 1)[1]))
    if out is None:
        raise ValueError(re.sub(r"^(Sorry|Failed): ", "", text).strip().rstrip(".") or f"{model} returned no picture")
    name = re.search(chat.PICTURE, text)
    return out, name[0] if name else "", re.sub(rf"\*{chat.PICTURE}\*", "", text).strip()


# --- the questions ---------------------------------------------------------------------------------

def form(**p):
    return {"type": "object", "additionalProperties": False, "required": list(p), "properties": p}


def one_of(*v):
    return {"type": "string", "enum": list(v)}


def many(item, most):
    return {"type": "array", "maxItems": most, "items": item}


TEXT = {"type": "string"}
COLOUR = one_of("black", "white", "grey", "red", "orange", "yellow", "green", "teal", "blue", "purple", "pink", "brown", "beige", "skin")

ROUTE = """You receive messages for a program that makes and edits pictures. Decide what the last message asks for.
do: "edit" to change the picture that is there; "draw" to make a new picture from a description; "answer" if it is a question or remark that needs words, not a picture.
complete: true if the last message can be carried out by somebody who sees only that message and the picture. false if it refers to earlier messages, such as "yes, do that" or "the same for the other one".
request: only if complete is false: the request in full, in the user's own words as far as possible. Otherwise empty."""
ROUTE_FORM = form(do=one_of("edit", "draw", "answer"), complete={"type": "boolean"}, request=TEXT)

CHANGES = """Somebody wants a picture edited. Which things does the request itself change? "clothes": colour or kind of any garment. "hair". "people": how many there are or who they are. "style": the whole picture is redrawn in another style. "pose": posture, position or action. "other". List only what the request changes, not what it wants to keep.
result: only for a changed pose: what must be visible afterwards, in short plain sentences. Only one thing per sentence: "They shake hands." and "The swords point down." are two. Otherwise empty."""
CHANGES_FORM = form(changes=many(one_of("clothes", "hair", "people", "style", "pose", "other"), 6), result=many(TEXT, 6))

PEOPLE = """List everybody in the foreground of the picture, from left to right, exactly as they look. Look at each person separately; do not assume that clothes match or belong to a set. Leave out people far in the background.
who: a few words. sex: as they appear. hair: colour, "covered" or "bald". top_colours: the one to three main colours on the chest and belly. sleeves: "long", "short", "none" or "unseen". legs: "long" if fabric reaches the ankles, "short" if it ends higher, "bare" if there is only skin, "unseen" if the legs are outside the picture or hidden. leg_colours: the main colours of what covers the legs; "skin" if bare; empty if unseen."""
PEOPLE_FORM = form(people=many(form(
    who=TEXT, sex=one_of("man", "woman", "unclear"), hair=one_of("black", "brown", "blond", "red", "grey", "white", "other", "covered", "bald"),
    top_colours=many(COLOUR, 3), sleeves=one_of("long", "short", "none", "unseen"), legs=one_of("long", "short", "bare", "unseen"),
    leg_colours=many(COLOUR, 2)), 8))

POSE = """Look at the picture and check statements about it. First say for every person in the foreground what they do now: standing, sitting, kneeling or lying, and where their arms are. Then judge each statement only by what you see.
true: "yes", "no" or "unsure"."""
POSE_FORM = form(people=many(TEXT, 8), statements=many(form(statement=TEXT, seen=TEXT, true=one_of("yes", "no", "unsure")), 6))


def people_in(img, stopped):
    return ask(PEOPLE, [picture(img), words("List the people.")], stopped, PEOPLE_FORM)["people"]


def distance(a, b):
    x, y = set(a["top_colours"]), set(b["top_colours"])
    return (3 * ({a["sex"], b["sex"]} == {"man", "woman"}) + 1.5 * (a["hair"] != b["hair"])
            + 4 * (1 - len(x & y) / max(1, len(x | y))))


def pairs(before, after):
    """Who is who, by looks: after a new pose the order can be different."""
    small, big = sorted((before, after), key=len)
    best = min(itertools.permutations(range(len(big)), len(small)), key=lambda q: sum(distance(small[i], big[j]) for i, j in enumerate(q)))
    found = [(small[i], big[j]) for i, j in enumerate(best)]
    return found if small is before else [(b, a) for a, b in found]


def outfit(p):
    """What the next try is told about somebody who came out wrong."""
    look = []
    if p["top_colours"]:
        look.append(f"a {' and '.join(p['top_colours'])} top" + {"long": " with long sleeves", "short": " with short sleeves", "none": " without sleeves"}.get(p["sleeves"], ""))
    if p["legs"] in ("long", "short"):
        look.append(f"{p['legs']} {' and '.join(p['leg_colours'])} trousers or leggings".replace("  ", " "))
    sex = f"is a {p['sex']}" + (" and " if look else "") if p["sex"] != "unclear" else ""
    return f"{p['who'][:1].upper()}{p['who'][1:]} {sex}{'wears ' + ' and '.join(look) if look else ''}.".replace(" .", ".")


LEGS = {"long": "covered legs", "short": "half-covered legs", "bare": "bare legs"}


ALIKE = [{"black", "grey", "white", "beige"}, {"blue", "teal", "green"}, {"red", "orange", "pink"}, {"orange", "yellow", "beige"}, {"purple", "blue", "pink"}]


def compare(before, after, changes):
    """[(what differs although nobody asked for it, how to tell the next try, whether it is worth one)]

    Another shade, or long instead of short, is only mentioned: the model is often wrong about these."""
    out, clothes, colours = [], "clothes" not in changes, "clothes" not in changes and "style" not in changes
    if len(before) != len(after) and "people" not in changes:
        out.append((f"there were {len(before)} people and now there are {len(after)}", f"There are exactly {len(before)} people.", True))
    for a, b in pairs(before, after):
        said, serious = [], False
        differ = lambda what: a[what] != b[what] and "unseen" not in (a[what], b[what])
        far = lambda what: not any(set(a[what]) & group and set(b[what]) & group for group in ALIKE)
        apart = lambda what: a[what] and b[what] and not set(a[what]) & set(b[what])
        if {a["sex"], b["sex"]} == {"man", "woman"} and "people" not in changes:
            said.append(f"was a {a['sex']} and now looks like a {b['sex']}")
            serious = True
        if colours and apart("top_colours"):
            said.append(f"wore {' and '.join(a['top_colours'])} on top and now {' and '.join(b['top_colours'])}")
            serious = serious or far("top_colours")
        if clothes and differ("sleeves"):
            said.append(f"had {a['sleeves'].replace('none', 'no')} sleeves and now {b['sleeves'].replace('none', 'no')} ones".replace("no ones", "none"))
            serious = serious or {a["sleeves"], b["sleeves"]} == {"long", "none"}
        if clothes and differ("legs"):
            said.append(f"had {LEGS[a['legs']]} and now {LEGS[b['legs']]}")
            serious = serious or {a["legs"], b["legs"]} == {"long", "bare"}
        elif colours and apart("leg_colours"):
            said.append(f"wore {' and '.join(a['leg_colours'])} on the legs and now {' and '.join(b['leg_colours'])}")
            serious = serious or far("leg_colours")
        if said:
            out.append((f"{a['who']} " + ", ".join(said), outfit(a), serious))
    return out


# --- the instruction -------------------------------------------------------------------------------

def sentence(text):
    text = text.strip().rstrip(".")
    return f"{text[0].upper()}{text[1:]}." if text else ""


# "Take this image and modify the pose so that": says nothing about the picture.
OPENING = re.compile(r"^(?:please\s+|(?:can|could|would) you\s+(?:please\s+)?)?(?:take|edit|modify|change|alter|adjust|use)\s+(?:this|the|my)\s+(?:image|picture|photo|pose)(?:\s+and\s+(?:edit|modify|change|alter|adjust)\s+(?:it|(?:the|his|her|their)\s+poses?))?\s*(?:,\s*)?(?:so\s+that|such\s+that|so|and\s+make\s+it\s+so\s+that)\s+(?=\S+\s+\S+)", re.I)


def named(text, who):
    """With three or more people "she" could be anybody."""
    text = re.sub(r"^(she|he|they)\b", lambda m: who.strip(), text.strip(), count=1, flags=re.I)
    return re.sub(r"^(her|his|their)\b", lambda m: who.strip() + "'s", text, count=1, flags=re.I)


def sex_of(who):
    found = {s for s, w in (("woman", r"wom[ae]n|girl|lady|ballerina|bride|she|her"), ("man", r"m[ae]n|boy|groom|he|his")) if re.search(rf"\b(?:{w})\b", who, re.I)}
    return found.pop() if len(found) == 1 else None


def correct_sleeves(people, seen):
    """The form often gives everybody the sleeves of one person; the list made for checking is better at it.
    Only where it is certain who is who: one man or one woman in both."""
    for p in people:
        sex = sex_of(p["who"])
        same = [x for x in seen if x["sex"] == sex]
        if not sex or len(same) != 1 or sum(sex_of(x["who"]) == sex for x in people) != 1 or len(people) != len(seen):
            continue
        if same[0]["sleeves"] == "none" and re.search(r"\b(long|short)\b", p["sleeves"], re.I):
            p["sleeves"] = "bare arms without sleeves"
            p["top"] = re.sub(r"\b(?:long|short)[- ]sleeved?\s*", "", p["top"], flags=re.I)


def instruction(wish, img, stopped, restyle=False, seen=()):
    """The same as Enhance in the dashboard (prompt-enhancement-api.ts)."""
    f = ask(RULES["edit"], [picture(img), words("What the user wants: " + (wish or "Redraw the whole picture in another style."))], stopped, RULES["form"], 2500)
    contact = " ".join(filter(None, (sentence(named(b[k], b["who"]) if len(f["bodies"]) > 2 else b[k]) for b in f["bodies"] for k in ("lets_go", "body", "arms", "legs", "face")))) or sentence(f["contact"])
    if restyle and not wish:  # the style itself is worded by the image model's server
        return contact
    correct_sleeves(f["people"], seen)
    outfits = []
    if f["kind"] in ("pose", "contact") and len(f["people"]) > 1:
        for p in f["people"]:
            worn = [x for x in (p[k].strip() for k in ("top", "sleeves", "below")) if x and not re.fullmatch("none|n/a|not visible|not seen", x, re.I)]
            outfits.append(sentence(f"{p['who'].strip()} wears {', '.join(worn)}"))
    first = sentence(f["change"])
    if f["kind"] == "pose":  # small models describe the old pose along with the new one
        wish = OPENING.sub("", wish.strip())
        first = ("" if re.match("change (the|his|her|their) pose", wish, re.I) else "Change the pose: ") + wish.strip().rstrip(".") + "."
    return " ".join(x for x in [first, contact, *outfits, sentence(f["keep"])] if x)


# --- the conversation ------------------------------------------------------------------------------

def shown(model):
    t = NAMES.read()
    key = t["models"].get(model)
    return t["names"].get(key, model) if t["neutral"] and key else model


def option(text, name, pattern):
    m = re.search(rf"(?<!\S)--{name}\s+({pattern})(?!\S)", text)
    return (text[: m.start()] + text[m.end():], m[1]) if m else (text, None)


def earlier_try(messages, number):
    for msg in reversed(messages[:-1]):
        if msg.get("role") == "assistant":
            if m := re.search(rf"\*\*Try {number}\*\*.*?\*({chat.PICTURE})\*", chat.parts(msg)[0], re.S):
                return m[1]
    raise ValueError(f"I can't find a try {number} in this chat")


def said(messages):
    """The conversation as text, without the pictures."""
    out = []
    for msg in messages:
        if msg.get("role") in ("user", "assistant"):
            text = re.sub(r"!\[[^]]*\]\([^)]*\)", "", chat.parts(msg)[0]).strip()
            out.append({"role": msg["role"], "content": text[-1500:] or "(a picture)"})
    return out


class Handler(chat.Handler):
    def answer(self, r, put, stopped):
        try:
            self.work(r["messages"], put, stopped)
        except Stopped:
            pass

    def work(self, messages, put, stopped):
        if canned := chat.housekeeping(messages, "Image"):
            return put({"content": canned})
        text = chat.last_text(messages)
        if chat.asks_for_styles(text):
            return put({"content": chat.style_help()})
        note = lambda t: put({"reasoning_content": t.strip() + "\n\n"})
        text, tries = option(text, "tries", r"[1-5]")
        text, editor = option(text, "editor", r"\S+")
        editors = AGENT["editors"]
        if editor:
            known = {shown(m): m for m in editors} | {m: m for m in editors}
            if editor not in known:
                raise ValueError(f"no editor \"{editor}\"; there are {', '.join(dict.fromkeys(shown(m) for m in editors))}")
            editors = [known[editor]]
        number = re.search(r"\b(?:use|from|with|take|on)\s+try\s+([1-5])\b", text, re.I)
        if number and not chat.parts(messages[-1])[1]:
            name = earlier_try(messages, number[1])
            img = chat.load_image((chat.OUT / f"{name}.png").read_bytes())
            text = (text[: number.start()] + text[number.end():])
            text = re.sub(r"^[\s,.:;]*(?:(?:and|but|then)\b)?[\s,]*", "", text).strip()
            if len(text.split()) < 2:
                return put({"content": f"I'll continue from try {number[1]} (*{name}*). What should change?"})
        else:
            img = next(iter(chat.latest_images(messages)), None)
        extras = " ".join(m[0] for m in re.finditer(chat.LORA_TAG, text))
        text = re.sub(chat.LORA_TAG, "", text)
        while m := re.search(r"\s--(size|seed)\s+\S+", " " + text):
            extras += m[0]
            text = (" " + text).replace(m[0], "", 1)
        text, style = chat.take_style(text)
        if style:
            extras += f" --style {style['id']}"
        text = text.strip()
        do = "edit" if img else "draw"
        if text and not style:
            note("Reading the request")
            last = [words(text)] if img is None else [picture(img), words(text)]
            log = "\n".join(f"{m['role']}: {m['content']}" for m in said(messages[:-1])[-6:])
            got = ask(ROUTE, [words((f"Earlier messages:\n{log}\n\n" if log else "") + ("There is a picture." if img else "There is no picture yet.") + "\n\nThe last message:")] + last, stopped, ROUTE_FORM)
            do = got["do"]
            if not got["complete"] and got["request"].strip():
                text = got["request"].strip()
        if do == "answer":
            history = said(messages[:-1])[-8:]
            now = {"role": "user", "content": [picture(img), words(text)] if img else text}
            return ask("You help with making and editing pictures. Answer briefly and plainly. If a picture is given, say only what you can see, and say so when you are not sure. You can edit pictures when asked to.",
                       [*history, now], stopped, put=put)
        if do == "draw" or img is None:
            if not text:
                raise ValueError("say what to draw, or attach a picture")
            return self.draw(text, extras, int(tries or 1), put, note, stopped)
        self.edit(img, text, extras, bool(style), editors, int(tries or 3), put, note, stopped)

    def show(self, n, model, img, name, remarks, put):
        data = base64.b64encode(chat.png(img)).decode()
        put({"content": f"**Try {n}**, {shown(model)}\n\n![Try {n}](data:image/png;base64,{data})\n\n*{name}*{' ' + remarks if remarks else ''}\n\n"})

    def draw(self, text, extras, tries, put, note, stopped):
        note("Writing the prompt")
        prompt = ask(RULES["new"], [words(text)], stopped, limit=500)
        put({"content": f"> {prompt}\n\n".replace("\n>", " ")})
        for n in range(1, tries + 1):
            self.show(n, AGENT["draw"], *paint(AGENT["draw"], f"{prompt} {extras}", None, stopped, lambda t: note(f"Try {n}: {t}")), put)
        put({"content": "Say what to change and I'll edit it."})

    def edit(self, img, wish, extras, restyle, editors, tries, put, note, stopped):
        note("Looking at the picture")
        before = people_in(img, stopped)
        aim = {"changes": [], "result": []}
        if wish:
            aim = ask(CHANGES, [words("The request: " + wish)], stopped, CHANGES_FORM, 500)
        changes = aim["changes"] + ["style"] * restyle
        note("Writing the instruction")
        prompt = instruction(wish, img, stopped, restyle, () if "clothes" in changes else before)
        put({"content": f"> {prompt or 'Only the style changes.'}\n\n"})
        done, fixes = [], []
        for n in range(1, tries + 1):
            # Twice the favourite, then another one, unless a LoRA made for the favourite is used.
            model = editors[0] if n < 3 or len(editors) == 1 or "<lora:" in extras else AGENT["second"]
            order = " ".join(x for x in [prompt, *fixes, extras] if x)
            if n > 1:
                order = re.sub(r"\s--seed\s+\S+", "", order)
            try:
                result, name, remarks = paint(model, order, img, stopped, lambda t: note(f"Try {n}: {t}"))
            except (ValueError, RuntimeError, OSError) as e:
                if not done:
                    raise
                put({"content": f"Try {n} failed: {e}.\n\n"})  # the earlier ones still count
                break
            self.show(n, model, result, name, remarks, put)
            note(f"Try {n}: Comparing with the original")
            after = people_in(result, stopped)
            wrong = compare(before, after, changes)
            missing = []
            if aim["result"] and "pose" in changes:
                asked = "Statements:\n" + "\n".join("- " + x for x in aim["result"])
                missing = [x["statement"].rstrip(".") for x in ask(POSE, [picture(result), words(asked)], stopped, POSE_FORM)["statements"] if x["true"] == "no"]
            big = [w for w, _, serious in wrong if serious] + [f"I don't see this: {m[0].lower()}{m[1:]}" for m in missing]
            small = [w for w, _, serious in wrong if not serious]
            done.append((3 * len(big) + len(small), n, name))
            if small:
                put({"content": "Maybe changed a little: " + "; ".join(small) + ".\n\n"})
            if not big:
                if not small:
                    put({"content": "I found no difference in people or clothes." if before else "Done."})
                break
            put({"content": "Possible problem: " + "; ".join(big) + (". Trying again.\n\n" if n < tries else ".")})
            fixes = list(dict.fromkeys(fix for _, fix, serious in wrong if serious))
        _, best, name = min(done)
        hands = " Please check arms, hands and left and right yourself: I can't judge those." if before else ""
        if len(done) > 1:
            put({"content": f"\n\n**Best: try {best}** (*{name}*)." + hands + " To go on from another one, say for example \"use try 1\" and what to change."})
        else:
            put({"content": hands})


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(os.environ["PORT"])), Handler).serve_forever()
