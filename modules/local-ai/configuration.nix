{
  # The weights and the SenseNova runtime live here. Without this, the daily
  # cleanup deletes anything in /var/tmp that has gone unused for 30 days.
  systemd.tmpfiles.rules = [ "x /var/tmp/qwen4" "x /var/tmp/editlab" "x /var/tmp/my-models" ]
    ++ map (d: "d /var/tmp/qwen4/models/loras/${d} 0755 nix users -") [ "z-image" "flux-klein" "flux-klein-9b" "chroma" "sensenova" ]
    ++ [ "L /home/nix/LoRAs - - - - /var/tmp/qwen4/models/loras" ];
}
