{ pkgs, config, ... }:
let
  ai = pkgs.callPackage ./package.nix {
    # One pixel-exact image comparison (of ~1600 tests) fails in nixos-26.05.
    open-webui = pkgs.open-webui.override {
      python3Packages = pkgs.python3Packages.overrideScope (_: pp: {
        fpdf2 = pp.fpdf2.overridePythonAttrs (o: {
          disabledTests = (o.disabledTests or [ ]) ++ [ "test_image_with_explicit_dimensions" ];
        });
      });
    };
  };
in
{
  home.packages = [ ai.ai-chat ai.private-ai ai.lora-add ];

  # Every picture made in ai-chat is kept there; private-ai keeps its own in the vault.
  home.file."Pictures/ai-chat".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.local/share/local-ai/images";

  # No model is loaded until one is used, and idle models are unloaded.
  systemd.user.services.ai-chat = {
    Unit.Description = "Local AI chat (http://127.0.0.1:8081)";
    Service = {
      ExecStart = "${ai.ai-chat-server}/bin/ai-chat-server";
      Restart = "on-failure";
      RestartSec = 10;
    };
    Install.WantedBy = [ "default.target" ];
  };

  xdg.desktopEntries = {
    ai-chat = {
      name = "AI Chat";
      comment = "Local chat and images";
      exec = "${ai.ai-chat}/bin/ai-chat";
      icon = "applications-internet";
      categories = [ "Utility" ];
    };
    # Not terminal = true: GLib only knows a few terminals, and kitty is not one.
    private-ai = {
      name = "Private AI";
      comment = "Offline chat and images, kept in the vault";
      exec = "${ai.private-ai}/bin/private-ai";
      icon = "security-high";
      categories = [ "Utility" ];
    };
  };
}
