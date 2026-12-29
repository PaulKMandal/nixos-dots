# ComfyUI, on the PyTorch (ROCm) of the unpacked SenseNova container, which lacks only the packages
# in wheels.json. To update: change rev and hash, then make wheels.json again with that container's
#   pip install --dry-run --only-binary :all: --report r.json -r requirements.txt
# and keep url and sha256 of each entry of "install".
{ lib, fetchFromGitHub, fetchurl, runCommand, writeShellApplication, writeText, bubblewrap, coreutils, unzip
, senseRoot, models }:
let
  version = "0.50.0";
  src = fetchFromGitHub {
    owner = "Comfy-Org";
    repo = "ComfyUI";
    rev = "908b255d84823bcd8449ce149bdd1ef3706a6490"; # v${version}
    hash = "sha256-gZmw9PeNw3ciwHGnoBujQWaExzGykNFVaAlV6dIWyY4=";
  };
  # Loads the .gguf files that the rest of this setup uses.
  nodes = runCommand "comfyui-nodes" { } ''
    mkdir $out; cp -r ${fetchFromGitHub {
      owner = "city96";
      repo = "ComfyUI-GGUF";
      rev = "6ea2651e7df66d7585f6ffee804b20e92fb38b8a";
      hash = "sha256-/ZwecgxTTMo9J1whdEJci8lEkOy/yP+UmjbpOAA3BvU=";
    }} $out/ComfyUI-GGUF
    cp -r ${./hold_gpu} $out/hold_gpu
  '';
  packages = runCommand "comfyui-packages-${version}" { nativeBuildInputs = [ unzip ]; } ''
    mkdir $out; cd $out
    ${lib.concatMapStrings (w: "unzip -qo ${fetchurl w}\n") (lib.importJSON ./wheels.json)}
  '';
  # The same files, by the same names, as in the dashboard.
  modelFolder = runCommand "comfyui-models" { } (lib.concatStrings (lib.mapAttrsToList (name: file: ''
    mkdir -p "$out/$(dirname "${name}")"; ln -s ${file} "$out/${name}"
  '') models));
  paths = writeText "extra_model_paths.yaml" ''
    ready:
      base_path: /tmp/ready
      diffusion_models: diffusion_models
      text_encoders: text_encoders
      vae: vae
      loras: /tmp/loras
      custom_nodes: /tmp/nodes
    mine:
      base_path: /tmp/mine
      diffusion_models: |
        z-image
        flux-klein
        flux-klein-9b
        qwen-image-2.1
        qwen-image-edit
        chroma
  '';
in
writeShellApplication {
  name = "comfyui-server";
  runtimeInputs = [ bubblewrap coreutils ];
  text = ''
    # comfyui-server DATA LORAS (PORT comes from the environment). It can write to DATA/comfyui only.
    # --offline: no partner services, no downloads.
    b=$1/comfyui
    mkdir -p "$b"/{custom_nodes,input,output,temp,user,models,home} "$1/models"
    root=() # one by one, so that more folders can be added next to them
    for d in ${senseRoot}/rootfs/{bin,etc,lib,lib64,opt,sbin,usr,var}; do root+=(--ro-bind "$d" "/''${d##*/}"); done
    exec bwrap "''${root[@]}" --ro-bind /nix/store /nix/store --ro-bind /proc /proc --ro-bind /sys /sys \
      --dev /dev --dev-bind /dev/kfd /dev/kfd --dev-bind /dev/dri /dev/dri --tmpfs /tmp --tmpfs /mnt \
      --bind "$b" /mnt/comfyui --ro-bind ${modelFolder} /tmp/ready --ro-bind ${nodes} /tmp/nodes \
      --ro-bind "$1/models" /tmp/mine --ro-bind-try "$2" /tmp/loras \
      --die-with-parent --clearenv --setenv HOME /mnt/comfyui/home --setenv LANG C.UTF-8 --setenv SWAP_URL "''${SWAP_URL:-}" \
      --setenv PATH /usr/local/bin:/usr/bin:/bin --setenv LD_LIBRARY_PATH /opt/rocm/lib \
      --setenv PYTHONPATH ${packages} --setenv HF_HUB_OFFLINE 1 --setenv PYTHONDONTWRITEBYTECODE 1 \
      --chdir ${src} python main.py --listen 127.0.0.1 --port "$PORT" --base-directory /mnt/comfyui \
      --extra-model-paths-config ${paths} --offline --disable-auto-launch "''${@:3}"
  '';
}
