{ lib, ... }:

# Remote access to Codex sessions over a Tor v3 onion service.
#
# Why Tor: the phone keeps Proton VPN as Android's "Always-on" VPN, so it
# cannot also hold a WireGuard tunnel. Termux runs `tor` as an ordinary app
# (no VPN slot), the laptop's onion service needs no inbound port, and it
# works from behind Proton/NAT on the laptop side too.
#
# Layers of protection:
#   1. Onion client authorization: without the phone's x25519 key the onion
#      descriptor cannot even be decrypted, so the service is unreachable.
#   2. sshd listens on 127.0.0.1 only (no firewall port is opened).
#   3. sshd is public-key only, user `nix` only.
#
# Both pieces stay off until their key files exist AND are git-tracked
# (flakes only see tracked files). See README.md for pairing.
let
  sshKeysFile = ./ssh_authorized_keys;
  onionClientsFile = ./onion_authorized_clients;

  readLines = file:
    builtins.filter (l: l != "" && !(lib.hasPrefix "#" l))
      (lib.splitString "\n" (builtins.readFile file));

  sshKeys = lib.optionals (builtins.pathExists sshKeysFile) (readLines sshKeysFile);
  onionClients = lib.optionals (builtins.pathExists onionClientsFile) (readLines onionClientsFile);

  enabled = sshKeys != [ ] && onionClients != [ ];
in
lib.mkIf enabled {
  services.openssh = {
    enable = true;
    openFirewall = false;
    listenAddresses = [ { addr = "127.0.0.1"; port = 22; } ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [ "nix" ];
      X11Forwarding = false;
      # Tor circuits can stall briefly; don't drop the session too eagerly.
      ClientAliveInterval = 30;
      ClientAliveCountMax = 6;
    };
  };

  users.users.nix.openssh.authorizedKeys.keys = sshKeys;

  # Tor itself is enabled in modules/tor/configuration.nix.
  services.tor.relay.onionServices.codex-ssh = {
    version = 3;
    map = [ { port = 22; target = { addr = "127.0.0.1"; port = 22; }; } ];
    authorizedClients = onionClients;
  };
}
