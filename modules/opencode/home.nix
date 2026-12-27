{ pkgs, ... }:
{
  # Terminal UI. Both packages come from nixpkgs-claude (see flake.nix), so the
  # CLI bundled with the desktop app is always the same version as this one.
  #
  # Sign in with `/connect` inside opencode; never put API keys in `settings`, which
  # is world-readable in the Nix store.
  #
  # The Home Manager 26.05 module targets OpenCode 1.x. `settings` is written
  # verbatim and is fine with 2.x, but avoid `enableMcpIntegration` (1.x MCP
  # layout) and `tui` (writes tui.json) until the module catches up.
  programs.opencode = {
    enable = true;

    settings = {
      update = "disable"; # Nix manages the version.
      share = "disabled";

      # 2.x allows everything by default. The last matching rule wins.
      permissions = [
        { action = "external_directory"; resource = "*"; effect = "ask"; }
        { action = "shell"; resource = "sudo *"; effect = "ask"; }
        { action = "shell"; resource = "git push *"; effect = "ask"; }
      ];
    };
  };

  home.packages = [ pkgs.opencode-desktop ];
}
