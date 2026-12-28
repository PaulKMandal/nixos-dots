{ config, pkgs, lib, ... }:

let
  # Keep the command itself declarative while allowing OpenAI's standalone
  # installer to manage the mutable CLI release under ~/.codex. The first
  # invocation installs Codex only when ~/.local/bin/codex is absent.
  codexLauncher = pkgs.writeShellApplication {
    name = "codex";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gawk
      gnugrep
      gnused
      gnutar
      gzip
      util-linux
    ];
    text = ''
      codex_bin="$HOME/.local/bin/codex"

      if [ ! -x "$codex_bin" ]; then
        echo "Codex is not installed; installing the standalone CLI." >&2
        mkdir -p "$HOME/.local/bin"

        installer="$(${pkgs.coreutils}/bin/mktemp)"
        trap '${pkgs.coreutils}/bin/rm -f "$installer"' EXIT

        ${pkgs.curl}/bin/curl \
          --fail \
          --silent \
          --show-error \
          --location \
          --connect-timeout 10 \
          --max-time 120 \
          --retry 3 \
          --retry-delay 2 \
          --retry-all-errors \
          --output "$installer" \
          https://chatgpt.com/codex/install.sh

        # Prevent the installer from trying to modify Home Manager's generated
        # shell startup files. The bin directory is already declared below.
        export PATH="$HOME/.local/bin:$PATH"
        CODEX_NON_INTERACTIVE=1 ${pkgs.bash}/bin/sh "$installer"
      fi

      if [ ! -x "$codex_bin" ]; then
        echo "Codex installation did not create $codex_bin." >&2
        exit 1
      fi

      exec "$codex_bin" "$@"
    '';
  };

  # JDownloader keeps its application files mutable so its signed in-app
  # updater can replace them. Seed a writable per-user installation from a
  # hash-pinned bootstrap JAR, then always run the mutable copy.
  jdownloader2BootstrapJar = pkgs.fetchurl {
    url = "https://installer.jdownloader.org/flatpak/2025-11-04/JDownloader.jar";
    hash = "sha256-OIodAo5ly8Y5M6d43bySZ8FOfnhYOJzjGhC+cwit60A=";
  };

  jdownloader2Launcher = pkgs.writeShellApplication {
    name = "jdownloader2";
    runtimeInputs = with pkgs; [
      coreutils
      ffmpeg
      jdk21
    ];
    text = ''
      data_home="''${XDG_DATA_HOME:-$HOME/.local/share}"
      jd_dir="$data_home/jdownloader"
      jd_jar="$jd_dir/JDownloader.jar"

      if ! ${pkgs.jdk21}/bin/jar -tf "$jd_jar" >/dev/null 2>&1; then
        echo "JDownloader 2 bootstrap: seeding $jd_jar" >&2
        rm -rf "$jd_dir/Core.jar" "$jd_dir/update" "$jd_dir/tmp"
        mkdir -p "$jd_dir"
        install -m 0644 ${jdownloader2BootstrapJar} "$jd_jar"
      fi

      # JDownloader is a Java AWT/Swing application. Sway is a non-reparenting
      # compositor, so tell AWT not to use reparenting-WM assumptions. Keep the
      # X11 toolkit forced as well so JDownloader always runs through XWayland.
      export _JAVA_AWT_WM_NONREPARENTING=1
      export AWT_TOOLKIT=XToolkit
      exec ${pkgs.jdk21}/bin/java \
        -Dawt.toolkit=sun.awt.X11.XToolkit \
        -jar "$jd_jar" "$@"
    '';
  };

  # This used to be an unmanaged ~/.bin/vault-unmount executable. Keep the
  # desktop launcher executable under Home Manager, just like other tools.
  vaultUnmountLauncher = pkgs.writeShellApplication {
    name = "vault-unmount";
    runtimeInputs = with pkgs; [
      coreutils
      cryptsetup
      gawk
      gnugrep
      util-linux
    ];
    text = ''
      vault_img="$HOME/Documents/vault.img"
      mapper_name="vault"
      mapper_path="/dev/mapper/$mapper_name"
      mount_root="$HOME/Vault"

      if [[ ! -f "$vault_img" ]]; then
        echo "Vault image not found: $vault_img" >&2
        exit 1
      fi

      if [[ ! -e "$mapper_path" ]]; then
        echo "Vault mapper is not open; nothing to unmount."
        exit 0
      fi

      # Refuse to operate on a different volume that happens to use the
      # name 'vault'. Never detach a loop device unrelated to vault.img.
      mapped_loop="$(sudo cryptsetup status "$mapper_name" | awk '$1 == "device:" { print $2; exit }')"
      if [[ -z "$mapped_loop" ]] || \
         ! sudo losetup --list --noheadings --output NAME --associated "$vault_img" | grep -Fxq -- "$mapped_loop"; then
        echo "Refusing to unmount: /dev/mapper/vault is not backed by $vault_img" >&2
        exit 1
      fi

      mapper_real="$(readlink -f -- "$mapper_path")"
      unmount_if_vault() {
        local target="$1"
        local mount_source
        local mount_device
        mount_source="$(findmnt --noheadings --raw --output SOURCE --mountpoint "$target" 2>/dev/null)" || mount_source=""
        if [[ -z "$mount_source" ]]; then
          echo "Not mounted: $target"
          return 0
        fi
        # Btrfs sources can include a subvolume suffix, e.g.
        # /dev/mapper/vault[/@data]. Strip that suffix before comparing.
        mount_device="$(printf '%s
' "$mount_source" | cut -d '[' -f 1)"
        if [[ "$mount_device" != "$mapper_path" && "$mount_device" != "$mapper_real" ]]; then
          echo "Refusing to unmount unrelated filesystem at $target ($mount_source)" >&2
          return 1
        fi
        echo "Unmounting: $target"
        if ! sudo umount -- "$target"; then
          echo "Unmount failed: $target (possibly busy); vault remains open." >&2
          return 1
        fi
      }

      # Reverse Btrfs subvolume order. No forced or lazy unmounts.
      unmount_if_vault "$mount_root/.scratch"
      unmount_if_vault "$mount_root/.snapshots"
      unmount_if_vault "$mount_root"

      echo "Closing LUKS mapper: $mapper_name"
      sudo cryptsetup close "$mapper_name"

      # Detach only the loop device that backed this mapper, if still attached.
      if sudo losetup --list --noheadings --output NAME --associated "$vault_img" | grep -Fxq -- "$mapped_loop"; then
        echo "Detaching: $mapped_loop"
        sudo losetup --detach "$mapped_loop"
      fi
      echo "Vault unmounted."
    '';
  };
in
{
   imports = [
     ./modules/zed/home.nix
     ./modules/cac/home.nix
     ./modules/power/home.nix
     ./modules/remote-codex/home.nix
     ./modules/opencode/home.nix
     ./modules/image-gen/home.nix
     ./modules/local-ai/home.nix
   ];

   home.stateVersion = "25.11";


   home.packages = with pkgs; [
      codexLauncher
      claude-code
      jdownloader2Launcher
      vaultUnmountLauncher
      blueman  # GUI manager, desktop entry, and tray applet.
      kitty
      rofi
      wofi
      mako
      grim
      slurp
      wl-clipboard
      pkgs.nerd-fonts."jetbrains-mono"
      font-awesome
      material-design-icons
      playerctl
      brightnessctl
      pulseaudio
      wlogout
      swaylock
      swaybg
      discord
      anki
      udiskie
      polkit_gnome
      adw-gtk3
      papirus-icon-theme
      gnome-themes-extra  # fallback themes
      dconf               # for gsettings/dconf

      # Doom Emacs and common external dependencies Doom expects.
      emacs-pgtk
      git
      git-lfs
      ripgrep
      fd
      gcc
      gnumake
      cmake
      pkg-config
      libvterm
      sqlite
      tree-sitter
      nodejs
      shellcheck
      shfmt

      # Host-level tools for the Doom language modules kept enabled in
      # ~/.config/doom/init.el. Project flakes/virtual environments remain
      # authoritative; these provide editor integrations outside a project
      # shell and satisfy Doom's useful dependency checks.
      pandoc                     # :lang markdown preview/compiler
      nixfmt                     # :lang nix formatting
      isort                      # :lang python import sorting
      python3Packages.pytest      # :lang python test runner
      pipenv                     # optional Doom Python environment integration
      rustc                      # :lang rust compiler
      cargo                      # :lang rust build/test tooling
      html-tidy                  # :lang web HTML formatting (tidy)
      stylelint                  # :lang web CSS linting
      js-beautify                # :lang web JS/CSS/HTML formatting

      # Full TeX Live distribution for Doom's :lang latex module.
      # Includes latexmk, latexindent, biber, and the broad package set
      # needed for arbitrary templates/classes.
      texlive.combined.scheme-full

      # PDF/SVG tooling for Doom's :tools pdf module and LaTeX SVG figures.
      # The LaTeX `svg` package shells out to `inkscape` during builds.
      poppler-utils
      inkscape
   ];

   dconf = {
     enable = true;
     settings."org/gnome/system/proxy" = {
       mode = "none";
     };
   };

   # XDG user folders. Thunar uses this file to recognize special home
   # folders and show folder-specific icons for Downloads, Documents,
   # Pictures, Music, Videos, etc. Home Manager will also create them.
   xdg.userDirs = {
     enable = true;
     createDirectories = true;

     desktop = "${config.home.homeDirectory}/Desktop";
     documents = "${config.home.homeDirectory}/Documents";
     download = "${config.home.homeDirectory}/Downloads";
     music = "${config.home.homeDirectory}/Music";
     pictures = "${config.home.homeDirectory}/Pictures";
     publicShare = "${config.home.homeDirectory}/Public";
     templates = "${config.home.homeDirectory}/Templates";
     videos = "${config.home.homeDirectory}/Videos";
   };

   xdg.desktopEntries = {
     "jdownloader2" = {
       name = "JDownloader 2";
       genericName = "Download Manager";
       comment = "Download manager for one-click hosting and direct downloads";
       exec = "${jdownloader2Launcher}/bin/jdownloader2 %U";
       icon = "folder-download";
       terminal = false;
       categories = [ "Network" "FileTransfer" ];
     };

     "vault-mount" = {
       name = "Vault Mount";
       exec = "${pkgs.kitty}/bin/kitty -e ${config.home.homeDirectory}/.bin/vault-mount";
       terminal = false;
       categories = [ "Utility" ];
     };

     "vault-unmount" = {
       name = "Vault Unmount";
       exec = "${pkgs.kitty}/bin/kitty -e ${vaultUnmountLauncher}/bin/vault-unmount";
       terminal = false;
       categories = [ "Utility" ];
     };
   };

   #Sway
   wayland.windowManager.sway =
     let
       appLauncher = "${pkgs.wofi}/bin/wofi --show drun";
       commandLauncher = "${pkgs.wofi}/bin/wofi --show run";
     in {
      enable = true;
      
      systemd.enable = true;

      config = rec {
         modifier = "Mod4"; #modifier
	 terminal = "${pkgs.kitty}/bin/kitty";
	 menu = appLauncher;

	 #keybinds
	 keybindings = {
	   # --- basics ---
	  "${modifier}+Return"   = "exec ${terminal}";
	  "${modifier}+d"        = "exec ${menu}";
	  "${modifier}+Shift+d"  = "exec ${commandLauncher}";
	  "${modifier}+q"        = "kill";   # your preference
	  "${modifier}+r" 	 = "exec ${pkgs.xfce.thunar}/bin/thunar";
	  "${modifier}+Shift+c"  = "reload";
	  "${modifier}+Shift+e"  = "exec swaynag -t warning -m 'Exit sway?' -b 'Yes' 'swaymsg exit'";
	  "Print"       = "exec ${pkgs.grim}/bin/grim -g \"$(${pkgs.slurp}/bin/slurp)\" - | ${pkgs.wl-clipboard}/bin/wl-copy";
	  "Shift+F12"   = "exec ${pkgs.bash}/bin/bash -lc 'set -euo pipefail; dir=\"$HOME/Pictures/Screenshots\"; mkdir -p \"$dir\"; file=\"$dir/$(date +screenshot-%Y%m%d-%H%M%S.png)\"; area=\"$(${pkgs.slurp}/bin/slurp)\" || exit 0; ${pkgs.grim}/bin/grim -g \"$area\" - | tee \"$file\" | ${pkgs.wl-clipboard}/bin/wl-copy --type image/png'";

	  # --- focus movement (vim keys + arrows) ---
	  "${modifier}+h"        = "focus left";
	  "${modifier}+j"        = "focus down";
	  "${modifier}+k"        = "focus up";
	  "${modifier}+l"        = "focus right";
	  "${modifier}+Left"     = "focus left";
	  "${modifier}+Down"     = "focus down";
	  "${modifier}+Up"       = "focus up";
	  "${modifier}+Right"    = "focus right";

	  # --- move windows (vim keys + arrows) ---
	  "${modifier}+Shift+h"  = "move left";
	  "${modifier}+Shift+j"  = "move down";
	  "${modifier}+Shift+k"  = "move up";
	  "${modifier}+Shift+l"  = "move right";
	  "${modifier}+Shift+Left"  = "move left";
	  "${modifier}+Shift+Down"  = "move down";
	  "${modifier}+Shift+Up"    = "move up";
	  "${modifier}+Shift+Right" = "move right";

	  # --- workspaces 1..10 ---
	  "${modifier}+1" = "workspace number 1";
	  "${modifier}+2" = "workspace number 2";
	  "${modifier}+3" = "workspace number 3";
	  "${modifier}+4" = "workspace number 4";
	  "${modifier}+5" = "workspace number 5";
	  "${modifier}+6" = "workspace number 6";
	  "${modifier}+7" = "workspace number 7";
	  "${modifier}+8" = "workspace number 8";
	  "${modifier}+9" = "workspace number 9";
	  "${modifier}+0" = "workspace number 10";

	  "${modifier}+Shift+1" = "move container to workspace number 1";
	  "${modifier}+Shift+2" = "move container to workspace number 2";
	  "${modifier}+Shift+3" = "move container to workspace number 3";
	  "${modifier}+Shift+4" = "move container to workspace number 4";
	  "${modifier}+Shift+5" = "move container to workspace number 5";
	  "${modifier}+Shift+6" = "move container to workspace number 6";
	  "${modifier}+Shift+7" = "move container to workspace number 7";
	  "${modifier}+Shift+8" = "move container to workspace number 8";
	  "${modifier}+Shift+9" = "move container to workspace number 9";
	  "${modifier}+Shift+0" = "move container to workspace number 10";

	  # --- splits & layouts ---
	  "${modifier}+b" = "splith";                  # horizontal split
	  "${modifier}+v" = "splitv";                  # vertical split
	  "${modifier}+Shift+b" = "split auto";
	  "${modifier}+s" = "layout stacking";
	  "${modifier}+w" = "layout tabbed";
	  "${modifier}+e" = "layout toggle split";

	  "${modifier}+f" = "fullscreen toggle";
	  "${modifier}+Shift+space" = "floating toggle";

          # LARBS-ish gaps controls
         "${modifier}+a" = "gaps inner all toggle 10; gaps outer all toggle 5";
         "${modifier}+z" = "gaps inner all plus 2";
         "${modifier}+x" = "gaps inner all minus 2";

         # Optional: control *outer* gaps separately (nice to have)
         "${modifier}+Shift+z" = "gaps outer all plus 2";
         "${modifier}+Shift+x" = "gaps outer all minus 2";

	 };

         # Waybar is owned by its Home Manager systemd service below. Do not
         # let Sway spawn a second unmanaged process.
         bars = lib.mkForce [ ];
	 startup = [
	   { command = "${pkgs.swaybg}/bin/swaybg -i ${config.home.homeDirectory}/Pictures/Wallpapers/xPiPUEr.jpg -m fill"; always = true; }
	   { command = "${pkgs.mako}/bin/mako"; always = true;}
	   #{ command = "${pkgs.waybar}/bin/waybar"; always = true; }

	   # polkit agent (needed so mounting is authorized)
           { command = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1"; always = true; }

           # NetworkManager tray applet / secret agent
           { command = "${pkgs.networkmanagerapplet}/bin/nm-applet --indicator"; always = true; }

           # automounter
           { command = "${pkgs.udiskie}/bin/udiskie --tray --appindicator"; always = true; }
	];
      };

      extraConfig = ''
	 default_border pixel 2
	 default_floating_border pixel 2
	 for_window [all] border pixel 2
	 titlebar_border_thickness 2

         # default gaps
         gaps inner 10
         gaps outer 5

        # only show gaps when >1 window in workspace
        #smart_gaps on
      '';

      extraSessionCommands = ''
         export WLR_NO_HARDWARE_CURSORS=1

         # Ensure Sway itself, plus launchers started by Sway, can see
         # executables stored in ~/.bin. home.sessionPath covers shells; this
         # keeps the Wayland session environment in sync too.
         export PATH="${config.home.homeDirectory}/.local/bin:${config.home.homeDirectory}/.bin:$PATH"
      '';

   };

   # Start the Blueman tray applet with Sway, not on every Sway reload.
   # The sway-session.target is already enabled above for Waybar and swayidle.
   services.blueman-applet = {
     enable = true;
     systemdTargets = [ "sway-session.target" ];
   };

   # Keep the existing ~/.config/waybar files unmanaged, but let Home Manager
   # provide a session-scoped service that restarts Waybar after a crash.
   programs.waybar = {
     enable = true;
     systemd = {
       enable = true;
       target = "sway-session.target";
     };
   };

   # Home Manager's generated waybar.service is the sole process owner.
   # Sway's bar definitions are forced empty above, and no startup command
   # launches a second unmanaged instance.
   systemd.user.services.waybar.Service.RestartSec = 2;

   #Default Applications
   xdg.mimeApps = {
     enable = true;
     defaultApplications = {
       "text/html" = [ "librewolf.desktop" ];
       "x-scheme-handler/http" = [ "librewolf.desktop" ];
       "x-scheme-handler/https" = [ "librewolf.desktop" ];

       "inode/directory" = [ "thunar.desktop" ];
       "x-scheme-handler/file" = [ "thunar.desktop" ];
       "application/x-directory" = [ "thunar.desktop" ];
     };
   };

   home.sessionPath = [
     "$HOME/.local/bin"
     "$HOME/.bin"
     "${config.home.homeDirectory}/.config/emacs/bin"
   ];

   home.sessionVariables = {
     BROWSER = "librewolf";
     EDITOR = "nvim";
     VISUAL = "nvim";
     SOPS_EDITOR = "nvim";
     DOOMDIR = "${config.home.homeDirectory}/.config/doom";
   };

   programs.ssh = {
     enable = true;

     matchBlocks = {
       "github.com" = {
         hostname = "github.com";
         user = "git";
         identityFile = "${config.home.homeDirectory}/.ssh/github-nixos-fw13";
         identitiesOnly = true;
       };

       "rhel-test" = {
         hostname = "10.44.0.1";
         user = "rhel";
         identityFile = "${config.home.homeDirectory}/.ssh/rhel-test";
         identitiesOnly = true;
       };
     };
   };

   # Bootstrap Doom Emacs on fresh installs without making Doom itself a Nix
   # derivation. Nix installs Emacs and Doom's external dependencies, then this
   # activation step clones Doom and runs the first install only when missing.
   # Normal rebuilds skip Doom install, but refresh Doom's captured env so
   # GUI Emacs can see newly added Nix tooling such as Inkscape.
   home.activation.bootstrapDoomEmacs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
     set -eu

     export PATH="${config.home.homeDirectory}/.local/bin:${lib.makeBinPath [
       pkgs.coreutils
       pkgs.findutils
       pkgs.git
       pkgs.emacs-pgtk
       pkgs.ripgrep
       pkgs.fd
       pkgs.gcc
       pkgs.gnumake
       pkgs.cmake
       pkgs.pkg-config
       pkgs.texlive.combined.scheme-full
       pkgs.poppler-utils
       pkgs.inkscape
     ]}:$PATH"
     export DOOMDIR="${config.home.homeDirectory}/.config/doom"

     doom_emacs_dir="${config.home.homeDirectory}/.config/emacs"
     doom_bin="$doom_emacs_dir/bin/doom"
     need_install=0

     if [ -e "$doom_emacs_dir" ] && [ ! -d "$doom_emacs_dir/.git" ]; then
       echo "Doom bootstrap: $doom_emacs_dir exists but is not a git checkout; refusing to overwrite it."
       exit 1
     fi

     if [ ! -d "$doom_emacs_dir/.git" ]; then
       echo "Doom bootstrap: cloning Doom Emacs into $doom_emacs_dir"
       ${pkgs.git}/bin/git clone --depth 1 https://github.com/doomemacs/doomemacs "$doom_emacs_dir"
       need_install=1
     fi

     if [ ! -x "$doom_bin" ]; then
       echo "Doom bootstrap: $doom_bin is missing or not executable."
       exit 1
     fi

     if [ ! -d "$doom_emacs_dir/.local" ]; then
       need_install=1
     fi

     if [ "$need_install" = 1 ]; then
       echo "Doom bootstrap: running first-time doom install"
       "$doom_bin" install --config --env --install --hooks
     else
       echo "Doom bootstrap: Doom already installed; skipping doom install"
     fi

     echo "Doom bootstrap: refreshing Doom environment"
     "$doom_bin" env
   '';

   #LibreWolf Config
   programs.librewolf = {
     enable = true;
     profiles.default = {
       /* !Commented out to not accidentally nuke settings, but uncomment if it is your first build.
       settings = {
         # make sure password saving is enabled
         "signon.rememberSignons" = true;
  
         # prompt to save logins + allow autofill
         "signon.autofillForms" = true;
         "signon.formlessCapture.enabled" = true;
  
         # Send “dark mode preferred” to websites
         "layout.css.prefers-color-scheme.content-override" = 0;
  
         # optional: stop LibreWolf from wiping things on exit (often why it "won't save")
         "privacy.clearOnShutdown.cookies" = false;
         "privacy.clearOnShutdown.history" = false;
         "privacy.clearOnShutdown.sessions" = false;
  
         # optional: if you want it to remember site logins/sessions
         "privacy.clearOnShutdown.offlineApps" = false;
         "privacy.clearOnShutdown.siteSettings" = false;
  
        # Secure DNS: “Let LibreWolf choose”
        #
        # network.trr.mode meanings (relevant ones):
        # 0 = off by default, 1 = browser chooses/race, 2 = TRR first w/ fallback,
        # 3 = TRR only, 5 = completely disabled by choice. :contentReference[oaicite:2]{index=2}
        #
        # “Let browser decide” best matches 1 (race/choose).
        "network.trr.mode" = 0;
       }; */
  
       # 2. Install extensions declaratively
       extensions.packages = with pkgs.nur.repos.rycee.firefox-addons; [
         ublock-origin
         leechblock-ng
         clearurls
         return-youtube-dislikes
         darkreader
         keepassxc-browser
         # The next ones may or may not exist in rycee’s set by these exact names.
         # If they fail evaluation, see section 3 (how to find names / add missing).
         link-cleaner
         remove-youtube-s-suggestions
         youtube-shorts-block # youtube-shorts block (often named differently; see section 3)
       ];
     };
  };


   #Shell (fish)
   /*
   programs.fish = {
     enable = true;
   };
   */

   #Shell (zsh)
   programs.zsh = {
     enable = true;
     enableCompletion = true;
     autosuggestion.enable = true;
     syntaxHighlighting.enable = true;
     historySubstringSearch.enable = true;

   # optional but nice:
   history = {
     size = 10000;
     save = 10000;
     share = true;
   };

   initExtra = ''
      # Better completion menu
      zstyle ':completion:*' menu select

      # Accept autosuggestion with Right Arrow (keep this if you like)
      bindkey '^[[C' autosuggest-accept

      # Fish-like: type prefix, then Up/Down cycles matching history
      autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
      zle -N up-line-or-beginning-search
      zle -N down-line-or-beginning-search
      bindkey '^[[A' history-search-backward
      bindkey '^[[B' history-search-forward
    '';
   };

   programs.neovim = {
     enable = true;
   
     # If you're using init.lua / Lua plugins
     extraLuaConfig = ''
       vim.opt.termguicolors = true
   
       local function transparent()
         vim.api.nvim_set_hl(0, "Normal",      { bg = "none" })
         vim.api.nvim_set_hl(0, "NormalNC",    { bg = "none" })
         vim.api.nvim_set_hl(0, "EndOfBuffer", { bg = "none" })
         vim.api.nvim_set_hl(0, "SignColumn",  { bg = "none" })
         vim.api.nvim_set_hl(0, "NormalFloat", { bg = "none" })
         vim.api.nvim_set_hl(0, "FloatBorder", { bg = "none" })
       end
   
       transparent()
   
       vim.api.nvim_create_autocmd("ColorScheme", {
         callback = transparent,
       })
     '';
   };


   #wofi config
   programs.wofi = {
     enable = true;
     settings = {
       show = "drun";
       sort_order = "alphabetical";
     };
   };

   #Kitty Config
   programs.kitty = {
     enable = true;
   
     font = {
       name = "JetBrainsMono Nerd Font";
       size = 12.0;
     };
   
     settings = {
       adjust_line_height = "0";
       adjust_column_width = "0";
   
       # transparency
       background_opacity = "0.90";          # 0.0..1.0
       dynamic_background_opacity = "yes";
     };
   };

    gtk = {
    enable = true;

    theme = {
      name = "adw-gtk3-dark";
      package = pkgs.adw-gtk3;
    };

    iconTheme = {
      name = "Papirus-Dark";
      package = pkgs.papirus-icon-theme;
    };

    # optional cursor theme
    # cursorTheme = { name = "Adwaita"; package = pkgs.gnome-themes-extra; };

    gtk3.extraConfig = {
      "gtk-application-prefer-dark-theme" = 1;
    };

    gtk4.extraConfig = {
      "gtk-application-prefer-dark-theme" = 1;
    };
  };

  # This makes many GTK4/libadwaita apps prefer dark
  dconf.settings."org/gnome/desktop/interface" = {
    color-scheme = "prefer-dark";
    gtk-theme = "adw-gtk3-dark";
    icon-theme = "Papirus-Dark";
  };

  # Mako notifications. The default timeout is 0, which leaves
  # notifications visible until dismissed. ignore-timeout makes even
  # persistent app notifications expire after this timeout.
  xdg.configFile."mako/config".text = ''
    default-timeout=5000
    ignore-timeout=1
  '';

  #Services

  systemd.user.services.protonmail-bridge = {
    Unit = {
      Description = "Proton Mail Bridge";
      Wants = [ "network-online.target" ];
      After  = [ "network-online.target" ];
    };
  
    Service = {
      ExecStart = "${pkgs.protonmail-bridge}/bin/protonmail-bridge --noninteractive";
      Restart = "on-failure";
      RestartSec = 3;
  
      # Good hygiene
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
    };
  
    Install = {
      WantedBy = [ "default.target" ];
    };
  };
  
   xdg.configFile."waybar/power_menu.xml".text = ''
      <?xml version="1.0" encoding="UTF-8"?>
      <interface>
        <object class="GtkMenu" id="menu">
          <child>
            <object class="GtkMenuItem" id="suspend">
              <property name="label">Suspend</property>
            </object>
          </child>
          <child>
            <object class="GtkMenuItem" id="hibernate">
              <property name="label">Hibernate</property>
            </object>
          </child>
          <child>
            <object class="GtkMenuItem" id="shutdown">
              <property name="label">Shutdown</property>
            </object>
          </child>
          <child>
            <object class="GtkSeparatorMenuItem" id="delimiter1"/>
          </child>
          <child>
            <object class="GtkMenuItem" id="reboot">
              <property name="label">Reboot</property>
            </object>
          </child>
        </object>
      </interface>
      '';
}

