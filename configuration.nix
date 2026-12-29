# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, inputs, ... }:

let
  wrapChromiumBrowser = name: package: binary:
    pkgs.symlinkJoin {
      inherit name;
      paths = [ package ];
      buildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/${binary} \
          --add-flags "--proxy-server=direct://" \
          --add-flags "--proxy-bypass-list=*" \
          --add-flags "--disable-quic"
      '';
    };

  chromiumDirect = wrapChromiumBrowser "chromium-direct" pkgs.chromium "chromium";
  braveDirect = wrapChromiumBrowser "brave-direct" pkgs.brave "brave";

  protonPkgs = inputs.nixpkgs-protonvpn.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  protonvpnGui = protonPkgs.proton-vpn;
  protonvpnCli = protonPkgs.proton-vpn-cli;
  # Country the login auto-connect picks the fastest server in.
  protonvpnCountry = "US";
in
{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./modules/kernel-fixes/amdgpu-aux-bounds.nix
      ./storage.nix
      ./modules/secrets.nix
      ./modules/wireguard.nix
      ./modules/tor/configuration.nix
      ./modules/remote-codex/configuration.nix
      ./modules/virtualization/configuration.nix
      ./modules/cac/configuration.nix
      ./modules/power/configuration.nix
      ./modules/zed/configuration.nix
      ./modules/local-ai/configuration.nix
      #./modules/syncthing/configuration.nix #Currently borked
      ./options.nix
    ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Make sure nouveau never binds the card
  boot.blacklistedKernelModules = [ "nouveau" ];
  boot.kernelParams = [
    "modprobe.blacklist=nouveau"
    "nouveau.modeset=0"
    # Radeon 890M (gfx1150): long ROCm jobs can wedge the MES scheduler and force
    # full GPU resets (seen 2026-12-28, kernel 6.18.59). Commonly
    # suggested, but a second hang happened with it active.
    "amdgpu.cwsr_enable=0"
  ];

  networking.hostName = "nixos"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;

  # WireGuard is built into NetworkManager. Keep the OpenVPN plugin available
  # if Proton VPN falls back to OpenVPN; select WireGuard in Proton VPN itself.
  networking.networkmanager.plugins = with pkgs; [
    networkmanager-openvpn
  ];

  # Proton VPN / WireGuard policy routing can fail with strict reverse-path filtering.
  networking.firewall.checkReversePath = "loose";

  # Proton VPN auto-connect on ANY login (console/TTY, SSH, or Sway).
  #
  # The official CLI does the connecting, because it works without a desktop.
  # It is a short-lived command: it hands the WireGuard connection to
  # NetworkManager and exits, so the connection stays up afterwards.
  # The CLI refuses to run while the GUI app is open, so this runs first and
  # the GUI (Sway only) starts after it and simply shows the existing
  # connection. Keep the GUI's own "Connect at app startup" OFF, otherwise it
  # tears down and redoes this connection every time Sway starts.
  # One-time setup: `protonvpn signin` (with the GUI closed).
  systemd.user.services.protonvpn-autoconnect = {
    description = "Connect Proton VPN at login";
    wantedBy = [ "default.target" ];
    path = [ protonvpnCli pkgs.networkmanager pkgs.gnugrep pkgs.systemd ];
    script = ''
      # If the GUI is already open it is in charge (the CLI cannot run beside it).
      if busctl --user list --no-legend | grep -q '^proton\.vpn\.app\.gtk '; then
        exit 0
      fi
      # Wait for a usable network; fail (and retry later) if there is none.
      nm-online -q -t 30
      if protonvpn status | grep -q 'Status: Connected'; then
        echo "Proton VPN already connected."
        exit 0
      fi
      protonvpn connect --country ${protonvpnCountry}
      # The CLI can exit 0 after printing an error (e.g. not signed in), so
      # verify, and fail so systemd retries / `systemctl --user status` shows it.
      protonvpn status | grep -q 'Status: Connected'
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      # Offline at login (no Wi-Fi yet, hotel portal, ...): keep retrying.
      Restart = "on-failure";
      RestartSec = 30;
    };
    unitConfig.StartLimitIntervalSec = 0;
  };

  # In Sway, also launch the GUI minimized to the tray, after the connection
  # attempt above, and after Waybar so the tray icon has somewhere to go.
  systemd.user.services.protonvpn-app = {
    description = "Proton VPN app (tray)";
    wantedBy = [ "sway-session.target" ];
    partOf = [ "sway-session.target" ];
    after = [ "sway-session.target" "waybar.service" "protonvpn-autoconnect.service" ];
    serviceConfig = {
      ExecStart = "${protonvpnGui}/bin/protonvpn-app";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # CUPS / printer support. This enables local printing, common open printer
  # drivers, driverless network discovery, IPP-over-USB, and the GTK printer UI.
  services.printing = {
    enable = true;
    drivers = with pkgs; [
      cups-filters
      gutenprint
      hplip
      brlaser
    ];
  };

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };

  services.ipp-usb.enable = true;
  programs.system-config-printer.enable = true;

  # Set your time zone.
  time.timeZone = "America/Chicago";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.nix = {
    isNormalUser = true;
    description = "Nix";
    extraGroups = [ "networkmanager" "wheel" "audio" "video" "input" "adbusers" ];
    packages = with pkgs; [];
  };

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  nix.settings.experimental-features = ["nix-command" "flakes"];

  xdg.portal = {
     enable = true;
     wlr.enable = true;
     # Pick the shared output from a menu instead of clicking on it, so a
     # headless output can be chosen too. lecnotes-chooser puts the hidden
     # lecture screen of `lecnotes present` first, in window lists as well,
     # and passes the list through unchanged otherwise.
     wlr.settings.screencast = {
       chooser_type = "dmenu";
       chooser_cmd = "${pkgs.python3}/bin/python3 /home/nix/Projects/lecture-notes/bin/lecnotes-chooser ${pkgs.wofi}/bin/wofi -d -p 'Share which output?'";
     };
     extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };
  
  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;
  # Blueman provides graphical pairing and device management under Sway.
  services.blueman.enable = true;
  services.pipewire = {
     enable = true;
     pulse.enable = true;
     alsa.enable = true;
     jack.enable = false;
  };
  security.rtkit.enable = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
     home-manager
     git
     neovim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
     wget
     sway
     rofi
     #firefox
     kitty
     wofi
     mako
     grim slurp
     wl-clipboard
     polkit_gnome
     pavucontrol
     mpv

     tmux
     # GrapheneOS / Android flashing and troubleshooting.
     # android-tools provides adb and fastboot for the CLI installer.
     android-tools
     # The WebUSB installer needs a Chromium-based browser; Firefox/LibreWolf do not work for it.
     chromiumDirect
     braveDirect
     curl
     libarchive # bsdtar, used by the GrapheneOS CLI install guide on Linux
     openssh    # ssh-keygen -Y verify for factory image signatures
     unzip
     usbutils   # lsusb for USB/fastboot troubleshooting

     networkmanagerapplet
     protonvpnGui  # GUI: protonvpn-app
     protonvpnCli  # CLI: protonvpn signin / connect / status / disconnect
     wireguard-tools
     python3
     protonmail-bridge
     protonmail-bridge-gui
     thunderbird
     keepassxc
     libsecret # secret-tool; useful for Secret Service/keyring debugging
     glib      # gsettings; useful for Chromium/GNOME proxy debugging
     seahorse  # GUI keyring manager
     xfce.thunar
     veracrypt
     libreoffice
     hunspell
     hunspellDicts.en_US
     pciutils
     ripgrep
     #waterfox #Not working
     xdg-utils
     zed-editor
     inputs.nixpkgs-signal.legacyPackages.${pkgs.system}.signal-desktop
     gnome-disk-utility
     gparted
     cryptsetup
     lvm2
     tree

     sirikali
     #SiriKali filesystem backends
     cryfs
     securefs
     encfs
     sshfs
     fscrypt-experimental
     fscryptctl

     #Needed for yubikey use (ykchalresp) with 3rd party apps.
     yubikey-personalization
     ykfde-open
     yubioath-flutter      # Yubico Authenticator GUI
     yubikey-manager       # ykman CLI
     yubico-piv-tool       # PIV/smartcard tooling

     gnupg

     kdePackages.kdenlive

  ];

  # Thunderbolt / USB4 dock authorization.
  services.hardware.bolt.enable = true;

  #Needed for non-root use of yubikey tools (e.g. ykchalresp)
  services.udev.packages = with pkgs; [
    yubikey-personalization
    libfido2
  ];

  #needed for fuse mounts (SiriKali)
  programs.fuse.userAllowOther = true;

  environment.variables.EDITOR = "nvim";

  #Enable fish
  programs.fish.enable = false;

  #Enable zsh
  programs.zsh.enable = true;

  # ensures /etc/shells contains fish
  environment.shells = with pkgs; [ zsh ];

  # set for your user (replace nix with your username if different)
  users.users.nix.shell = pkgs.zsh;

  #-----Thunar stuff-----
  programs.thunar.enable = true;

  # If you're not running full XFCE, you usually want this so settings persist:
  programs.xfconf.enable = true;

  # Mount/trash/network integration + thumbnails:
  services.gvfs.enable = true;
  services.tumbler.enable = true;
  # Its helper once unpacked a big animated picture into 80 GB of RAM and all the swap. With a
  # limit, such a file just gets no preview.
  systemd.user.services.tumblerd = {
    overrideStrategy = "asDropin";
    serviceConfig = { MemoryMax = "3G"; MemorySwapMax = "0"; OOMPolicy = "continue"; };
  };

  # For mounting removable media (often needed with Thunar + gvfs):
  services.udisks2.enable = true;
  # vault-mount unlocks the vault with the YubiKey. Without this, udiskie and Thunar see
  # its encrypted image appear and ask for a password too.
  services.udev.extraRules = ''
    SUBSYSTEM=="block", KERNEL=="loop*", ATTR{loop/backing_file}=="/home/nix/Documents/vault.img", ENV{UDISKS_IGNORE}="1"
    SUBSYSTEM=="block", ENV{DM_NAME}=="vault", ENV{UDISKS_IGNORE}="1"
  '';

  # Authorization prompts (mounting, etc.):
  security.polkit.enable = true;
  #----------------------


  # Use NVIDIA proprietary driver
  #services.xserver.videoDrivers = [ "nvidia" ];

  #hardware.nvidia = {
  #  modesetting.enable = true;  # needed for modern Wayland/DRM path
  #  open = false;               # start with proprietary kernel module
  #};

  hardware.graphics = {
    enable = true;
    enable32Bit=true;
  };

  fonts = {
     enableDefaultPackages = true;
     fontconfig.defaultFonts = {
       sansSerif = [ "Noto Sans" ];
       serif     = [ "Noto Serif" ];
       monospace = [ "JetBrainsMono Nerd Font" ];
     };
   };

fonts.packages = with pkgs; [
  noto-fonts
  noto-fonts-color-emoji
  nerd-fonts."jetbrains-mono"
];

  # Power, charging, and lid policy live in modules/power/configuration.nix.
  # AC/docked lid-close remains awake.

  # Secret Service/keyring support for Chromium-family browsers.
  # PAM should unlock the login keyring at login so Chromium/Brave do not hang
  # or prompt later when they try to use org.freedesktop.secrets.
  services.gnome.gnome-keyring.enable = true;
  programs.seahorse.enable = true;

  security.pam.services.login.enableGnomeKeyring = true;
  #SysRq for debugging/dumping tasks
  boot.kernel.sysctl."kernel.sysrq" = 1;

  #Config for logs
  services.journald.extraConfig = ''
  Storage=persistent
  SystemMaxUse=1G
  '';

  #Syncthing service
  services.syncthing = {
    enable = true;

    # Run it as your user so it can read/write your home dirs
    user = "nix";
    group = "users";

    # Where Syncthing stores its config/index
    dataDir = "/home/nix/.config/syncthing";
    configDir = "/home/nix/.config/syncthing";

    # Optional: pin GUI to LAN only (recommended)
    guiAddress = "127.0.0.1:8384";

    # Optional: pre-declare folders/devices in Nix (you can also do it in the web UI)
    # settings = { };
  };

  # Networking: open ports on the firewall
  networking.firewall.allowedTCPPorts = [
    8384  # Web UI (only needed if guiAddress is not localhost, or if you want LAN access)
    22000 # Sync
  ];
  networking.firewall.allowedUDPPorts = [
    22000 # QUIC (optional but useful)
    21027 # Local discovery
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
   programs.gnupg.agent = {
     enable = true;
     enableSSHSupport = true;
     pinentryPackage = pkgs.pinentry-qt;
   };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  # services.openssh.enable = true;


  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.11"; # Did you read the comment?

}
