# nixpkgs builds sd-server without its web UI. Build that one HTML file here and
# pass it with --serve-html-path. `rev` is the examples/server/frontend submodule
# commit of the packaged stable-diffusion.cpp tag; update both together.
{ lib, stdenvNoCC, fetchFromGitHub, nodejs, pnpm, fetchPnpmDeps, pnpmConfigHook }:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "sdcpp-webui";
  version = "1203-da1c031";

  src = fetchFromGitHub {
    owner = "leejet";
    repo = "sdcpp-webui";
    rev = "0c27f95a38c89bb601d6b1f0d70717a63c48a71e";
    hash = "sha256-9DJZtktueVu+mU31rgzz3kq2f6N6yJi2glSCeJQWE24=";
  };

  # Adds the Style button, step times and fuller details, and says where a picture was saved. styles.json is shared with ../local-ai.
  patches = [ ./webui/webui.patch ];
  postPatch = ''
    cp ${./styles.json} src/styles.json
    cp ${./webui/styles.ts} src/lib/styles.ts
    cp ${./webui/StylePicker.vue} src/components/StylePicker.vue
    cp ${./webui/timing.ts} src/lib/timing.ts
    cp ${./webui/server-state.ts} src/lib/server-state.ts
    cp ${./webui/picture-settings.ts} src/lib/picture-settings.ts
    cp ${./webui/PictureSettings.vue} src/components/PictureSettings.vue
    cp ${./webui/clean.ts} src/lib/clean.ts
    cp ${./webui/enhance.json} src/enhance.json
    cp ${./webui/MaskEditor.vue} src/components/MaskEditor.vue
    cp ${./webui/JobDetails.vue} src/components/JobDetails.vue
  '';

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src; # not patched, so its hash stays valid
    fetcherVersion = 3;
    hash = "sha256-w/qCY6x4AKyyz/w0VDOM1r2YUIsmsVpCTMxJzdL4rcU=";
  };

  nativeBuildInputs = [ nodejs pnpm pnpmConfigHook ];

  buildPhase = ''
    runHook preBuild
    pnpm run type-check
    pnpm run build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 dist/index.html $out/index.html
    runHook postInstall
  '';

  meta.license = lib.licenses.mit;
})
