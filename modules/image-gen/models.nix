{ fetchurl }:
let
  hf = repo: rev: path: sha256: fetchurl {
    url = "https://huggingface.co/${repo}/resolve/${rev}/${path}";
    inherit sha256;
  };
in
{
  # Text encoder, shared by both models.
  qwen3 = hf "unsloth/Qwen3-4B-GGUF" "22c9fc8a8c7700b76a1789366280a6a5a1ad1120"
    "Qwen3-4B-Q8_0.gguf" "eed555233267a33c7e8ee31682762cc7751b3f6d224039086e0e846f05fffa5d";

  z-image-turbo = hf "leejet/Z-Image-Turbo-GGUF" "c61c0e422dc8b541b7548cf33a4ef8302b0f8085"
    "z_image_turbo-Q8_0.gguf" "df1c5baa86d1398c979495a6072dbcee79444fdb884a2445582ba0769c44e9a1";
  z-image-vae = hf "Comfy-Org/z_image_turbo" "6fc90a3b1b653e935a0d175e260736de25b84df5"
    "split_files/vae/ae.safetensors" "afc8e28272cd15db3919bacdb6918ce9c1ed22e96cb12c4d5ed0fba823529e38";

  flux2-klein = hf "leejet/FLUX.2-klein-4B-GGUF" "3b1f5a9dc3abb32238b053aeb3d823c30afdacbd"
    "flux-2-klein-4b-Q8_0.gguf" "0bba6951258ec8f92d51114a8fa13e66828297bfff58a738f52729b3ef66fa28";
  flux2-vae = hf "Comfy-Org/flux2-klein-4B" "5b3abca5c0dc1ecd4eaf3340868d09063fc1c965"
    "split_files/vae/flux2-vae.safetensors" "868fe7b343cc8f3a19dbcfcafbc3d5f888802be3f89bd81b65b3621a066ce8f3";
}
