{ pkgs, ... }:

let
  # Persistent Codex sessions in tmux, attachable from the laptop or over SSH.
  #   codex-rc                 attach/create session "main" (cwd)
  #   codex-rc NAME [ARGS..]   attach/create "codex-NAME"; ARGS go to codex
  #   codex-rc ls              list Codex sessions
  # When Codex exits the session drops to a shell, so `codex resume` works.
  codexRc = pkgs.writeShellApplication {
    name = "codex-rc";
    runtimeInputs = [ pkgs.tmux pkgs.coreutils pkgs.gnugrep ];
    text = ''
      if [ "''${1:-}" = "ls" ]; then
        tmux list-sessions -F '#{session_name}  #{?session_attached,(attached),}  #{pane_current_path}' 2>/dev/null \
          | grep '^codex-' || echo "No Codex sessions."
        exit 0
      fi

      name="codex-''${1:-main}"
      [ $# -gt 0 ] && shift

      if ! tmux has-session -t "=$name" 2>/dev/null; then
        cmd="codex"
        for arg in "$@"; do cmd="$cmd $(printf '%q' "$arg")"; done
        tmux new-session -d -s "$name" -c "$PWD" "$cmd; exec \''${SHELL:-zsh} -l"
        # Touch scrolling in Termux and friends.
        tmux set-option -t "$name" mouse on
      fi

      if [ -n "''${TMUX:-}" ]; then
        exec tmux switch-client -t "=$name"
      fi
      exec tmux attach-session -t "=$name"
    '';
  };

  # Generates an onion client-auth keypair for one device.
  codexRemotePair = pkgs.writeShellApplication {
    name = "codex-remote-pair";
    runtimeInputs = [ pkgs.openssl pkgs.coreutils ];
    text = builtins.readFile ./pair-onion-client.sh;
  };
in
{
  home.packages = [ codexRc codexRemotePair ];
}
