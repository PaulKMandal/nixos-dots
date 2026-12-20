# Usage: codex-remote-pair [DEVICE]
# Prints the public line for onion_authorized_clients (goes in the repo) and
# the private line for the phone's tor ClientOnionAuthDir (never commit it).
device="${1:-phone}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

openssl genpkey -algorithm x25519 -out "$tmp/key.pem" 2>/dev/null
priv="$(openssl pkey -in "$tmp/key.pem" -outform DER | tail -c 32 | base32 | tr -d '=')"
pub="$(openssl pkey -in "$tmp/key.pem" -pubout -outform DER | tail -c 32 | base32 | tr -d '=')"

hostname_file=/var/lib/tor/onion/codex-ssh/hostname
if onion="$(sudo cat "$hostname_file" 2>/dev/null)"; then
  onion="${onion%.onion}"
else
  onion="<ONION-ADDRESS-WITHOUT-.onion>"
  echo "(Onion service not running yet; fill the address in after the rebuild.)" >&2
fi

cat <<EOF
# --- Append to modules/remote-codex/onion_authorized_clients (public, commit it):
# $device
descriptor:x25519:$pub

# --- On $device, save as ~/.tor/auth/codex.auth_private (SECRET, do not commit):
$onion:descriptor:x25519:$priv
EOF
