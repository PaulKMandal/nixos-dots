# Local AI chat and images

| | `ai-chat` | `private-ai` |
|---|---|---|
| Data | `~/.local/share/local-ai` | `~/Vault/private-ai` |
| Network | yes (web search) | none |
| Runs | background service, http://127.0.0.1:8081 | until its window is closed |

`private-ai` needs the vault (`vault-mount`) and runs Open WebUI, the models and its own
browser in a bubblewrap sandbox. The rest of the disk is read-only to it, `/tmp` is in
memory, and Docker, D-Bus and the journal are hidden. Not covered: the clipboard,
screenshots, and swap (which is on the encrypted system disk).

- The Image button uses Z-Image Turbo to generate and FLUX.2 klein to edit.
- `sensenova-draw`, `-edit`, `-ask` and `-tutorial` are one model. Edit and ask use the attached
  image, or the last SenseNova image in the chat. Prompts may end with `--size 768x512 --seed 7`.
- llama-swap starts models on demand and unloads what does not fit; the GB figures are in
  `package.nix`.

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
