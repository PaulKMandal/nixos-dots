{ fetchurl }:
let
  hf = repo: rev: path: sha256: fetchurl {
    url = "https://huggingface.co/${repo}/resolve/${rev}/${path}";
    inherit sha256;
  };
in
{
  # Text encoder, shared by Z-Image and FLUX.2 klein.
  qwen3 = hf "unsloth/Qwen3-4B-GGUF" "22c9fc8a8c7700b76a1789366280a6a5a1ad1120"
    "Qwen3-4B-Q8_0.gguf" "eed555233267a33c7e8ee31682762cc7751b3f6d224039086e0e846f05fffa5d";

  # The same for FLUX.2 klein 9B, whose model file you supply yourself (non-commercial license).
  qwen3-8b = hf "unsloth/Qwen3-8B-GGUF" "a6adef130ffb23ddaf1a62fec9dced968c9bc482"
    "Qwen3-8B-Q8_0.gguf" "0cfbf745760f07a76ddeb358dd025a27f2e11d1ca9c9a4169a373d52990fe86e";

  z-image-turbo = hf "leejet/Z-Image-Turbo-GGUF" "c61c0e422dc8b541b7548cf33a4ef8302b0f8085"
    "z_image_turbo-Q8_0.gguf" "df1c5baa86d1398c979495a6072dbcee79444fdb884a2445582ba0769c44e9a1";
  z-image-vae = hf "Comfy-Org/z_image_turbo" "6fc90a3b1b653e935a0d175e260736de25b84df5"
    "split_files/vae/ae.safetensors" "afc8e28272cd15db3919bacdb6918ce9c1ed22e96cb12c4d5ed0fba823529e38";

  flux2-klein = hf "leejet/FLUX.2-klein-4B-GGUF" "3b1f5a9dc3abb32238b053aeb3d823c30afdacbd"
    "flux-2-klein-4b-Q8_0.gguf" "0bba6951258ec8f92d51114a8fa13e66828297bfff58a738f52729b3ef66fa28";
  flux2-vae = hf "Comfy-Org/flux2-klein-4B" "5b3abca5c0dc1ecd4eaf3340868d09063fc1c965"
    "split_files/vae/flux2-vae.safetensors" "868fe7b343cc8f3a19dbcfcafbc3d5f888802be3f89bd81b65b3621a066ce8f3";

  # Chroma1 (Apache-2.0, uncensored), fast and full, and its text encoder. It uses the
  # FLUX.1 VAE, which is the same file as z-image-vae.
  chroma-flash = hf "silveroxides/Chroma1-Flash-GGUF" "b0a50e822dbd7ade978a76808a395cfb60c8f66f"
    "Chroma1-HD-Flash-Q8_0.gguf" "8dd6330a785a342a92ffc827979e883dc9504ed262d2cf65c678c0ef1b7f7063";
  chroma-hd = hf "silveroxides/Chroma1-HD-GGUF" "d3b77bf4eb5b84c0b50e9a1e83f6e8074ed85f82"
    "Chroma1-HD-Q8_0.gguf" "8c8d66177bfc584573dd21584399ebc1f00bde60acbbc48ac3cc8f58f10c6094";
  t5xxl = hf "city96/t5-v1_1-xxl-encoder-gguf" "005a6ea51a7d0b84d677b3e633bb52a8c85a83d9"
    "t5-v1_1-xxl-encoder-Q8_0.gguf" "9ec60f6028534b7fe5af439fcb535d75a68592a9ca3fcdeb175ef89e3ee99825";
}
