#!/usr/bin/env bash
# Collects the automation secrets into ~/.config/homelab/secrets.env (mode 600).
# Input is hidden and never printed. Re-run any time; empty input keeps the old value.
set -euo pipefail
F=${HOMELAB_SECRETS:-$HOME/.config/homelab/secrets.env}
mkdir -p "$(dirname "$F")" && chmod 700 "$(dirname "$F")"
touch "$F" && chmod 600 "$F"

ask() { # name, prompt, secret(1/0)
  local cur val
  cur=$(set +u; . "$F"; printf '%s' "${!1}")
  if [ "$3" = 1 ]; then read -rsp "$2${cur:+ [set, Enter keeps]}: " val; echo
  else read -rp "$2${cur:+ [$cur]}: " val; fi
  val=${val:-$cur}
  { grep -v "^$1=" "$F" || true; printf '%s=%q\n' "$1" "$val"; } > "$F.tmp"
  mv "$F.tmp" "$F" && chmod 600 "$F"
}

echo "== Cloudflare (dash.cloudflare.com) =="
ask CLOUDFLARE_ACCOUNT_ID  "Account ID (right sidebar on the dvpdev.me overview)" 0
ask CLOUDFLARE_ZONE_ID     "Zone ID of dvpdev.me (same sidebar)" 0
ask CLOUDFLARE_API_TOKEN   "API token for OpenTofu (Zone DNS Edit)" 1
echo "== OpenTofu state encryption =="
ask TF_STATE_PASSPHRASE    "State passphrase (the state is public but encrypted: use 6+ random words, keep it in your password manager)" 1

echo "Saved to $F (values not shown). The Proxmox token is added by scripts/pve-tofu-token.sh."
