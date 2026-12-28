# Local AI UI: Open WebUI + llama-swap + stable-diffusion.cpp.
#   ai-chat   normal instance, state in ~/.local/share/local-ai
#   private-ai  same stack plus its own browser, sandboxed: no network, and the
#             only writable place on disk is ~/Vault/private-ai
{ lib, callPackage, writeShellApplication, writeText, open-webui, llama-swap
, stable-diffusion-cpp-vulkan, chromium, bubblewrap, util-linux, coreutils, curl
, gnused, procps, bash, xdg-utils, libnotify
, runModel ? "/home/nix/Documents/Research/Qwen4/run-model.sh"
  # Unpacked sensenova-u16:rocm container, its kernel cache, weights, and u16.py.
, senseRoot ? "/var/tmp/qwen4/sensenova"
, senseModels ? "/var/tmp/qwen4/models/sensenova-u16"
, senseRepo ? "/home/nix/Documents/Research/SenseNova-U1.6-ROCm"
}:
let
  img = callPackage ../image-gen/models.nix { };
  sd = "${stable-diffusion-cpp-vulkan}/bin/sd-server --listen-ip 127.0.0.1 --listen-port \${PORT}"
    + " --output-dir @DATA@/images --dgl-dir @DATA@/dgl --cfg-scale 1.0 --llm ${img.qwen3}";
  chat = name: gb: {
    cmd = "${coreutils}/bin/env PORT=\${PORT} CTX=32768 ${bash}/bin/bash ${runModel} ${name}";
    ttl = 900;
    capacities.gpu_gb = gb;
  };
  # GPU memory each needs at 32K context, in GB (measured 2026-12-28, rounded up).
  chatModels = {
    qwen36 = 26; qwen4 = 30; gemma4 = 22; qwen38 = 27; muse = 29;
    qwen36-abl = 27; qwen4-abl = 30; gemma4-abl = 24; qwen38-abl = 23;
  };
  image = args: {
    cmd = "${sd} ${args}"; checkEndpoint = "/v1/models"; ttl = 300; unlisted = true;
    capacities.gpu_gb = 14;
  };

  # Runs the unpacked ROCm container without Docker.
  sensenova = writeShellApplication {
    name = "sensenova-server";
    runtimeInputs = [ bubblewrap coreutils ];
    text = ''
      # sensenova-server DATA (PORT comes from the environment)
      # Local time as a fixed offset (POSIX signs are reversed), for file names.
      tz() { local z; z=$(date +%z); case $z in -*) echo "LOC+''${z:1:2}:''${z:3:2}" ;; *) echo "LOC-''${z:1:2}:''${z:3:2}" ;; esac; }
      exec bwrap --ro-bind ${senseRoot}/rootfs / --ro-bind /proc /proc --ro-bind /sys /sys \
        --dev /dev --dev-bind /dev/kfd /dev/kfd --dev-bind /dev/dri /dev/dri --tmpfs /tmp \
        --bind "$1/sensenova-cache" /cache --bind "$1/images" /images \
        --ro-bind ${senseModels} /models --ro-bind ${senseRepo} /app --ro-bind ${./sensenova_server.py} /server.py \
        --die-with-parent --clearenv --setenv PORT "$PORT" --setenv HOME /cache --setenv LANG C.UTF-8 --setenv TZ "$(tz)" \
        --setenv PATH /usr/local/bin:/usr/bin:/bin --setenv LD_LIBRARY_PATH /opt/rocm/lib \
        --setenv PYTHONPATH /opt/SenseNova-U1/src --setenv HF_HUB_OFFLINE 1 --setenv PYTHONDONTWRITEBYTECODE 1 \
        --chdir /tmp python /server.py
    '';
  };

  # JSON is valid YAML. @DATA@ is filled in at start.
  swapConfig = writeText "llama-swap.json" (builtins.toJSON {
    healthCheckTimeout = 300;
    startPort = 10001;
    captureBuffer = 0; # never keep prompts or replies for debugging
    logToStdout = "proxy";
    includeAliasesInList = true;
    models = lib.mapAttrs chat chatModels // {
      z-image = image "--diffusion-model ${img.z-image-turbo} --vae ${img.z-image-vae} --steps 8";
      flux-klein = image "--diffusion-model ${img.flux2-klein} --vae ${img.flux2-vae} --steps 4 --sampling-method euler";
      sensenova-draw = {
        cmd = "${coreutils}/bin/env PORT=\${PORT} ${sensenova}/bin/sensenova-server @DATA@";
        ttl = 300;
        aliases = [ "sensenova-edit" "sensenova-ask" "sensenova-tutorial" ];
        capacities.gpu_gb = 40;
      };
    };
    # The GPU can address about 47 GB. A chat model and an image model fit
    # together; SenseNova needs the GPU to itself, so the others unload first.
    routing.router = { use = "capacity"; settings.capacity.pools.gpu_gb = 44; };
  });

  stack = writeShellApplication {
    name = "local-ai-stack";
    runtimeInputs = [ open-webui llama-swap coreutils curl gnused procps ];
    text = ''
      # local-ai-stack DATA PORT SWAP_PORT [command to run once ready]
      data=$1 port=$2 swap=$3; shift 3
      umask 077
      mkdir -p "$data"/{webui,static,images,dgl,logs,home}
      # Start from the compiled GPU kernels so the first SenseNova image is not slow.
      [ -d "$data/sensenova-cache" ] || cp -r --no-preserve=mode ${senseRoot}/cache "$data/sensenova-cache"
      [ -s "$data/secret" ] || head -c 32 /dev/urandom | base64 > "$data/secret"
      sed "s#@DATA@#$data#g" ${swapConfig} > "$data/llama-swap.json"
      trap 'kill $(jobs -p) 2>/dev/null; wait' EXIT

      llama-swap -config "$data/llama-swap.json" -listen "127.0.0.1:$swap" > "$data/logs/llama-swap.log" 2>&1 &

      api=http://127.0.0.1:$swap/v1
      WEBUI_SECRET_KEY=$(cat "$data/secret")
      export WEBUI_SECRET_KEY DATA_DIR="$data/webui" STATIC_DIR="$data/static"
      export WEBUI_AUTH=False CORS_ALLOW_ORIGIN="http://127.0.0.1:$port"
      export OFFLINE_MODE=True HF_HUB_OFFLINE=1 DO_NOT_TRACK=true SCARF_NO_ANALYTICS=true ANONYMIZED_TELEMETRY=False ENABLE_OTEL=False
      export ENABLE_COMMUNITY_SHARING=False ENABLE_OLLAMA_API=False
      export OPENAI_API_BASE_URL=$api OPENAI_API_KEY=local DEFAULT_MODELS=qwen36
      export RAG_EMBEDDING_ENGINE=openai BYPASS_EMBEDDING_AND_RETRIEVAL=True # attach files whole; no embedding model needed
      export ENABLE_IMAGE_GENERATION=True IMAGE_GENERATION_ENGINE=openai IMAGE_GENERATION_MODEL=z-image
      export IMAGE_SIZE=1024x1024 IMAGES_OPENAI_API_BASE_URL=$api IMAGES_OPENAI_API_KEY=local
      export ENABLE_IMAGE_EDIT=True IMAGE_EDIT_ENGINE=openai IMAGE_EDIT_MODEL=flux-klein
      export IMAGES_EDIT_OPENAI_API_BASE_URL=$api IMAGES_EDIT_OPENAI_API_KEY=local
      open-webui serve --host 127.0.0.1 --port "$port" > "$data/logs/open-webui.log" 2>&1 &

      for i in $(seq 180); do
        curl -fs "http://127.0.0.1:$port/health" > /dev/null && break
        if [ "$(jobs -rp | wc -l)" -lt 2 ] || [ "$i" = 180 ]; then
          echo "local-ai: failed to start, see $data/logs" >&2; exit 1
        fi
        sleep 1
      done
      if [ $# -gt 0 ]; then "$@"; else
        echo "Ready: http://127.0.0.1:$port (Ctrl+C to stop)"; wait -n
      fi
    '';
  };

  # Runs in the background as a systemd user service (see home.nix).
  ai-chat-server = writeShellApplication {
    name = "ai-chat-server";
    runtimeInputs = [ stack ];
    text = ''
      export ENABLE_WEB_SEARCH=True WEB_SEARCH_ENGINE=duckduckgo
      exec local-ai-stack "$HOME/.local/share/local-ai" 8081 9292
    '';
  };
  ai-chat = writeShellApplication {
    name = "ai-chat";
    runtimeInputs = [ curl xdg-utils ];
    text = ''
      systemctl --user start ai-chat
      for _ in $(seq 90); do curl -fs http://127.0.0.1:8081/health > /dev/null && break; sleep 1; done
      exec xdg-open http://127.0.0.1:8081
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
      if [ -S "$run/''${WAYLAND_DISPLAY:-}" ]; then
        args+=(--ro-bind "$run/$WAYLAND_DISPLAY" "$run/$WAYLAND_DISPLAY" --setenv WAYLAND_DISPLAY "$WAYLAND_DISPLAY")
      fi
      exec bwrap "''${args[@]}" "$@"
    '';
  };

  private-ai = writeShellApplication {
    name = "private-ai";
    runtimeInputs = [ sandbox stack chromium util-linux coreutils curl libnotify ];
    text = ''
      # Started from the menu there is no terminal, so also notify.
      say() { echo "private-ai: $1" >&2; notify-send -a "Private AI" "Private AI" "$1" || true; }
      vault=$HOME/Vault data=$HOME/Vault/private-ai
      src=$(findmnt -rn -o SOURCE --mountpoint "$vault" || true)
      case $src in
        /dev/mapper/vault|/dev/mapper/vault\[*) ;;
        *) say "The vault is not mounted. Run vault-mount first."; exit 1 ;;
      esac
      umask 077
      mkdir -p "$data"
      exec 9> "$data/.lock"
      flock -n 9 || { say "Already running."; exit 1; }
      # Free the GPU if the normal instance has a model loaded.
      curl -fs -m 15 http://127.0.0.1:9292/unload > /dev/null || true
      say "Starting, about 15 seconds. Close its window to stop."
      mkdir -p "$data/logs"; rc=0
      # Browser GPU work alongside ROCm has hung the 890M, so hide the GPU from the
      # browser. --disable-gpu alone is not enough: it still opens the device.
      local-ai-sandbox "$data" ${stack}/bin/local-ai-stack "$data" 8081 9292 \
        ${bubblewrap}/bin/bwrap --bind / / --dev-bind /dev /dev --tmpfs /dev/dri \
        --ro-bind /dev/null /dev/kfd --die-with-parent -- \
        ${chromium}/bin/chromium --user-data-dir="$data/browser" --ozone-platform=wayland \
        --disable-gpu --no-first-run --no-default-browser-check --password-store=basic \
        --app=http://127.0.0.1:8081 > "$data/logs/launch.log" 2>&1 || rc=$?
      sync -f "$data"
      if [ "$rc" != 0 ]; then say "Stopped with an error; see $data/logs."; exit "$rc"; fi
      say "Stopped. It is safe to run vault-unmount."
    '';
  };
in { inherit ai-chat ai-chat-server private-ai stack sandbox; }
