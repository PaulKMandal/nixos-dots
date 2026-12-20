# Remote Codex (SSH over a private Tor onion service)

Codex runs in tmux on the laptop; the phone attaches over SSH through a Tor
onion service. The phone keeps Proton VPN as its Android Always-on VPN:
Termux runs `tor` as a normal process, so it doesn't need a VPN slot.

Nothing listens until both key files below exist **and are `git add`ed**
(flakes ignore untracked files).

## Daily use

```sh
codex-rc                # attach/create session "main" in the cwd
codex-rc work -m o3     # session "codex-work"; extra args go to codex
codex-rc ls             # list sessions
```

Start sessions this way on the laptop, and attach to the same ones from the
phone. Detach with `C-b d`. When Codex exits, the session drops to a shell,
so `codex resume` still works there.

## One-time pairing

1. **Phone (Termux, from F-Droid):**
   ```sh
   pkg install openssh tor netcat-openbsd
   ssh-keygen -t ed25519 -f ~/.ssh/codex
   cat ~/.ssh/codex.pub
   ```
2. **Laptop:** put that public key in `modules/remote-codex/ssh_authorized_keys`.
3. **Laptop:** run `codex-remote-pair phone`. Put the `descriptor:x25519:…` line
   in `modules/remote-codex/onion_authorized_clients`, and keep the private
   line for step 5.
4. **Laptop:** `git add modules/remote-codex/{ssh_authorized_keys,onion_authorized_clients}`,
   rebuild, then `sudo cat /var/lib/tor/onion/codex-ssh/hostname`.
5. **Phone:**
   ```sh
   mkdir -p ~/.tor/auth && chmod 700 ~/.tor/auth
   # <onion-without-.onion>:descriptor:x25519:<private>
   echo 'abc…xyz:descriptor:x25519:PRIV' > ~/.tor/auth/codex.auth_private
   chmod 600 ~/.tor/auth/codex.auth_private
   printf 'SocksPort 9050\nClientOnionAuthDir %s/.tor/auth\n' "$HOME" > ~/.torrc
   cat >> ~/.ssh/config <<'EOF'
   Host codex
     HostName abc…xyz.onion
     User nix
     IdentityFile ~/.ssh/codex
     ProxyCommand nc -X 5 -x 127.0.0.1:9050 %h %p
     ServerAliveInterval 30
     RequestTTY yes
     RemoteCommand codex-rc
   EOF
   ```
6. **Connect:** `tor -f ~/.torrc &` (wait for "Bootstrapped 100%"), then
   `ssh codex`. To pick a different session, run `ssh codex -t codex-rc ls`.

## Notes

- Mosh can't run over Tor (it needs UDP), so expect some typing lag. That's
  fine for prompting Codex.
- If the laptop is asleep, you can't reach it. Idle-sleep only happens on
  battery, and on AC with the lid closed the laptop stays awake.
- To revoke a phone, remove its lines from both files and rebuild.
- The onion private key lives in `/var/lib/tor/onion/codex-ssh/`. Delete that
  directory to rotate the address.
