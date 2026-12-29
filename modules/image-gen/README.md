# Local image generation (stable-diffusion.cpp, Vulkan)

```sh
imagine "a red fox in snow, golden hour"            # Z-Image Turbo
imagine "wide desert vista" -W 1280 -H 720 -s 7
imagine --model chroma "an oil painting of a lighthouse"   # or chroma-hd
image-edit photo.jpg "make it a snowy winter scene"  # FLUX.2 klein 4B
image-edit me.png "put the hat from image 2 on the person in image 1" -r hat.png
sd-webui                                            # http://127.0.0.1:8368/
```

## LoRAs

Install one with `lora-add FILE_OR_LINK` (from `../local-ai`). It detects the model, fixes
FLUX.2 klein files that would only partly load, and saves to `~/LoRAs/z-image` (for
`imagine`), `~/LoRAs/chroma` (for `imagine --model chroma` or `chroma-hd`) or
`~/LoRAs/flux-klein` (for `image-edit`); `flux-klein-9b`, `qwen-image-2.1` and `qwen-image-edit` are for those models in the web UI. Then name it in the prompt, as in
the chat UI:

```sh
imagine --loras                                     # list them (image-edit --loras too)
imagine "Pixel art style. a red fox <lora:pixel-art:0.8>"
```

Without a number the strength is 1. Any unique part of the name works. A LoRA only fits
the model it was trained for; otherwise you get an error or a warning. Many need a trigger
phrase, given on their download page. `sd-webui` ignores these tags: pick LoRAs from its
own list instead. `~/LoRAs` links to `/var/tmp/qwen4/models/loras` (see `../local-ai`).

## Notes

Results go to `~/Pictures/generated`. Extra arguments are passed to `sd-cli`
(`sd-cli --help`) and override the defaults. Seeds are random unless `-s` is given.

- Z-Image Turbo is text-to-image only: `imagine PROMPT -i photo.png --strength 0.5`
  re-renders a photo loosely, but does not follow edit instructions. Its editing
  sibling has no public weights, so edits use FLUX.2 klein 4B. Both are Apache-2.0.
- Chroma1 has no safety tuning. `chroma` (Flash) takes about 3.5 minutes at its default
  768x768; `chroma-hd` takes about 9 and uses a negative prompt.
- The web UI has a Style button (`styles.json`, `webui/`). `ai-chat` and `private-ai` include the
  same web UI, see `../local-ai`.
- In the web UI pick one of the recipes that start with "Ready:". Each fills in its model
  files and settings. The web UI cannot preset a negative prompt, so type one for Chroma1 HD,
  for example the one in `home.nix`. The other recipes need their files picked by hand.
- The web UI also has FLUX.2 klein 9B and Qwen-Image 2.1, which edit people better; see
  "Editing pictures" in `../local-ai`. Their licenses are non-commercial.
- Weights (about 150 GB) are pinned in `models.nix` and live in `/nix/store`, on the
  root volume, because `/home` is nearly full. Any host that builds this config
  downloads them. Merging the LoRAs there also needs the unmerged files, which can take over 100 GB more
  until the next garbage collection.
