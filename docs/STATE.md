# Current state

Last updated: 2026-12-16. What runs today, so the code in `tofu/` and `ansible/` can be checked against it.
The target design is in [conventions](conventions.md). No secrets here.

## Network (home LAN 192.168.0.0/24)

| Device | Address | Notes |
| --- | --- | --- |
| Proxmox host `pve` | 192.168.0.3 | Web UI `:8006`, SSH as root (key only) |
| iLO 5 | 192.168.0.2 | LAN only, never exposed |
| OPNsense (VM 101) WAN | 192.168.0.4 | Reverse proxy, DNS for `corp.dvpdev.me`, WireGuard; web UI `:8443`. See [opnsense](opnsense.md) |

- The router's DNS has rebind protection: public names pointing to 192.168.x.x don't resolve at home.
- Remote access is through Tailscale (subnet route for the LAN). Nothing is port-forwarded.

## Proxmox host (`ansible/roles/pve_host`)

- Proxmox VE 9.3 on Debian 13, `pve-no-subscription` repo; enterprise and Ceph repos disabled.
- The 1 TB SSD is a ZFS `rpool` (storages `local` and `local-zfs`). It can become a mirror with `zpool attach` when a second SSD arrives.
- ZFS ARC limited to 16 GiB. Timezone Europe/Zurich. Subscription popup hidden (re-run `make deploy` after updates).
- `vmbr0` on `eno1` (331i port 1). `vmbr1` (servers) and `vmbr2` (lab): internal, no uplink, no host IP. The other NIC ports are unused.
- SSH keys only, Proxmox firewall on (SSH/8006/ping from the LAN only). See [security](security.md).
- API user `terraform@pve`, token `iac`, role `HomelabIaC` (least privilege).
- Images: Debian 13 cloud image (`local:import/…`, `tofu/stacks/base`) and the Debian 13 LXC template.
- VMs: 101 `opnsense` (firewall/router for vmbr1 and vmbr2). The lab net (stealth Windows 11 VM, later) gets internet only.
- 145 `mail` (10.10.10.45): Postfix + Dovecot, internal only, users from AD. Not deployed yet (waits for dc01). See [mail](mail.md).

## Domain `dvpdev.me`

- Registered at Namecheap, DNS on Cloudflare. No records. The AD domain `corp.dvpdev.me` is internal only.

## Open TODOs

- No backups by decision: the repo + age key are the recovery path.
- Services: see the reserved table in [conventions](conventions.md#reserved-addresses).
