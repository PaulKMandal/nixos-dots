# Local AI chat and images

| | `ai-chat` | `private-ai` |
|---|---|---|
| Data | `~/.local/share/local-ai` | `~/Vault/private-ai` |
| Network | yes (web search) | none |
| Runs | background service, http://127.0.0.1:8081 | until its window is closed |

The **image dashboard** (make, edit and restyle pictures) and **model load times** are linked
in the notice at the top of the chat. Both also open chat, images and load times in tabs of their own.

`private-ai` opens its window at once: the image dashboard works after a second or two and the chat
after about 6 (longer for the first start after a reboot). To get there it leaves out the libraries for Open WebUI's built-in document
search and local voice models (`leftOut` in `package.nix`); attached files still work.

`private-ai` needs the vault (`vault-mount`) and runs Open WebUI, the models and its own
browser in a bubblewrap sandbox. The rest of the disk is read-only to it, `/tmp` is in
memory, and Docker, D-Bus and the journal are hidden. Not covered: the clipboard,
screenshots, and swap (which is on the encrypted system disk).

- `orion` is TheDrummer's creative-writing fine-tune of Gemma 4 26B and can see images. About
  23-26 tokens/s, 25 GB. It thinks before it answers. Its model page states no licence.
- `chroma`, `chroma-hd`, `z-image` and `z-image-abl` draw what you type. `qwen-edit`,
  `qwen-2511`, `qwen-omni`, `flux-klein` and `flux-klein-9b` edit the attached picture, or the last
  one in the chat; see "Editing pictures". They show progress, and Stop frees the GPU after the
  current step. `z-image-abl` and `flux-klein-abl` swap in an abliterated text encoder; on
  ordinary prompts the results are nearly the same.
- Chroma has no safety tuning. Flash (`chroma`) takes about 2 minutes at 512x512, 3.5 at
  768x768 (default) and 5.5 at 1024x1024. `chroma-hd` looks better but takes about 9 minutes at
  768x768, or up to 18 while other programs are busy. Z-Image is much faster and better at text.
- The Image button uses Z-Image to generate and `qwen-2511-abl` to edit (about 5 minutes), without progress. Its
  Stop does not cancel the drawing.
- `sensenova-chat` is a chat that can see images, up to about 16K tokens. Replies start without
  thinking. Ask for a picture or a change to one and it makes it. Once a chat has a picture, such
  requests edit the latest one; for a new picture use a new chat or `sensenova-draw`.
- `sensenova-chat-abl` is the same chat with most refusals removed. Switching between the two in
  one conversation makes the next reply slower, as the history is read again.
- `sensenova-chat`, `-chat-abl`, `-draw`, `-edit`, `-ask` and `-tutorial` are one model. Edit and ask use the attached
  image, or the last SenseNova image in the chat. Prompts may end with `--size 768x512 --seed 7`.
- llama-swap starts models on demand and unloads what does not fit; the GB figures are in
  `package.nix`.
  A line above the reply says when a model is loading, how long it took, or that it failed.
  These are patches (`llama-swap-*.patch`); if a llama-swap update breaks them, use the stock
  package in `package.nix` and turn `sendLoadingState` off.

## Editing pictures

| Chat model | Is | Time at 1 megapixel | Use it for |
|---|---|---|---|
| `qwen-2511` | Qwen-Image-Edit 2511 | 4.5-5 min | people: new poses, several people |
| `qwen-2511-custom` | an uncensored retrained 2511 | 5-5.5 min | what 2511 was never taught |
| `qwen-edit` | Qwen-Image 2.1 Turbo | 3.5-4 min | the same, a little less exact |
| `qwen-omni` | a fine-tune of Qwen-Image 2.1 Turbo | 4 min | what the others were never taught |
| `flux-klein-9b` | FLUX.2 klein 9B | 3-3.5 min | styles, clothes, hair; has the most LoRAs. First in the dashboard |
| `flux-klein` | FLUX.2 klein 4B | 1.5-2 min | quick tries only |

`qwen-2511-abl`, `qwen-edit-abl` and `flux-klein-abl` have an abliterated text encoder; the image
model is the same, so use LoRAs for what it never learned. The dashboard has all but
`flux-klein-abl`, as "Ready: ... (edit pictures)".

This comes from 3 to 21 edits of generated pictures of people per model, one try each (2026-12-29).
`qwen-2511-custom` had 3. All keep limbs in place when only colours or the style change. When two or three people take a new
pose, both klein models tend to swap clothes and faces or add hands. The Qwen models' styles are weaker than klein's.

Final check on nine new pictures (also anime, old black and white, from above, dark, wheelchairs), one try
each, prompts written by Enhance: a klein 9B fine-tune got seven right, `qwen-omni` eight. With one to
three people both were good. With six people klein left some seated, added one and gave some extra hands; Omni was right. With eight, both
mixed up outfits, and only Omni did the new pose. So for more than three people use Omni.
Without Enhance the klein fine-tune got five right: it also lost one of three men and changed a player's
trousers. `qwen-2511-custom` with Enhance got six right.

- Say what must stay: "Keep their faces, clothes and the background."
- With several people, name each from left to right with the complete outfit, sleeves and trousers too. For a hug or a lift say where
  each person's arms go. Enhance does both. With a klein 9B fine-tune this stopped swapped outfits in every try and made hugs readable;
  8 steps helped a little at twice the time, another seed or 16-bit weights did not.
- Keep the recommended steps and CFG. At 20 steps and CFG 7, klein 4B drew an extra hand and a fused
  arm in a hug, and took ten times as long.
- The result has the shape of your picture, trimmed by a few pixels to a multiple of 32.
- 2511 and klein 4B are Apache-2.0; for `qwen-2511-custom` see its Civitai page (version 3194719). Qwen-Image 2.1 and klein 9B have non-commercial licenses.

## Image dashboard

This is the stable-diffusion.cpp web UI from `../image-gen`, run by llama-swap so that it shares
the GPU limit. Pick a "Ready:" recipe under the model button. To edit a picture, use one of the
"edit pictures" recipes and add it as a reference image
(JPEG, PNG, WebP or AVIF, not HEIC; big ones are shrunk to about 1 megapixel). Your own models in the vault are listed under `my/`.

Opening it can unload an idle chat model. It stays up when idle, but frees its model's memory after 5
minutes. Loading a large chat model can stop it, never while it is drawing; the page starts it again
when needed.

While drawing, the chat and the dashboard show the time so far and the average per step. The
average leaves out the first step, which includes loading. The dashboard's Details button shows
the times, model files, settings, the seed used, the prompt sent and the saved file.

**Unload models** in the dashboard, or the same link in the chat's banner, frees the GPU: it stops every
model and whatever it is doing. If the dashboard was stopped for another model it says "Asleep"; Generate then says
what it is waiting for.

Picking a model sets its recommended steps, CFG and sampler. If you change them, the page says what
the model recommends, with a button to go back.

While a picture is drawn you see it take shape. Closing or reloading the page changes nothing: it
shows the same job again. If the dashboard itself stops halfway (another model needed the memory, a
crash, a power cut), it draws the picture again by itself, with the same seed, from step 1. Until the
result is saved, the request and the picture after each step are in `images/unfinished/`. Cancelled
and failed jobs leave their step pictures there; delete them when you like.

## How was this picture made?

**Picture settings** at the top of the dashboard: open or drop a saved PNG to see its prompt, seed, steps, sampler,
size, model files and LoRAs, and to copy them. **Use these settings** puts them into the form and picks the
model. The original of an edit is not in the file: add it again as the reference picture. Pictures from
the chat and copies exported without metadata have no settings inside.

## Saved pictures

Every finished picture is saved by itself, from the chat, the Image button and the dashboard, even
if the tab is closed while it is being drawn:

- `ai-chat`: `~/Pictures/ai-chat` (a link to `~/.local/share/local-ai/images`)
- `private-ai`: `~/Vault/private-ai/images`

Pictures from the dashboard contain the prompt, settings, model file names and folders as hidden
text, also when neutral names are on. Its **Export without metadata** button gives a copy without
them, with the same pixels; **Download** gives the full file. Pictures from the chat's image models and the
Image button have no such text. The original picture is never inside an edited one.

Nothing there is ever deleted automatically. A drawing is lost only if it is stopped, or if
`private-ai` itself is closed before it finishes.

## Enhance

**Enhance** in the dashboard rewrites a short prompt into a full one. It sees the reference picture,
so "make them hug" becomes an instruction that names each person and where their arms go. "Restore
original" undoes it. Settings, Prompt Enhancement: choose the model (`prompt-writer`, which is
`gemma4-abl` with a small context, or any of the chat models that see pictures) and the rules. "Automatic" has one set of rules for edits and one for new
pictures, in `../image-gen/webui/enhance.json`; edit them there, or save your own as a preset.

With the automatic rules and a picture, the model fills in a form (who is in the picture, their
outfits, the change, what stays) and the dashboard writes the prompt from it. For a new pose it keeps
your own words and adds everybody's outfit: in tests with a klein 9B fine-tune that stopped outfits from being
mixed up, while another seed, 8 steps or 16-bit weights did not.

If people touch each other, it says who holds whom and where. For a new pose with contact it describes
each person completely: which hands let go, how the body is placed, where both arms and legs go and where
the face is. With the klein 9B fine-tune the short wish alone gave a lift extra hands and missing legs in every
try; described like this, limbs were right in most, though fingers were often wrong. Still unreliable:
a piggyback ride when the one who carries stood behind before (two bodies become one).

## Image agent

Choose `image-agent` in the chat, attach a picture and say what to change; without a picture it draws one.
It writes the instruction as Enhance does, edits, compares people, clothes and pose with the original, and tries
again if something looks wrong, up to three times. It shows every try and names the best. In ten test edits the retry
helped in four of five cases and made one worse, and it missed two extra people in a group. It can't judge arms, hands
and fingers: check those yourself.

- `use try 1` and a change: go on from that picture instead of the last one.
- `--tries 1` to `5`, `--editor NAME`; also `--style`, `--seed`, `--size` and `<lora:name:0.8>`.
- It starts with your own fast klein 9B model if there is one and takes `qwen-omni` for the third try.

## Editing only a part

In the dashboard, add a reference picture and press **Edit only part of the picture**. Draw boxes or
paint, erase, undo or invert; the mark is pink, cyan or orange, whichever shows best. The model sees
the whole picture but only draws inside the mark.

## LoRA presets

A model can always use certain LoRAs. The dashboard remembers the LoRAs you add per recipe, also for
your own models. In the chat send `--preset <lora:name:0.8>` once as a message of its own;
`--preset` shows them, `--preset off` and `--preset reset` do what they say. They are kept in
`lora-presets.json` in the data folder. `<lora:name:0.5>` in a prompt wins for that picture.

`qwen-omni` has the Omni LoRA merged in at strength 0.5; `qwen-omni-lora` ("adjustable") has it as a
preset at the same strength. At 1 it added people and bent an arm in tests.

## ComfyUI

The link in the chat's banner, or `/comfyui/` on llama-swap's port. It takes turns on the
GPU with the other models and stops after 30 minutes without use. It has the same model files
(load `.gguf` ones with the "GGUF" nodes), your own models and all LoRAs, can write only to `comfyui/`
in the data folder, and runs with `--offline`. Add-ons go into `comfyui/custom_nodes`; those that need more Python
packages do not work until they are added to `comfyui/wheels.json`. Its pictures contain the
whole workflow, and it shows the real file names whatever Model names says.

## Styles

- Dashboard: the **Style** button. Search, filter by kind (photo, painting, cartoon, ...), pick one.
  With a reference picture it restyles that picture, and the prompt can be empty. "Your own"
  saves a style in that browser, so in the vault for `private-ai`.
- Chat: end a prompt with `--style watercolor`, for any image model or SenseNova chat. Attach a
  picture and use `flux-klein` or SenseNova to restyle it. `--styles` lists them all.

A style adds words to the prompt and, where that model draws the style better with one, a LoRA. The
list, with the wording and LoRAs, is `../image-gen/styles.json`; the LoRA files are in
`../image-gen/models.nix`.

What worked when redrawing a photo of three gymnasts (one try each, 2026-12-29; poses and limbs stayed
right in all of them):

| Style | klein 9B | Qwen 2.1 Turbo | 2511 |
|---|---|---|---|
| Anime | good without a LoRA, even with only "Anime" as the prompt | zooms in and cuts off feet; the Anime Flat LoRA fixes that | mild, more like an outlined drawing |
| 90s anime | Retro Anime LoRA: a clear difference | not tested | not tested |
| Cartoon | good without a LoRA | outlines only | good without a LoRA |

The wording that worked, to use in your own prompts:

> Redraw the whole picture as a modern anime illustration, clean line work, cel shading, vivid
> colours. Keep the same subjects, poses and composition.

Name the line work, shading and colours, not only the style, and say what must stay.

## Load times

Every model load is timed and kept in `load-times.jsonl` in the data folder (in the vault for
`private-ai`). The line above the reply shows the usual time, and `/load-times` on llama-swap's
port shows average, fastest and slowest of the last 20 loads. The dashboard's own loads are not counted.

## LoRAs

1. `lora-add FILE_OR_LINK`, for example `lora-add ~/Downloads/ink.safetensors` or a Hugging Face
   file link. It finds out which model the LoRA is for and saves it in that model's folder in
   `~/LoRAs` (a link to `/var/tmp/qwen4/models/loras`). No restart is needed. Copying the file
   there by hand works too, but many FLUX.2 klein LoRAs need the renaming that `lora-add` does.
   The `-abl` models share the folder of their base model.
2. Type its name in the prompt: `<lora:pixel-art:0.8> a castle`. 0.8 is the strength; part of
   the name is enough if it is unique. Several can be combined. Many need a trigger word from
   their web page.

Send just `--loras` to a model to list what it can use. FLUX.2 klein LoRAs only fit the size
they were made for: `flux-klein` is for 4B, `flux-klein-9b` for 9B. FLUX.1 ones fit neither. Qwen ones
for "Qwen 2.1" go with `qwen-edit` and `qwen-omni`; those for the older Qwen-Image and Qwen-Image-Edit
(most of them) go with `qwen-2511`. Chroma ones must be for Chroma. Many Qwen 2.1 ones need
`lora-add`, which joins parts that would otherwise be left out. If one does not fit, the reply says
so. `~/LoRAs` is outside the vault, so its file names are visible when the vault is closed.

`chroma-remix` redraws the attached or last picture from a description of the result:
`--strength 0.3` stays close, 0.9 is nearly new, 0.6 is the default. It does not follow
instructions such as "make the car red"; the editors above do.

## Model names

Your own models and all LoRAs get a neutral name, such as `flux-klein-9b-custom-1` or `z-image-lora-2`.
**Model names** in the notice at the top of the chat (`/names` on llama-swap's port) switches the chat,
the dashboard, load messages and load times between neutral names and file names, and lets you choose
the neutral names yourself. It starts on neutral. Reload the page to see the change.

- Nothing is renamed on disk. In a prompt, `<lora:...>` takes either name.
- The list is `names.json` in the data folder (in the vault for `private-ai`).
- Not covered: SenseNova's LoRAs, replies already in a chat, the address bar when a model is linked, log
  files, and the process list. New pictures always get the neutral name.

## Your own models and LoRAs in the vault

Only `private-ai` sees these. It creates the folders in `~/Vault/private-ai` when it starts.

- LoRAs: `lora-add --private FILE_OR_LINK`, or copy into `loras/<model>`. `~/LoRAs` still works
  as well; if both have the same name, the vault's is used.
- Models: put a `.gguf` in `models/chat`, or a `.gguf`/`.safetensors` in `models/z-image`,
  `models/flux-klein` (4B), `models/flux-klein-9b`, `models/qwen-image-2.1`, `models/qwen-image-edit` or `models/chroma` (fine-tunes of those models only). After a restart of
  `private-ai` it is in the model list as `my-<name>`, and in the image dashboard as the
  recipe "Ready: my <name>", with the right text encoder and VAE filled in. Steps and CFG follow the file name: klein files with
  "base" get 20 steps and CFG 4, others 4 steps; Qwen files with "turbo", "lightning" or "rapid" get the fast settings, others 40 steps. For image input, put the chat model
  and its `mmproj` file together in a subfolder. Chroma files with "flash" in the name use the
  fast settings.

**Disk space:** the vault is an image file on `/home`. If `/home` fills up, writes inside the
vault fail and it can be damaged, even when the vault itself shows free space. `private-ai`
warns below 20 GB, and `lora-add --private` refuses below 5 GB. Copying files in by hand is
not checked.

**What still shows outside the vault:** while a model runs, its file name is visible to your
other programs in the process list. Links given to `lora-add` stay in the shell history.

## GPU hangs with SenseNova

On 2026-12-28 the GPU hung and reset while Chromium and SenseNova (ROCm) used it together.
`private-ai`'s own window therefore runs without the GPU. `ai-chat` opens in the default
browser, which does use it, so prefer `private-ai` for SenseNova. (Chromium's `--disable-gpu`
is not enough: it still opens the GPU.) That the browser is the trigger is likely, not
proven. After a reset the SenseNova server exits, and the next request starts a new one.

## Files outside this repo

`configuration.nix` exempts `/var/tmp/qwen4` from the 30-day `/var/tmp` cleanup.

- `~/Documents/Research/Qwen4/run-model.sh` and its `result*` links: chat presets, llama.cpp.
- `/var/tmp/qwen4/models`: weights, including a copy of SenseNova's.
- `/var/tmp/qwen4/sensenova`: `rootfs` is `docker export` of `sensenova-u16:rocm`, `cache` is its
  compiled GPU kernels. `~/Documents/Research/SenseNova-U1.6-ROCm` holds `u16.py`.
  Empty `app`, `models` and `images` directories and a `server.py` file must exist in `rootfs`.
