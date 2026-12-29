{ pkgs, lib, config, ... }:
let
  # Vulkan build from nixpkgs-claude (see flake.nix); the iGPU runs it through RADV.
  sd = pkgs.stable-diffusion-cpp-vulkan;
  models = pkgs.callPackage ./models.nix { };
  webui = pkgs.callPackage ./webui.nix { };
  outDir = "${config.xdg.userDirs.pictures}/generated";

  # Layout that sd-server's model picker expects. It rejects symlinks that leave
  # the model directory, so sd-webui bind-mounts the files instead of linking them.
  webuiModels = {
    "diffusion_models/z_image_turbo-Q8_0.gguf" = models.z-image-turbo;
    "diffusion_models/flux-2-klein-4b-Q8_0.gguf" = models.flux2-klein;
    "diffusion_models/Chroma1-HD-Flash-Q8_0.gguf" = models.chroma-flash;
    "diffusion_models/Chroma1-HD-Q8_0.gguf" = models.chroma-hd;
    "text_encoders/t5-v1_1-xxl-encoder-Q8_0.gguf" = models.t5xxl;
    "text_encoders/Qwen3-4B-Q8_0.gguf" = models.qwen3;
    "vae/z-image-ae.safetensors" = models.z-image-vae;
    "vae/flux2-vae.safetensors" = models.flux2-vae;
  } // lib.mapAttrs' (id: r: lib.nameValuePair "recipes/${id}.json" (recipeFile id r)) recipes;

  # Web UI recipes with their files filled in, so one pick is enough. Numbered
  # to be listed first. Not the built-in ids: the browser remembers file choices per id, even empty ones.
  recipeFile = id: r: pkgs.writeText "${id}.json" (builtins.toJSON {
    schema_version = 1;
    inherit id;
    inherit (r) name description defaults;
    size_multiple = 16;
    slots = map (slot: { id = slot; required = true; }) (lib.attrNames r.models);
    models = r.models;
    context = lib.optionalAttrs (r ? model_args) { inherit (r) model_args; };
    features = r.features or [ ];
  });
  chromaRecipe = file: {
    models = {
      diffusion_model = "diffusion_models/${file}";
      t5xxl = "text_encoders/t5-v1_1-xxl-encoder-Q8_0.gguf";
      vae = "vae/z-image-ae.safetensors";
    };
    model_args = "chroma_use_dit_mask=false";
  };
  recipes = {
    "01-z-image" = {
      name = "Ready: Z-Image Turbo";
      description = "Fast, good at text. LoRAs: z-image/";
      models = {
        diffusion_model = "diffusion_models/z_image_turbo-Q8_0.gguf";
        llm = "text_encoders/Qwen3-4B-Q8_0.gguf";
        vae = "vae/z-image-ae.safetensors";
      };
      defaults = { sampling_method = "euler"; cfg_scale = 1; steps = 8; width = 1024; height = 1024; };
    };
    "02-flux-klein-edit" = {
      name = "Ready: FLUX.2 klein (edit pictures)";
      description = "Add the picture as a reference image and type the change. LoRAs: flux-klein/";
      models = {
        diffusion_model = "diffusion_models/flux-2-klein-4b-Q8_0.gguf";
        llm = "text_encoders/Qwen3-4B-Q8_0.gguf";
        vae = "vae/flux2-vae.safetensors";
      };
      defaults = { sampling_method = "euler"; cfg_scale = 1; steps = 4; width = 1024; height = 1024; };
      features = [ "ref_images" ];
    };
    "03-chroma" = chromaRecipe "Chroma1-HD-Flash-Q8_0.gguf" // {
      name = "Ready: Chroma1 Flash";
      description = "Uncensored, the faster Chroma. LoRAs: chroma/";
      defaults = { sampling_method = "heun"; scheduler = "smoothstep"; cfg_scale = 1; steps = 8; width = 768; height = 768; };
    };
    "04-chroma-hd" = chromaRecipe "Chroma1-HD-Q8_0.gguf" // {
      name = "Ready: Chroma1 HD";
      description = "Uncensored, slow, uses the negative prompt. LoRAs: chroma/";
      defaults = { sampling_method = "euler"; cfg_scale = 3; steps = 20; width = 768; height = 768; };
    };
  };
  bindModels = lib.concatStringsSep " " (
    lib.mapAttrsToList (name: file: ''--ro-bind ${file} "$state/models/${name}"'') webuiModels
  );

  # One subfolder per base model; ../local-ai creates and shares it, and links ~/LoRAs
  # here. sd-server skips links that leave its folder, so use the real path.
  loraDir = "/var/tmp/qwen4/models/loras";
  sd-draw = "${pkgs.python3}/bin/python3 -I ${./sd_draw.py}";

  imagine = pkgs.writeShellApplication {
    name = "imagine";
    runtimeInputs = [ sd pkgs.coreutils ];
    text = ''
      usage() {
        echo "usage: imagine [--model z-image|chroma|chroma-hd] PROMPT [sd-cli options, e.g. -W 1280 -H 720 -s 7 -o out.png]" >&2
        echo "       imagine [--model NAME] --loras   (then put <lora:NAME:0.8> in the prompt)" >&2
        exit 2
      }
      # Take --model from anywhere; sd-cli has an unrelated option of that name.
      model=z-image; args=()
      while [ $# -gt 0 ]; do
        case "$1" in
          --model) [ $# -gt 1 ] || usage; model="$2"; shift 2 ;;
          --model=*) model="''${1#*=}"; shift ;;
          *) args+=("$1"); shift ;;
        esac
      done
      set -- "''${args[@]}"
      chroma=(--t5xxl ${models.t5xxl} --vae ${models.z-image-vae}
        --model-args chroma_use_dit_mask=false -W 768 -H 768)
      case "$model" in
        z-image)
          loras=z-image
          preset=(--diffusion-model ${models.z-image-turbo} --llm ${models.qwen3} --vae ${models.z-image-vae}
            --cfg-scale 1.0 --steps 8 -W 1024 -H 1024) ;;
        chroma)
          loras=chroma
          preset=(--diffusion-model ${models.chroma-flash} "''${chroma[@]}"
            --cfg-scale 1.0 --steps 8 --sampling-method heun --scheduler smoothstep) ;;
        chroma-hd)
          loras=chroma
          preset=(--diffusion-model ${models.chroma-hd} "''${chroma[@]}"
            --cfg-scale 3.0 --steps 20 --sampling-method euler
            --negative-prompt 'low quality, ugly, unfinished, out of focus, deformed, disfigured, blurry') ;;
        *) echo "imagine: unknown model '$model'" >&2; usage ;;
      esac
      if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then usage; fi
      if [ "$1" = "--loras" ]; then exec ${sd-draw} "${loraDir}/$loras" --loras; fi
      prompt="$1"; shift
      mkdir -p ${lib.escapeShellArg outDir}
      out=${lib.escapeShellArg outDir}/"$(date +%Y%m%d-%H%M%S).png"
      # Later options win, so anything in "$@" overrides the preset.
      ${sd-draw} "${loraDir}/$loras" "$prompt" "''${preset[@]}" -s -1 -o "$out" "$@"
    '';
  };

  image-edit = pkgs.writeShellApplication {
    name = "image-edit";
    runtimeInputs = [ sd pkgs.coreutils pkgs.gawk pkgs.imagemagick ];
    text = ''
      if [ "''${1:-}" = "--loras" ]; then exec ${sd-draw} ${loraDir}/flux-klein --loras; fi
      if [ $# -lt 2 ]; then
        echo "usage: image-edit IMAGE INSTRUCTION [sd-cli options, e.g. -r second.png -s 7 -o out.png]" >&2
        echo "       image-edit --loras   (then put <lora:NAME:0.8> in the instruction)" >&2
        exit 2
      fi
      input="$1"; prompt="$2"; shift 2
      if [ ! -f "$input" ]; then
        echo "image-edit: no such file: $input" >&2
        exit 1
      fi

      # Normalise format and EXIF rotation; the original is never modified.
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT
      magick "''${input}[0]" -auto-orient -resize '1024x1024>' "$tmp/ref.png"

      # Keep the aspect ratio, at about 1 megapixel or less, in multiples of 16.
      read -r width height < <(magick identify -format '%w %h\n' "$tmp/ref.png" | awk '{
        s = 1024 / ($1 > $2 ? $1 : $2)
        w = int($1 * s / 16 + 0.5) * 16; h = int($2 * s / 16 + 0.5) * 16
        print (w < 256 ? 256 : w), (h < 256 ? 256 : h)
      }')

      mkdir -p ${lib.escapeShellArg outDir}
      out=${lib.escapeShellArg outDir}/"$(date +%Y%m%d-%H%M%S)-edit.png"
      ${sd-draw} ${loraDir}/flux-klein "$prompt" \
        --diffusion-model ${models.flux2-klein} \
        --llm ${models.qwen3} \
        --vae ${models.flux2-vae} \
        --cfg-scale 1.0 --steps 4 --sampling-method euler \
        -W "$width" -H "$height" -s -1 \
        -r "$tmp/ref.png" -o "$out" "$@"
    '';
  };

  sd-webui = pkgs.writeShellApplication {
    name = "sd-webui";
    runtimeInputs = [ sd pkgs.coreutils pkgs.bubblewrap ];
    text = ''
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/sd-webui"
      mkdir -p "$state/dgl" "$state/models" ${lib.escapeShellArg outDir}
      cd "$state"
      echo "Web UI: http://127.0.0.1:8368/ (Ctrl+C to stop)" >&2
      # Localhost only. Models are unloaded after 5 idle minutes.
      exec bwrap --dev-bind / / --tmpfs "$state/models" ${bindModels} \
        --die-with-parent sd-server --listen-ip 127.0.0.1 --listen-port 8368 \
        --serve-html-path ${webui}/index.html \
        --model-dir "$state/models" --lora-model-dir ${loraDir} --dgl-dir "$state/dgl" \
        --output-dir ${lib.escapeShellArg outDir} \
        --weight-residency-ttl 300 "$@"
    '';
  };
in
{
  home.packages = [ sd imagine image-edit sd-webui ];
}
