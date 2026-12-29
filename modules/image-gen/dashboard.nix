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
    size_multiple = 16;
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
  # bwrap options that put them all in "$state/models".
  bindModels = lib.concatStringsSep " " (
    lib.mapAttrsToList (name: file: ''--ro-bind ${file} "$state/models/${name}"'') webuiModels
  );
in
{
  inherit webui bindModels;
  # Templates for the recipes that ../local-ai makes for your own models.
  recipes = writeText "recipes.json" (builtins.toJSON (lib.mapAttrs recipe recipes));
}
