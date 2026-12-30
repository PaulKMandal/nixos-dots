# Local AI UI: Open WebUI + llama-swap + stable-diffusion.cpp.
#   ai-chat   normal instance, state in ~/.local/share/local-ai
#   private-ai  same stack plus its own browser, sandboxed: no network, and the
#             only writable place on disk is ~/Vault/private-ai
{ lib, callPackage, fetchurl, writeShellApplication, writeText, runCommand, open-webui
, stable-diffusion-cpp-vulkan, chromium, bubblewrap, util-linux, coreutils, curl
, procps, bash, xdg-utils, gtk3, libnotify, python3, diffutils
, runModel ? "/home/nix/Documents/Research/Qwen4/run-model.sh"
  # Unpacked sensenova-u16:rocm container, its kernel cache, weights, and u16.py.
, senseRoot ? "/var/tmp/qwen4/sensenova"
, senseModels ? "/var/tmp/qwen4/models/sensenova-u16"
  # LoRAs: one folder per model family.
, loraDir ? "/var/tmp/qwen4/models/loras"
, senseRepo ? "/home/nix/Documents/Research/SenseNova-U1.6-ROCm"
}:
let
  img = callPackage ../image-gen/models.nix { };
  dashboard = callPackage ../image-gen/dashboard.nix { };
  # Abliterated copy of the Qwen3-4B text encoder that both image models use.
  qwen3-abl = fetchurl {
    url = "https://huggingface.co/BennyDaBall/Qwen3-4b-Z-Image-Turbo-AbliteratedV1/resolve/f3b6fc678771ca5a983c9dd4d5946f666c14c467/Z-Image-AbliteratedV1.Q8_0.gguf";
    sha256 = "6272f0f8db9e91f5ed748c51da27f646ae2d2cb2a28460a38294192288f85298";
  };
  pythonWithPillow = python3.withPackages (p: [ p.pillow ]);
  # sd-server only opens LoRAs that are really in its folder, so copy the ones for styles and presets there.
  addStyleLoras = lib.concatStrings (lib.concatMap (kind: lib.concatLists (lib.mapAttrsToList (folder: lib.mapAttrsToList (name: file: ''
    to=${loraDir}/${folder}/${kind}-${name}.safetensors
    if ! cmp -s ${file} "$to"; then
      { mkdir -p "''${to%/*}" && cp --no-preserve=mode ${file} "$to.part" && mv "$to.part" "$to"; } || echo "could not add $to" >&2
    fi
  '')) img."${kind}Loras")) [ "style" "ready" ]);
  comfyui = callPackage ./comfyui { inherit senseRoot; models = dashboard.webuiModels; };
  servers = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./image_server.py ./image_agent.py ./chat_settings.py ./sensenova_server.py ./dashboard_server.py ./make_config.py ./names.py ];
  };
  styles = ../image-gen/styles.json;
  sd = "${stable-diffusion-cpp-vulkan}/bin/sd-server --output-dir @DATA@/images --dgl-dir @DATA@/dgl --cfg-scale 1.0";
  chat = name: gb: {
    cmd = "${coreutils}/bin/env PORT=\${PORT} CTX=32768 ${bash}/bin/bash ${runModel} ${name}";
    ttl = 900;
    capacities.gpu_gb = gb;
    metadata.writes_prompts = true; # offered under Enhance in the dashboard
  };
  # GPU memory each needs at 32K context, in GB (measured 2026-12-28, rounded up).
  chatModels = {
    qwen36 = 26; qwen4 = 30; gemma4 = 22; qwen38 = 27; muse = 29;
    qwen36-abl = 27; qwen4-abl = 30; gemma4-abl = 24; orion = 28; qwen38-abl = 23;
  };
  # name: also the prefix of saved files; ending in -edit makes it edit pictures.
  image = name: size: gb: args: {
    cmd = "${coreutils}/bin/env PORT=\${PORT} U16_OUT=@DATA@/images STYLES=${styles} ${pythonWithPillow}/bin/python3 -B ${servers}/image_server.py ${name} ${size} ${sd} ${args}";
    ttl = 300;
    capacities.gpu_gb = gb;
  };
  # A model that always uses these LoRAs, "name:strength ...", unless the user says otherwise.
  preset = loras: model: model // { cmd = lib.replaceStrings [ " U16_OUT=" ] [ " 'PRESET=${loras}' U16_OUT=" ] model.cmd; };
  chroma = model: "--lora-model-dir @LORAS@/chroma --diffusion-model ${model} --t5xxl ${img.t5xxl} --vae ${img.z-image-vae} --model-args chroma_use_dit_mask=false";
  zImage = "--lora-model-dir @LORAS@/z-image --diffusion-model ${img.z-image-turbo} --vae ${img.z-image-vae} --steps 8";
  fluxKlein = "--lora-model-dir @LORAS@/flux-klein --diffusion-model ${img.flux2-klein} --vae ${img.flux2-vae} --steps 4 --sampling-method euler";
  fluxKlein9b = "--lora-model-dir @LORAS@/flux-klein-9b --diffusion-model ${img.flux2-klein-9b} --llm ${img.qwen3-8b} --vae ${img.flux2-vae} --steps 4 --sampling-method euler --max-vram 20";
  qwenTurbo = model: "--diffusion-model ${model} --lora-model-dir @LORAS@/qwen-image-2.1 --vae ${img.qwen-image-vae} --steps 8 --sampling-method euler --sigmas qwen-image-2.1-turbo --max-vram 20";
  qwen2511 = model: encoder: "--lora-model-dir @LORAS@/qwen-image-edit --diffusion-model ${model} --llm ${encoder} --llm_vision ${img.qwen25-vl-eyes} --vae ${img.qwen-2511-vae} --model-args qwen_image_zero_cond_t=true --steps 4 --sampling-method euler --flow-shift 3 --max-vram 20";

  # Runs the unpacked ROCm container without Docker.
  sensenova = writeShellApplication {
    name = "sensenova-server";
    runtimeInputs = [ bubblewrap coreutils ];
    text = ''
      # sensenova-server DATA LORAS (PORT comes from the environment)
      # Local time as a fixed offset (POSIX signs are reversed), for file names.
      tz() { local z; z=$(date +%z); case $z in -*) echo "LOC+''${z:1:2}:''${z:3:2}" ;; *) echo "LOC-''${z:1:2}:''${z:3:2}" ;; esac; }
      exec bwrap --ro-bind ${senseRoot}/rootfs / --ro-bind /proc /proc --ro-bind /sys /sys \
        --dev /dev --dev-bind /dev/kfd /dev/kfd --dev-bind /dev/dri /dev/dri --tmpfs /tmp \
        --bind "$1/sensenova-cache" /cache --bind "$1/images" /images \
        --ro-bind-try "$2/sensenova" /tmp/loras --ro-bind ${senseModels} /models --ro-bind ${senseRepo} /app --ro-bind ${./sensenova_server.py} /server.py \
        --ro-bind ${styles} /tmp/styles.json \
        --die-with-parent --clearenv --setenv STYLES /tmp/styles.json --setenv PORT "$PORT" --setenv HOME /cache --setenv LANG C.UTF-8 --setenv TZ "$(tz)" \
        --setenv PATH /usr/local/bin:/usr/bin:/bin --setenv LD_LIBRARY_PATH /opt/rocm/lib \
        --setenv PYTHONPATH /opt/SenseNova-U1/src --setenv HF_HUB_OFFLINE 1 --setenv PYTHONDONTWRITEBYTECODE 1 \
        --chdir /tmp python /server.py
    '';
  };

  # The image web UI (../image-gen), reached through llama-swap at /upstream/image-dashboard/
  # so that it shares the GPU limit below. Loads a model when a picture is made.
  imageDashboard = writeShellApplication {
    name = "image-dashboard";
    runtimeInputs = [ bubblewrap coreutils python3 stable-diffusion-cpp-vulkan ];
    text = ''
      # image-dashboard DATA LORAS (PORT comes from the environment)
      state=$1/dashboard
      mkdir -p "$state/models" "$1/models"
      cd "$state"
      # The vault's own models appear as my/... in the file lists, each with a recipe from make_config.py.
      own=()
      for r in "$state"/recipes/*.json; do
        if [ -f "$r" ]; then own+=(--ro-bind "$r" "$state/models/recipes/''${r##*/}"); fi
      done
      exec bwrap --dev-bind / / --tmpfs "$state/models" ${dashboard.bindModels} \
        "''${own[@]}" \
        --ro-bind "$1/models" "$state/models/diffusion_models/my" --die-with-parent \
        python3 -B ${servers}/dashboard_server.py "$1/images" sd-server --serve-html-path ${dashboard.webui}/index.html \
        --model-dir "$state/models" --lora-model-dir "$2" --dgl-dir "$1/dgl" --output-dir "$1/images" \
        --weight-residency-ttl 300 --max-vram 20 --tensor-type-rules '^model\.=q8_0'
      # 8-bit because fp8 files would unpack to 16-bit and be several times slower. --max-vram drops the previous model after switching
    '';
  };

  # JSON is valid YAML. @DATA@ is filled in at start.
  swapConfig = writeText "llama-swap.json" (builtins.toJSON {
    healthCheckTimeout = 300;
    startPort = 10001;
    captureBuffer = 0; # never keep prompts or replies for debugging
    logToStdout = "proxy";
    includeAliasesInList = true;
    sendLoadingState = true; # shown as a status line, see llama-swap.nix
    models = lib.mapAttrs chat chatModels // {
      # For Enhance in the dashboard and for image-agent: gemma4-abl with a small context, so that it
      # fits next to an image model, and with more tokens per picture, so that it sees more.
      prompt-writer = {
        cmd = "${coreutils}/bin/env PORT=\${PORT} CTX=16384 ${bash}/bin/bash ${runModel} gemma4-abl -np 1 --image-min-tokens 1120 --image-max-tokens 1120";
        ttl = 600;
        unlisted = true;
        capacities.gpu_gb = 22;
      };
      # Makes and edits pictures with the models below and checks the results. Uses no GPU itself.
      image-agent = {
        cmd = "${coreutils}/bin/env PORT=\${PORT} U16_OUT=@DATA@/images STYLES=${styles} ENHANCE=${../image-gen/webui/enhance.json} ${pythonWithPillow}/bin/python3 -B ${servers}/image_agent.py @DATA@/agent.json";
        ttl = 0;
        capacities.gpu_gb = 0;
      };
      z-image = image "z-image" "1024x1024" 14 "--llm ${img.qwen3} ${zImage}";
      z-image-abl = image "z-image-abl" "1024x1024" 14 "--llm ${qwen3-abl} ${zImage}";
      flux-klein = image "flux-klein-edit" "1024x1024" 14 "--llm ${img.qwen3} ${fluxKlein}";
      flux-klein-abl = image "flux-klein-abl-edit" "1024x1024" 14 "--llm ${qwen3-abl} ${fluxKlein}";
      flux-klein-9b = image "flux-klein-9b-edit" "1024x1024" 21 fluxKlein9b;
      qwen-edit = image "qwen-edit" "1024x1024" 21 "${qwenTurbo img.qwen-image} --llm ${img.qwen3-vl} --llm_vision ${img.qwen3-vl-eyes}";
      qwen-edit-abl = image "qwen-abl-edit" "1024x1024" 21 "${qwenTurbo img.qwen-image} --llm ${img.qwen3-vl-abl} --llm_vision ${img.qwen3-vl-abl-eyes}";
      qwen-omni = image "qwen-omni-edit" "1024x1024" 21 "${qwenTurbo img.qwen-image-omni} --llm ${img.qwen3-vl-abl} --llm_vision ${img.qwen3-vl-abl-eyes}";
      # The same with the LoRA apart, so that its strength can be changed.
      qwen-omni-lora = preset "ready-omni:0.5" (image "qwen-omni-lora-edit" "1024x1024" 21 "${qwenTurbo img.qwen-image} --llm ${img.qwen3-vl-abl} --llm_vision ${img.qwen3-vl-abl-eyes}");
      qwen-2511 = image "qwen-2511-edit" "1024x1024" 21 (qwen2511 img.qwen-2511 img.qwen25-vl);
      qwen-2511-abl = image "qwen-2511-abl-edit" "1024x1024" 21 (qwen2511 img.qwen-2511 img.qwen25-vl-abl);
      qwen-2511-custom = image "qwen-2511-custom-edit" "1024x1024" 21 (qwen2511 img.qwen-2511-custom img.qwen25-vl-abl);
      chroma = image "chroma" "768x768" 20 "${chroma img.chroma-flash} --steps 8 --sampling-method heun --scheduler smoothstep" // { aliases = [ "chroma-remix" ]; };
      chroma-hd = image "chroma-hd" "768x768" 20 "${chroma img.chroma-hd} --steps 20 --sampling-method euler --cfg-scale 3.0 --negative-prompt 'low quality, ugly, unfinished, out of focus, deformed, disfigured, blurry'";
      sensenova-chat = {
        cmd = "${coreutils}/bin/env PORT=\${PORT} ${sensenova}/bin/sensenova-server @DATA@ @LORAS@";
        ttl = 300;
        aliases = [ "sensenova-chat-abl" "sensenova-draw" "sensenova-edit" "sensenova-ask" "sensenova-tutorial" ];
        capacities.gpu_gb = 42;
      };
      # llama-swap knows this id: at /comfyui/ an open tab does not count as use.
      comfyui_auto = {
        cmd = "${coreutils}/bin/env PORT=\${PORT} ${comfyui}/bin/comfyui-server @DATA@ @LORAS@";
        checkEndpoint = "/api/system_stats";
        ttl = 1800; # comfyui/hold_gpu keeps it busy while drawing
        unlisted = true; # not a chat model
        capacities.gpu_gb = 42;
      };
      image-dashboard = {
        cmd = "${coreutils}/bin/env PORT=\${PORT} ${imageDashboard}/bin/image-dashboard @DATA@ @LORAS@";
        checkEndpoint = "/sdcpp/v1/capabilities";
        ttl = 0; # stays up when idle; sd-server frees the weights itself after 5 minutes
        unlisted = true; # not a chat model
        capacities.gpu_gb = 21;
      };
    };
    # The GPU can address about 47 GB. A chat model and an image model fit
    # together; SenseNova needs the GPU to itself, so the others unload first.
    routing.router = { use = "capacity"; settings.capacity.pools.gpu_gb = 44; };
  });

  # Open WebUI spends half its start importing these. They only serve its built-in document
  # search and voice models, which private-ai does not use, so make the imports fail.
  leftOut = runCommand "left-out" { } ''
    mkdir $out
    for m in sentence_transformers torch transformers nltk; do
      echo "raise ImportError('left out of private-ai, see package.nix')" > $out/$m.py
    done
  '';

  stack = writeShellApplication {
    name = "local-ai-stack";
    runtimeInputs = [ open-webui (callPackage ./llama-swap.nix { }) coreutils curl procps python3 ];
    text = ''
      # local-ai-stack DATA PORT SWAP_PORT [command]   With a command (private-ai's browser),
      # everything stops when it ends; it starts at once and the chat follows seconds later.
      data=$1 port=$2 swap=$3; shift 3
      umask 077
      mkdir -p "$data"/{webui,static,images,dgl,logs,home}
      # Start from the compiled GPU kernels so the first SenseNova image is not slow.
      [ -d "$data/sensenova-cache" ] || cp -r --no-preserve=mode ${senseRoot}/cache "$data/sensenova-cache"
      [ -s "$data/secret" ] || head -c 32 /dev/urandom | base64 > "$data/secret"
      # The sandbox combines the vault's LoRAs with the shared ones in /tmp/loras.
      loras=${loraDir}
      if [ -d /tmp/loras/z-image/vault ]; then loras=/tmp/loras; fi
      python3 -I ${servers}/make_config.py ${swapConfig} "$data" "$loras" ${dashboard.recipes} > "$data/llama-swap.json"
      trap 'kill $(jobs -p) 2>/dev/null; wait' EXIT

      NAMES="$data/names.json" LOAD_TIMES="$data/load-times.jsonl" SWAP_URL="http://127.0.0.1:$swap" llama-swap -config "$data/llama-swap.json" -listen "127.0.0.1:$swap" > "$data/logs/llama-swap.log" 2>&1 &

      api=http://127.0.0.1:$swap/v1
      WEBUI_SECRET_KEY=$(cat "$data/secret")
      export WEBUI_SECRET_KEY DATA_DIR="$data/webui" STATIC_DIR="$data/static"
      export WEBUI_AUTH=False CORS_ALLOW_ORIGIN="http://127.0.0.1:$port"
      export OFFLINE_MODE=True HF_HUB_OFFLINE=1 DO_NOT_TRACK=true SCARF_NO_ANALYTICS=true ANONYMIZED_TELEMETRY=False ENABLE_OTEL=False
      export ENABLE_CHAT_RESPONSE_BASE64_IMAGE_URL_CONVERSION=True # image-agent puts pictures between its words
      web=http://127.0.0.1:$swap
      WEBUI_BANNERS=$(printf '[{"id":"links","type":"info","title":"","dismissible":false,"timestamp":0,"content":"%s"}]' \
        "[Image dashboard]($web/upstream/image-dashboard/) (make, edit and restyle pictures) · [ComfyUI]($web/comfyui/) · [Model load times]($web/load-times) · [Model names]($web/names) · [Unload models]($web/unload)")
      export WEBUI_BANNERS
      export ENABLE_COMMUNITY_SHARING=False ENABLE_OLLAMA_API=False
      export OPENAI_API_BASE_URL=$api OPENAI_API_KEY=local DEFAULT_MODELS=qwen36
      export RAG_EMBEDDING_ENGINE=openai BYPASS_EMBEDDING_AND_RETRIEVAL=True # attach files whole; no embedding model needed
      export ENABLE_IMAGE_GENERATION=True IMAGE_GENERATION_ENGINE=openai IMAGE_GENERATION_MODEL=z-image
      export IMAGE_SIZE=1024x1024 IMAGES_OPENAI_API_BASE_URL=$api IMAGES_OPENAI_API_KEY=local
      export ENABLE_IMAGE_EDIT=True IMAGE_EDIT_ENGINE=openai IMAGE_EDIT_MODEL=qwen-2511-abl
      export IMAGES_EDIT_OPENAI_API_BASE_URL=$api IMAGES_EDIT_OPENAI_API_KEY=local
      python3 -I ${servers}/chat_settings.py "$data/webui/webui.db" "$data/webui/last-defaults.json" || echo "local-ai: could not update the chat's settings" >&2
      ui="" need=2
      if [ $# -gt 0 ]; then
        PYTHONPATH=${leftOut} open-webui serve --host 127.0.0.1 --port "$port" > "$data/logs/open-webui.log" 2>&1 &
        for _ in $(seq 50); do curl -fs "$web/health" > /dev/null && break; sleep 0.1; done
        "$@" & ui=$! need=3
      else
        open-webui serve --host 127.0.0.1 --port "$port" > "$data/logs/open-webui.log" 2>&1 &
      fi

      for i in $(seq 180); do
        curl -fs "http://127.0.0.1:$port/health" > /dev/null && break
        if [ -n "$ui" ] && ! kill -0 "$ui" 2> /dev/null; then break; fi # window already closed
        if [ "$(jobs -rp | wc -l)" -lt "$need" ] || [ "$i" = 180 ]; then
          echo "local-ai: failed to start, see $data/logs" >&2; exit 1
        fi
        sleep 1
      done
      if [ -n "$ui" ]; then wait "$ui"; else
        echo "Ready: http://127.0.0.1:$port (Ctrl+C to stop)"; wait -n
      fi
    '';
  };

  # Runs in the background as a systemd user service (see home.nix).
  ai-chat-server = writeShellApplication {
    name = "ai-chat-server";
    runtimeInputs = [ stack coreutils diffutils ];
    text = ''
      export ENABLE_WEB_SEARCH=True WEB_SEARCH_ENGINE=duckduckgo
      ${addStyleLoras}
      exec local-ai-stack "$HOME/.local/share/local-ai" 8081 9292
    '';
  };
  ai-chat = writeShellApplication {
    name = "ai-chat";
    runtimeInputs = [ curl xdg-utils gtk3 ];
    text = ''
      systemctl --user start ai-chat
      for _ in $(seq 90); do curl -fs http://127.0.0.1:8081/health > /dev/null && break; sleep 1; done
      # All tabs in one call, so that the browser opens them together in one window; xdg-open takes only one.
      pages=(http://127.0.0.1:8081/ http://127.0.0.1:9292/upstream/image-dashboard/ http://127.0.0.1:9292/load-times)
      browser=$(xdg-settings get default-web-browser || true)
      if [ -z "$browser" ] || ! gtk-launch "$browser" "''${pages[@]}"; then xdg-open "''${pages[0]}"; fi
    '';
  };

  # Runs a command line with DIR as the only persistent writable path.
  sandbox = writeShellApplication {
    name = "local-ai-sandbox";
    runtimeInputs = [ bubblewrap coreutils ];
    text = ''
      # local-ai-sandbox DIR COMMAND...
      dir=$(realpath "$1"); shift
      run=/run/user/$(id -u)
      mkdir -p "$dir/home" "$dir/downloads"
      ulimit -c 0 # no core dumps on the unencrypted-by-vault disk
      args=(
        --ro-bind / / --dev-bind /dev /dev --tmpfs /dev/shm --proc /proc
        --tmpfs /tmp --tmpfs /var/tmp
        # /run is hidden: docker, D-Bus and the journal would be ways out.
        --tmpfs /run --ro-bind /run/current-system /run/current-system
        --ro-bind /run/opengl-driver /run/opengl-driver
        --bind "$dir" "$dir"
        --unshare-net --unshare-pid --unshare-ipc --die-with-parent --new-session
        --clearenv --setenv PATH /run/current-system/sw/bin --setenv HOME "$dir/home"
        --setenv TMPDIR /tmp --setenv LANG "''${LANG:-C.UTF-8}" --setenv XDG_RUNTIME_DIR "$run"
        --setenv XDG_DOWNLOAD_DIR "$dir/downloads" --chdir "$dir"
      )
      # Weights and the SenseNova runtime live in /var/tmp; keep them readable.
      for p in /var/tmp/qwen4/models ${senseRoot}; do
        if [ -d "$p" ]; then args+=(--ro-bind "$p" "$p"); fi
      done
      for d in "$dir"/loras/*/; do
        d=$(basename "$d"); mkdir -p "$dir/loras/$d"
        args+=(--ro-bind "$dir/loras/$d" "/tmp/loras/$d/vault" --ro-bind-try "${loraDir}/$d" "/tmp/loras/$d/shared")
      done
      if [ -S "$run/''${WAYLAND_DISPLAY:-}" ]; then
        args+=(--ro-bind "$run/$WAYLAND_DISPLAY" "$run/$WAYLAND_DISPLAY" --setenv WAYLAND_DISPLAY "$WAYLAND_DISPLAY")
      fi
      exec bwrap "''${args[@]}" "$@"
    '';
  };

  private-ai = writeShellApplication {
    name = "private-ai";
    runtimeInputs = [ sandbox stack chromium util-linux coreutils diffutils curl libnotify ];
    text = ''
      # Started from the menu there is no terminal, so also notify.
      say() { echo "private-ai: $1" >&2; notify-send -a "Private AI" "Private AI" "$1" || true; }
      vault=$HOME/Vault data=$HOME/Vault/private-ai
      src=$(findmnt -rn -o SOURCE --mountpoint "$vault" || true)
      case $src in
        /dev/mapper/vault|/dev/mapper/vault\[*) ;;
        *) say "The vault is not mounted. Run vault-mount first."; exit 1 ;;
      esac
      ${addStyleLoras}
      umask 077
      mkdir -p "$data"/{loras/{z-image,flux-klein,flux-klein-9b,qwen-image-2.1,qwen-image-edit,chroma,sensenova},models/{chat,z-image,flux-klein,flux-klein-9b,qwen-image-2.1,qwen-image-edit,chroma}}
      exec 9> "$data/.lock"
      flock -n 9 || { say "Already running."; exit 1; }
      # Free the GPU if the normal instance has a model loaded.
      curl -fs -m 15 http://127.0.0.1:9292/unload > /dev/null &
      say "Starting. It opens tabs for chat, images and load times. Close the window to stop."
      # The vault is an image file there; if that disk fills up, writes inside the vault fail.
      free=$(df --output=avail -BG "$HOME/Documents" | tail -1 | tr -dc 0-9)
      if [ "$free" -lt 20 ]; then say "/home has only $free GB free. Don't add models to the vault, or it could be damaged."; fi
      mkdir -p "$data/logs"; rc=0
      # Browser GPU work alongside ROCm has hung the 890M, so hide the GPU from the
      # browser. --disable-gpu alone is not enough: it still opens the device.
      local-ai-sandbox "$data" ${stack}/bin/local-ai-stack "$data" 8081 9292 \
        ${bubblewrap}/bin/bwrap --bind / / --dev-bind /dev /dev --tmpfs /dev/dri \
        --ro-bind /dev/null /dev/kfd --die-with-parent -- \
        ${chromium}/bin/chromium --user-data-dir="$data/browser" --ozone-platform=wayland \
        --disable-gpu --no-first-run --no-default-browser-check --password-store=basic \
        file://${./starting.html} http://127.0.0.1:9292/upstream/image-dashboard/ http://127.0.0.1:9292/load-times \
        > "$data/logs/launch.log" 2>&1 || rc=$?
      sync -f "$data"
      if [ "$rc" != 0 ]; then say "Stopped with an error; see $data/logs."; exit "$rc"; fi
      say "Stopped. It is safe to run vault-unmount."
    '';
  };
  lora-add = writeShellApplication {
    name = "lora-add";
    runtimeInputs = [ curl python3 ];
    text = ''exec python3 -I ${./lora_add.py} "$@"'';
  };
in { inherit comfyui lora-add ai-chat ai-chat-server private-ai stack sandbox; }
