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
                     # 26.05 has a much older build.
                     inherit (inputs.nixpkgs-claude.legacyPackages.${prev.stdenv.hostPlatform.system})
                       stable-diffusion-cpp-vulkan;
                     # modules/local-ai needs the capacity router, which 26.05's lacks.
                     inherit (inputs.nixpkgs-claude.legacyPackages.${prev.stdenv.hostPlatform.system})
                       llama-swap;
                     # anki on nixos-26.05 fails to build (uv tries to reach the
                     # network) and Hydra has no cached build; unstable's is cached.
                     anki = inputs.nixpkgs-anki.legacyPackages.${prev.stdenv.hostPlatform.system}.anki;
                   })
                 ];
               })

	       ./configuration.nix
	       sops-nix.nixosModules.sops
	       home-manager.nixosModules.home-manager
	       {
	          home-manager.useGlobalPkgs = true;
		  home-manager.useUserPackages = true;
		  home-manager.backupCommand = "mv -f $1 $1.bak.$(date +%Y%m%d-%H%M%S)";
		  home-manager.users.nix = import ./home.nix;
	       }
            ];
	};
   };
}
