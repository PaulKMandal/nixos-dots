# Local AI chat and images

| | `ai-chat` | `private-ai` |
|---|---|---|
| Data | `~/.local/share/local-ai` | `~/Vault/private-ai` |
| Network | yes (web search) | none |
| Runs | background service, http://127.0.0.1:8081 | until its window is closed |

The **image dashboard** (make, edit and restyle pictures) and **model load times** are linked
in the notice at the top of the chat. `private-ai` also opens each in its own tab.

`private-ai` opens its window at once: the image dashboard works after a second or two and the chat
after about 6 (longer for the first start after a reboot). To get there it leaves out the libraries for Open WebUI's built-in document
search and local voice models (`leftOut` in `package.nix`); attached files still work.

`private-ai` needs the vault (`vault-mount`) and runs Open WebUI, the models and its own
browser in a bubblewrap sandbox. The rest of the disk is read-only to it, `/tmp` is in
memory, and Docker, D-Bus and the journal are hidden. Not covered: the clipboard,
screenshots, and swap (which is on the encrypted system disk).

- `orion` is TheDrummer's creative-writing fine-tune of Gemma 4 26B and can see images. About
  23-26 tokens/s, 25 GB. It thinks before it answers. Its model page states no licence.
- `chroma`, `chroma-hd`, `z-image` and `z-image-abl` draw what you type. `flux-klein` and
  `flux-klein-abl` edit the attached picture, or the last one in the chat. They show
  progress, and Stop frees the GPU after the current step. `-abl` swaps in an abliterated
  text encoder; on ordinary prompts the results are nearly the same.
- Chroma has no safety tuning. Flash (`chroma`) takes about 2 minutes at 512x512, 3.5 at
  768x768 (default) and 5.5 at 1024x1024. `chroma-hd` looks better but takes about 9 minutes at
  768x768, or up to 18 while other programs are busy. Z-Image is much faster and better at text.
- The Image button uses Z-Image to generate and FLUX.2 klein to edit, without progress. Its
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

## Image dashboard

This is the stable-diffusion.cpp web UI from `../image-gen`, run by llama-swap so that it shares
the GPU limit. Pick a "Ready:" recipe under the model button. To edit a picture, use FLUX.2 klein
and add it as a reference image
(JPEG, PNG, WebP or AVIF, not HEIC; big ones are shrunk to about 1 megapixel). Your own models in the vault are listed under `my/`.

Opening it can unload an idle chat model. It stays up when idle, but frees its model's memory after 5
minutes. Loading a large chat model can stop it, never while it is drawing; the page starts it again
when needed.

While drawing, the chat and the dashboard show the time so far and the average per step. The
average leaves out the first step, which includes loading. The dashboard's Details button shows
the times, model files, settings, the seed used, the prompt sent and the saved file.

Picking a model sets its recommended steps, CFG and sampler. If you change them, the page says what
the model recommends, with a button to go back.

While a picture is drawn you see it take shape. Closing or reloading the page changes nothing: it
shows the same job again. If the dashboard itself stops halfway (another model needed the memory, a
crash, a power cut), it draws the picture again by itself, with the same seed, from step 1. Until the
result is saved, the request and the picture after each step are in `images/unfinished/`. Cancelled
and failed jobs leave their step pictures there; delete them when you like.

## Saved pictures

Every finished picture is saved by itself, from the chat, the Image button and the dashboard, even
if the tab is closed while it is being drawn:

- `ai-chat`: `~/Pictures/ai-chat` (a link to `~/.local/share/local-ai/images`)
- `private-ai`: `~/Vault/private-ai/images`

Nothing there is ever deleted automatically. A drawing is lost only if it is stopped, or if
`private-ai` itself is closed before it finishes.

## Styles

- Dashboard: the **Style** button. Search, filter by kind (photo, painting, cartoon, ...), pick one.
  With a reference picture it restyles that picture, and the prompt can be empty. "Your own"
  saves a style in that browser, so in the vault for `private-ai`.
- Chat: end a prompt with `--style watercolor`, for any image model or SenseNova chat. Attach a
  picture and use `flux-klein` or SenseNova to restyle it. `--styles` lists them all.

A style only adds words to the prompt. The list is `../image-gen/styles.json`.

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
they were made for: `flux-klein` is for 4B, `flux-klein-9b` for your own 9B model. FLUX.1 ones fit neither. Chroma ones must be for Chroma. If one does not fit, the reply says
so. `~/LoRAs` is outside the vault, so its file names are visible when the vault is closed.

`chroma-remix` redraws the attached or last picture from a description of the result:
`--strength 0.3` stays close, 0.9 is nearly new, 0.6 is the default. It does not follow
instructions such as "make the car red"; `flux-klein` does.

## Your own models and LoRAs in the vault

Only `private-ai` sees these. It creates the folders in `~/Vault/private-ai` when it starts.

- LoRAs: `lora-add --private FILE_OR_LINK`, or copy into `loras/<model>`. `~/LoRAs` still works
  as well; if both have the same name, the vault's is used.
- Models: put a `.gguf` in `models/chat`, or a `.gguf`/`.safetensors` in `models/z-image`,
  `models/flux-klein` (4B), `models/flux-klein-9b` or `models/chroma` (fine-tunes of those models only). After a restart of
  `private-ai` it is in the model list as `my-<file name>`, and in the image dashboard as the
  recipe "Ready: my <file name>", with the right text encoder and VAE filled in. FLUX.2 klein 9B
  has a non-commercial license and uses the Qwen3 8B text encoder, which is included. For image input, put the chat model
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
