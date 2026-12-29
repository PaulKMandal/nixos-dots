# The image web UI with its ready-made recipes. Used by sd-webui and by ../local-ai.
{ lib, callPackage, writeText }:
let
  models = callPackage ./models.nix { };
  webui = callPackage ./webui.nix { };

  # Layout that sd-server's model picker expects. It rejects symlinks that leave
  # the model directory, so callers bind-mount the files instead of linking them.
  webuiModels = {
    "diffusion_models/z_image_turbo-Q8_0.gguf" = models.z-image-turbo;
    "diffusion_models/flux-2-klein-4b-Q8_0.gguf" = models.flux2-klein;
    "diffusion_models/Chroma1-HD-Flash-Q8_0.gguf" = models.chroma-flash;
    "diffusion_models/Chroma1-HD-Q8_0.gguf" = models.chroma-hd;
    "text_encoders/t5-v1_1-xxl-encoder-Q8_0.gguf" = models.t5xxl;
    "text_encoders/Qwen3-4B-Q8_0.gguf" = models.qwen3;
    "diffusion_models/flux-2-klein-9b-Q8_0.gguf" = models.flux2-klein-9b;
    "text_encoders/Qwen3-8B-Q8_0.gguf" = models.qwen3-8b;
    "diffusion_models/qwen-image-2.1-turbo-Q8_0.gguf" = models.qwen-image;
    "diffusion_models/qwen-image-2.1-turbo-omni-Q8_0.gguf" = models.qwen-image-omni;
    "text_encoders/Qwen3VL-8B-Instruct-Q8_0.gguf" = models.qwen3-vl;
    "text_encoders/Qwen3VL-8B-Instruct-mmproj-F16.gguf" = models.qwen3-vl-eyes;
    "text_encoders/Qwen3VL-8B-abliterated-Q8_0.gguf" = models.qwen3-vl-abl;
    "text_encoders/Qwen3VL-8B-abliterated-mmproj-F16.gguf" = models.qwen3-vl-abl-eyes;
    "vae/qwen_image_2.1_vae_bf16.safetensors" = models.qwen-image-vae;
    "diffusion_models/qwen-image-edit-2511-lightning-Q8_0.gguf" = models.qwen-2511;
    "diffusion_models/qwen-image-edit-2511-custom-lightning-Q8_0.gguf" = models.qwen-2511-custom;
    "text_encoders/Qwen2.5-VL-7B-Instruct-Q8_0.gguf" = models.qwen25-vl;
    "text_encoders/Qwen2.5-VL-7B-abliterated-Q8_0.gguf" = models.qwen25-vl-abl;
    "text_encoders/Qwen2.5-VL-7B-mmproj-F16.gguf" = models.qwen25-vl-eyes;
    "vae/qwen_image_vae.safetensors" = models.qwen-2511-vae;
    "vae/z-image-ae.safetensors" = models.z-image-vae;
    "vae/flux2-vae.safetensors" = models.flux2-vae;
  } // lib.mapAttrs' (id: r: lib.nameValuePair "recipes/${id}.json" (recipeFile id r)) recipes;

  # Web UI recipes with their files filled in, so one pick is enough. Numbered
  # to be listed first. Not the built-in ids: the browser remembers file choices per id, even empty ones.
  recipeFile = id: r: writeText "${id}.json" (builtins.toJSON (recipe id r));
  recipe = id: r: {
    schema_version = 1;
    inherit id;
    inherit (r) name description defaults;
    size_multiple = r.size_multiple or 16;
    slots = map (slot: { id = slot; required = true; }) (lib.attrNames r.models);
    models = r.models;
    context = lib.optionalAttrs (r ? model_args) { inherit (r) model_args; };
    features = r.features or [ ];
  };
  chromaRecipe = file: {
    models = {
      diffusion_model = "diffusion_models/${file}";
      t5xxl = "text_encoders/t5-v1_1-xxl-encoder-Q8_0.gguf";
      vae = "vae/z-image-ae.safetensors";
    };
    model_args = "chroma_use_dit_mask=false";
  };
  qwenRecipe = file: encoder: {
    models = {
      diffusion_model = "diffusion_models/${file}";
      llm = "text_encoders/${encoder}-Q8_0.gguf";
      llm_vision = "text_encoders/${encoder}-mmproj-F16.gguf";
      vae = "vae/qwen_image_2.1_vae_bf16.safetensors";
    };
    size_multiple = 32;
    features = [ "flow_shift" "ref_images" ];
  };
  turboRecipe = file: encoder: qwenRecipe file encoder // {
    defaults = {
      sampling_method = "euler"; cfg_scale = 1; steps = 8; width = 1024; height = 1024;
      custom_sigmas = [ 1.0 0.978453 0.95418 0.926626 0.89508 0.845148 0.704534 0.414568 0.0 ];
    };
  };
  edit2511Recipe = file: encoder: {
    models = {
      diffusion_model = "diffusion_models/${file}";
      llm = "text_encoders/${encoder}-Q8_0.gguf";
      llm_vision = "text_encoders/Qwen2.5-VL-7B-mmproj-F16.gguf";
      vae = "vae/qwen_image_vae.safetensors";
    };
    model_args = "qwen_image_zero_cond_t=true";
    size_multiple = 32;
    features = [ "flow_shift" "ref_images" ];
    defaults = { sampling_method = "euler"; flow_shift = 3; cfg_scale = 1; steps = 4; width = 1024; height = 1024; };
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
    "06-flux-klein-4b-edit" = {
      name = "Ready: FLUX.2 klein 4B (edit pictures, quick tries only)";
      description = "The fastest editor, but worse at people than 9B. Add the picture as a reference image and type the change. LoRAs: flux-klein/";
      models = {
        diffusion_model = "diffusion_models/flux-2-klein-4b-Q8_0.gguf";
        llm = "text_encoders/Qwen3-4B-Q8_0.gguf";
        vae = "vae/flux2-vae.safetensors";
      };
      defaults = { sampling_method = "euler"; cfg_scale = 1; steps = 4; width = 1024; height = 1024; };
      features = [ "ref_images" ];
    };
    "00-flux-klein-9b-edit" = {
      name = "Ready: FLUX.2 klein 9B (edit pictures)";
      description = "Good at styles, and has the most LoRAs. Add the picture as a reference image and type the change. LoRAs: flux-klein-9b/";
      models = {
        diffusion_model = "diffusion_models/flux-2-klein-9b-Q8_0.gguf";
        llm = "text_encoders/Qwen3-8B-Q8_0.gguf";
        vae = "vae/flux2-vae.safetensors";
      };
      defaults = { sampling_method = "euler"; cfg_scale = 1; steps = 4; width = 1024; height = 1024; };
      features = [ "ref_images" ];
    };
    "02b-qwen-edit" = turboRecipe "qwen-image-2.1-turbo-Q8_0.gguf" "Qwen3VL-8B-Instruct" // {
      name = "Ready: Qwen-Image 2.1 Turbo (edit pictures)";
      description = "Good at new poses and several people. LoRAs: qwen-image-2.1/";
    };
    "02c-qwen-edit-abl" = turboRecipe "qwen-image-2.1-turbo-Q8_0.gguf" "Qwen3VL-8B-abliterated" // {
      name = "Ready: Qwen-Image 2.1 Turbo, alternative encoder (edit pictures)";
      description = "Good at new poses and several people. LoRAs: qwen-image-2.1/";
    };
    "02d-qwen-omni" = turboRecipe "qwen-image-2.1-turbo-omni-Q8_0.gguf" "Qwen3VL-8B-abliterated" // {
      name = "Ready: Qwen-Image 2.1 Omni (edit pictures)";
      description = "A fine-tune of Turbo. LoRAs: qwen-image-2.1/";
    };
    "02d2-qwen-omni-lora" = turboRecipe "qwen-image-2.1-turbo-Q8_0.gguf" "Qwen3VL-8B-abliterated" // {
      name = "Ready: Qwen-Image 2.1 Omni, adjustable (edit pictures)";
      description = "Omni as a LoRA: change its strength under LoRA. LoRAs: qwen-image-2.1/. Preset LoRA: ready-omni 0.5";
    };
    "02e-qwen-2511" = edit2511Recipe "qwen-image-edit-2511-lightning-Q8_0.gguf" "Qwen2.5-VL-7B-Instruct" // {
      name = "Ready: Qwen-Image-Edit 2511 (edit pictures)";
      description = "Follows instructions best. LoRAs: qwen-image-edit/";
    };
    "02f-qwen-2511-abl" = edit2511Recipe "qwen-image-edit-2511-lightning-Q8_0.gguf" "Qwen2.5-VL-7B-abliterated" // {
      name = "Ready: Qwen-Image-Edit 2511, alternative encoder (edit pictures)";
      description = "Follows instructions best. LoRAs: qwen-image-edit/";
    };
    "02g-qwen-2511-custom" = edit2511Recipe "qwen-image-edit-2511-custom-lightning-Q8_0.gguf" "Qwen2.5-VL-7B-abliterated" // {
      name = "Ready: Qwen-Image-Edit 2511, custom checkpoint (edit pictures)";
      description = "A retrained 2511. Good at new poses. LoRAs: qwen-image-edit/";
    };
    "03-chroma" = chromaRecipe "Chroma1-HD-Flash-Q8_0.gguf" // {
      name = "Ready: Chroma1 Flash";
      description = "The faster Chroma. LoRAs: chroma/";
      defaults = { sampling_method = "heun"; scheduler = "smoothstep"; cfg_scale = 1; steps = 8; width = 768; height = 768; };
    };
    "04-chroma-hd" = chromaRecipe "Chroma1-HD-Q8_0.gguf" // {
      name = "Ready: Chroma1 HD";
      description = "Slow, uses the negative prompt. LoRAs: chroma/";
      defaults = { sampling_method = "euler"; cfg_scale = 3; steps = 20; width = 768; height = 768; };
    };
  };
  # bwrap options that put them all in "$state/models".
  bindModels = lib.concatStringsSep " " (
    lib.mapAttrsToList (name: file: ''--ro-bind ${file} "$state/models/${name}"'') webuiModels
  );
in
{
  inherit webui bindModels webuiModels;
  # Templates for the recipes that ../local-ai makes for your own models.
  recipes = writeText "recipes.json" (builtins.toJSON (lib.mapAttrs recipe recipes));
}
