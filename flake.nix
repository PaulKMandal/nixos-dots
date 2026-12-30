{
   description = "NixOS with sway";

   inputs = {
      nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
      home-manager.url = "github:nix-community/home-manager/release-26.05";
      home-manager.inputs.nixpkgs.follows = "nixpkgs";
      nur.url = "github:nix-community/NUR";
      sops-nix.url = "github:Mic92/sops-nix";
      sops-nix.inputs.nixpkgs.follows = "nixpkgs";
      nixpkgs-signal.url = "github:NixOS/nixpkgs/nixos-unstable";
      nixpkgs-protonvpn.url = "github:NixOS/nixpkgs/nixos-unstable";
      # nixos-26.05 is pinned at claude-code 2.1.223; Remote Control needs >= 2.1.228.
      nixpkgs-claude.url = "github:NixOS/nixpkgs/nixos-unstable";
      # anki 26.11 on newer unstable fails to build; pin the last rev that worked.
      nixpkgs-anki.url = "github:NixOS/nixpkgs/c555305170f8bdcc9d420912c04cdf3d6d61d08c";
      # AI chat, image dashboard and agent. Private repo, read from its folder on this
      # computer because root has no GitHub key during a rebuild. After a commit there:
      # nix flake update local-private-ai
      local-private-ai.url = "git+file:///home/nix/Documents/Research/Qwen4";
      local-private-ai.inputs.nixpkgs-ai.follows = "nixpkgs-claude";
   };

   outputs = { self, nixpkgs, home-manager, nur, sops-nix, ...}@inputs:
   let
      system = "x86_64-linux";
      hostname = "nixos";
      in {
         nixosConfigurations.${hostname} = nixpkgs.lib.nixosSystem {
	    inherit system;
            specialArgs = { inherit inputs; };
	    modules = [

               ({ ... }: {
                 nixpkgs.overlays = [
		   nur.overlays.default
                   (final: prev: {
                     waterfox = final.callPackage ./pkgs/waterfox-bin { };
                     ykfde-open = final.callPackage ./pkgs/ykfde-open { };
                     # legacyPackages ignores nixpkgs.config, and claude-code is unfree,
                     # so import the input directly with allowUnfree set.
                     claude-code = (import inputs.nixpkgs-claude {
                       inherit (prev.stdenv.hostPlatform) system;
                       config.allowUnfree = true;
                     }).claude-code;
                     # nixos-26.05 is stuck on opencode 1.x. Take the CLI and desktop app
                     # from one input so their versions always match.
                     inherit (inputs.nixpkgs-claude.legacyPackages.${prev.stdenv.hostPlatform.system})
                       opencode opencode-desktop;
                     # anki on nixos-26.05 fails to build (uv tries to reach the
                     # network) and Hydra has no cached build; unstable's is cached.
                     anki = inputs.nixpkgs-anki.legacyPackages.${prev.stdenv.hostPlatform.system}.anki;
                   })
                 ];
               })

	       ./configuration.nix
	       inputs.local-private-ai.nixosModules.default
	       sops-nix.nixosModules.sops
	       home-manager.nixosModules.home-manager
	       {
	          home-manager.useGlobalPkgs = true;
		  home-manager.useUserPackages = true;
		  home-manager.backupCommand = "mv -f $1 $1.bak.$(date +%Y%m%d-%H%M%S)";
		  home-manager.users.nix.imports = [ ./home.nix inputs.local-private-ai.homeModules.default ];
	       }
            ];
	};
   };
}
