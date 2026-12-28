{
  # The weights and the SenseNova runtime live here. Without this, the daily
  # cleanup deletes anything in /var/tmp that has gone unused for 30 days.
  systemd.tmpfiles.rules = [ "x /var/tmp/qwen4" ];
}
