#!/usr/bin/env bash
# Creates the Proxmox user tofu@pve with a limited role and an API token for OpenTofu,
# and stores the token in the secrets file. The token secret is never printed.
# Needs SSH as root to the Proxmox host. Safe to re-run (skips what exists).
set -euo pipefail
PVE=${PVE:-root@192.168.0.10}
F=${HOMELAB_SECRETS:-$HOME/.config/homelab/secrets.env}

PRIVS="Datastore.AllocateSpace,Datastore.AllocateTemplate,Datastore.Audit,Sys.Audit,SDN.Use,\
VM.Allocate,VM.Audit,VM.Clone,VM.Config.CPU,VM.Config.Disk,VM.Config.Memory,VM.Config.Network,\
VM.Config.Options,VM.PowerMgmt"

if grep -q '^PROXMOX_VE_API_TOKEN=.' "$F" 2>/dev/null; then
  ssh "$PVE" pveum role modify TofuProvisioner --privs "$PRIVS"
  echo "Token already in $F; role privileges refreshed."; exit 0
fi

secret=$(ssh "$PVE" bash -s -- "$PRIVS" <<'EOF'
set -euo pipefail
pveum role add TofuProvisioner --privs "$1" 2>/dev/null || pveum role modify TofuProvisioner --privs "$1"
pveum user add tofu@pve --comment "OpenTofu (Homelab repo)" 2>/dev/null || true
pveum acl modify / --users tofu@pve --roles TofuProvisioner
pveum user token remove tofu@pve provider 2>/dev/null || true
pveum user token add tofu@pve provider --privsep 0 --output-format json \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["value"])'
EOF
)
mkdir -p "$(dirname "$F")" && touch "$F" && chmod 600 "$F"
printf 'PROXMOX_VE_API_TOKEN=%q\n' "tofu@pve!provider=$secret" >> "$F"
echo "Token tofu@pve!provider created and saved to $F."
