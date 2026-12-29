{ lib, fetchurl, runCommand, python3, stable-diffusion-cpp-vulkan }:
let
  hf = repo: rev: path: sha256: fetchurl {
    name = lib.strings.sanitizeDerivationName (baseNameOf path);
    url = "https://huggingface.co/${repo}/resolve/${rev}/${path}";
    inherit sha256;
  };
  # MODEL with a LoRA merged in, so that LoRAs picked by the user come on top. Fails
  # unless all PARTS of the LoRA were used. MODEL must not be 8-bit already: rounding would undo
  # most of the small changes, and pictures come out smeared.
  withLora = name: model: lora: strength: parts: runCommand name { nativeBuildInputs = [ stable-diffusion-cpp-vulkan ]; } ''
    mkdir loras; ln -s ${lora} loras/fast.safetensors
    sd-cli -M convert --diffusion-model ${model} --lora-model-dir loras -p '<lora:fast:${strength}>' --type q8_0 --backend cpu -o out.gguf | tee log
    awk '/LoRA tensors have been applied/ { n += substr($2, 2) } END { print n " parts used"; exit n != ${toString parts} }' log
    mv out.gguf $out
  '';
  # 8-bit "fp8 scaled" file as 16-bit, because a LoRA merged straight into it gets the wrong strength.
  unpacked = model: runCommand "unpacked.safetensors" { nativeBuildInputs = [ (python3.withPackages (p: [ p.numpy ])) ]; }
    "python3 ${../local-ai/unpack_fp8.py} ${model} $out";
  # LoRA with parts joined that the Qwen-Image 2.1 files have as one; they would be left out.
  joined = lora: runCommand "joined.safetensors" { nativeBuildInputs = [ python3 ]; } "python3 -I ${../local-ai/lora_add.py} ${lora} --out $out";
in
rec {
  # Text encoder, shared by Z-Image and FLUX.2 klein.
  qwen3 = hf "unsloth/Qwen3-4B-GGUF" "22c9fc8a8c7700b76a1789366280a6a5a1ad1120"
    "Qwen3-4B-Q8_0.gguf" "eed555233267a33c7e8ee31682762cc7751b3f6d224039086e0e846f05fffa5d";

  # The same for FLUX.2 klein 9B.
  qwen3-8b = hf "unsloth/Qwen3-8B-GGUF" "a6adef130ffb23ddaf1a62fec9dced968c9bc482"
    "Qwen3-8B-Q8_0.gguf" "0cfbf745760f07a76ddeb358dd025a27f2e11d1ca9c9a4169a373d52990fe86e";

  # FLUX.2 klein 9B (non-commercial license).
  flux2-klein-9b = hf "leejet/FLUX.2-klein-9B-GGUF" "cc588497a95ffc2937ebbd6b9b3916a11ada6e5b"
    "flux-2-klein-9b-Q8_0.gguf" "67ca777c7aa2d6a0d63d4a7564f823c63af88e9688643df727e1867789062982";

  # Qwen-Image-2.1 Turbo (research license, non-commercial) and its parts.
  qwen-image = hf "unsloth/Qwen-Image-2.1-Turbo-GGUF" "bd53e520a64472adaff780da0b2f2d7eb1605e30"
    "qwen-image-2.1-turbo-Q8_0.gguf" "399d2ddc3636f36456e2f5bfa57187da4e38721bc046430317f42a9eab5b1712";
  qwen-image-vae = hf "Comfy-Org/Qwen-Image-2.1" "aacf31a6d48e707f352ecba714cee0680da3479b"
    "vae/qwen_image_2.1_vae_bf16.safetensors" "bb21f7473051e1ac368515dd3f2e15cd44d7a11748ee8823e1ddca3e4876b7c9";
  qwen3-vl = hf "Qwen/Qwen3-VL-8B-Instruct-GGUF" "f982a07559d4a2f6c8744d840bf6fccab30eea96"
    "Qwen3VL-8B-Instruct-Q8_0.gguf" "0d264b3941185d00a74f75c4245521dae088ff1efc90ab8d1754e83f5844adb0";
  qwen3-vl-eyes = hf "Qwen/Qwen3-VL-8B-Instruct-GGUF" "f982a07559d4a2f6c8744d840bf6fccab30eea96"
    "mmproj-Qwen3VL-8B-Instruct-F16.gguf" "ca524100ebf825c9a870db1c580d03879e0da0ab2541697e2458e64891cf9d38";

  # The uncensored version: Turbo with ChatR Labs' Omni v0.2 LoRA merged in, and an abliterated
  # text encoder. Better with several people than their own model with their 8-step LoRA.
  # At strength 1 it bent an arm, added people and made a woman look male; 0.7 and 0.5 kept the arms and people,
  # and only 0.5 the woman (two pictures, one try each).
  qwen-image-omni = withLora "qwen-image-2.1-turbo-omni-v0.2-Q8_0.gguf"
    (hf "unsloth/Qwen-Image-2.1-Turbo-GGUF" "bd53e520a64472adaff780da0b2f2d7eb1605e30"
      "qwen-image-2.1-turbo-F16.gguf" "4f2241cb2cccb6ce874ebcdd99138a10f96da9c40e4ff1ea0560111511e3e80f")
    readyLoras."qwen-image-2.1".omni
    "0.5"
    576;
  qwen3-vl-abl = hf "pottokao/Qwen-Image-2.1-Text-Encoder-Heretic-GGUF" "23813717f7f9282b372c23c7207468a7a168fa68"
    "qwen3vl_8b_heretic-Q8_0.gguf" "8e8f8d0dd965b462675cbda1eba0b3a3c253c12073055236fd7712ab6fcbe999";
  qwen3-vl-abl-eyes = hf "pottokao/Qwen-Image-2.1-Text-Encoder-Heretic-GGUF" "23813717f7f9282b372c23c7207468a7a168fa68"
    "mmproj-qwen3vl_8b_heretic-f16.gguf" "4649839491c8df1ebc9bed2de158ad2a45b53ed1d3b311d92a69056b6764f101";

  # Qwen-Image-Edit 2511 (Apache-2.0) with its 4-step LoRA merged in, and its parts.
  qwen-2511 = withLora "qwen-image-edit-2511-lightning-Q8_0.gguf"
    (hf "unsloth/Qwen-Image-Edit-2511-GGUF" "52838251db242ddd8e8d0118de36c71006d7c397"
      "qwen-image-edit-2511-BF16.gguf" "5c8f2fbd5819cd6a23fb54e1517e42956a0844e3eb6aed23d2dd0a55d3072783")
    qwen-2511-lightning
    "1"
    2160;
  qwen-2511-lightning = hf "lightx2v/Qwen-Image-Edit-2511-Lightning" "107d238d68b8387e32843d0b4a2e24ceb0d3ad86"
      "Qwen-Image-Edit-2511-Lightning-4steps-V1.0-bf16.safetensors" "22226e8d05d354bb356627d428809f5afd7819399b077238a2b70a82883a904f";
  # A retrained, uncensored 2511 (Civitai model version 3194719), made as fast in the same way.
  qwen-2511-custom = withLora "qwen-image-edit-2511-custom-lightning-Q8_0.gguf"
    (unpacked (fetchurl {
      name = "qwen-image-edit-2511-custom.safetensors";
      url = "https://civitai.com/api/download/models/3194719";
      sha256 = "0239af1ad0e4e26bec34f3bb4e7810fe5f9e4cd5548856425719b915c8de4499";
    }))
    qwen-2511-lightning
    "1"
    2160;
  qwen-2511-vae = hf "Comfy-Org/Qwen-Image_ComfyUI" "1f12b17be14c89b026c51a91d67c32f84bb047bc"
    "split_files/vae/qwen_image_vae.safetensors" "a70580f0213e67967ee9c95f05bb400e8fb08307e017a924bf3441223e023d1f";
  qwen25-vl = hf "mradermacher/Qwen2.5-VL-7B-Instruct-GGUF" "575c0440f9d1958a9e9b02ba35bb2ea233916455"
    "Qwen2.5-VL-7B-Instruct.Q8_0.gguf" "577bfb3e41f93f00414e594c56a38bbe91207b3b636ab7faf343e34a20aa73ca";
  qwen25-vl-eyes = hf "mradermacher/Qwen2.5-VL-7B-Instruct-GGUF" "575c0440f9d1958a9e9b02ba35bb2ea233916455"
    "Qwen2.5-VL-7B-Instruct.mmproj-f16.gguf" "2f9b49529bf463c165223e21f10320655a74da61bb64bf7b9fa8b3892cc46926";
  qwen25-vl-abl = hf "mradermacher/Qwen2.5-VL-7B-Instruct-abliterated-GGUF" "dbf78ed7f2020ee497ddaec61b88f153790eedb3"
    "Qwen2.5-VL-7B-Instruct-abliterated.Q8_0.gguf" "669a5604c47c90c20110c6db5fe10ad7e8ec99b553a785d7d20492f7d5b3e7d0";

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

  # LoRAs that some styles in styles.json use, as styleLoras.<LoRA folder>.<style id>. Only those that
  # did clearly better than the wording alone. For new ones for qwen-image-2.1, add "joined".
  styleLoras = {
    flux-klein-9b.retro-anime = hf "EllaPriest45/Klein9B_Styles" "c024b512fa06f7f3ed875440e634429157eea76d"
      "Retro%20anime%20style%20-%20Klein9B%20-%20retro%20anime%20style%2Ceuler%2Bnormal%2C4steps.safetensors" "3e0f86c747420877986d32fdcc0ea52e2f0bf09bb7641d7ff76396c0620a3237";
    "qwen-image-2.1".anime = joined (hf "EllaPriest45/QwenImage2.1_styles" "88816c4ace2110d06f18ad856c1e6cf62fddd7d2"
      "Anime%20Flat%20Style%20-%20QwenImage2.1.safetensors" "60dc37ab59460425a1ab740d033c740239cd958df87f78565a2a108349ee3bd5");
  };
  # LoRAs that a model of ours always uses at a strength that can be changed ("Preset LoRA" in
  # dashboard.nix, PRESET in ../local-ai/package.nix); installed as ready-<name>.
  readyLoras."qwen-image-2.1".omni = joined (hf "chatrlabs/Qwen-Image-2.1-Uncensored-Omni-LoRA-v0.1" "a0a789472436e4b350472cbcff63d8731324d2b4"
      "omni_v0.2/chatrlabs-omni-lora-v0.2-bf16.safetensors" "ec8559183051f031d94ccc1c86728200aa5f1429317f19b0db7ab7ee809fcb78");
}
