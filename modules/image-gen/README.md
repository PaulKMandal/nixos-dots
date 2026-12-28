# Local image generation (stable-diffusion.cpp, Vulkan)

```sh
imagine "a red fox in snow, golden hour"            # Z-Image Turbo
imagine "wide desert vista" -W 1280 -H 720 -s 7
image-edit photo.jpg "make it a snowy winter scene"  # FLUX.2 klein 4B
image-edit me.png "put the hat from image 2 on the person in image 1" -r hat.png
sd-webui                                            # http://127.0.0.1:8368/
```

Results go to `~/Pictures/generated`. Extra arguments are passed to `sd-cli`
(`sd-cli --help`) and override the defaults. Seeds are random unless `-s` is given.

- Z-Image Turbo is text-to-image only: `imagine PROMPT -i photo.png --strength 0.5`
  re-renders a photo loosely, but does not follow edit instructions. Its editing
  sibling has no public weights, so edits use FLUX.2 klein 4B. Both are Apache-2.0.
- In the web UI pick the `z-image-turbo` or `flux2-klein-4b` recipe, the
  `Qwen3-4B` text encoder, and the matching VAE (`z-image-ae` or `flux2-vae`).
- Weights (about 16 GB) are pinned in `models.nix` and live in `/nix/store`, on the
  root volume, because `/home` is nearly full. Any host that builds this config
  downloads them.
