# Current state

Last updated: 2026-12-08. What runs today, so the code in `tofu/` and `ansible/` can be checked against it. No secrets here.

## Network (home LAN 192.168.0.0/24)

| Device | Address | Notes |
| --- | --- | --- |
| Proxmox host `pve` | 192.168.0.3 | Web UI `:8006`, SSH as root (key only) |
| iLO 5 | 192.168.0.2 | LAN only, never exposed |

- The router's DNS has rebind protection: public names pointing to 192.168.x.x don't resolve at home.
- Remote access is through Tailscale (subnet route for the LAN). Nothing is port-forwarded.

## Proxmox host (`ansible/roles/pve_host`)

- Proxmox VE 9.3 on Debian 13, `pve-no-subscription` repo; enterprise and Ceph repos disabled.
- The 1 TB SSD is a ZFS `rpool` (storages `local` and `local-zfs`). It can become a mirror with `zpool attach` when a second SSD arrives.
- ZFS ARC limited to 16 GiB. Timezone Europe/Zurich. Subscription popup hidden (re-run `make deploy` after updates).
- `vmbr0` on `eno1` (331i port 1). The other NIC ports are unused.

## Domain `dvpdev.me`

- Registered at Namecheap, DNS on Cloudflare.
- No records managed yet; the OpenTofu Cloudflare provider is configured for future use.

## Open TODOs

- Backups (vzdump or PBS), not only on the same SSD.
- Planned workloads: GitLab, mail relay, Windows VMs, Jellyfin.
