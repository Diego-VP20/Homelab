# Current state

Last updated: 2026-12-22. What runs today, so the code in `tofu/` and `ansible/` can be checked against it.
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
- `vmbr0` on `eno1` (331i port 1). `vmbr1` (servers) and `vmbr2` (lab), `vmbr3` (dev): internal, no uplink, no host IP. The other NIC ports are unused.
- SSH keys only, Proxmox firewall on (SSH/8006/ping from the LAN only). See [security](security.md).
- API user `terraform@pve`, token `iac`, role `HomelabIaC` (least privilege).
- Images: Debian 13 and Ubuntu 26.04 cloud images (`local:import/…`, `tofu/stacks/base`) and the Debian 13 LXC template.
- VMs: 101 `opnsense` (firewall/router for vmbr1, vmbr2 and vmbr3). 110 `dc01` (AD DS, DNS, AD CS for `corp.dvpdev.me`, see [dc01](dc01.md)). 111 `ca` (step-ca, see [pki](pki.md)). 112 `keycloak` (Keycloak 26.8.3 SSO, `sso.corp.dvpdev.me`, see [sso](sso.md)). 113 `bastion` (SSH jump host, key + TOTP, see [bastion](bastion.md)). The lab net (620 `lab-win11`, the malware-analysis VM) gets internet only. 114 `dash` (Homepage dashboard, `home.corp.dvpdev.me`, see [dashboard](dashboard.md); API user `homepage@pve`, PVEAuditor, read-only).
- 115 `watch` (10.10.10.15): Pulse v6.11.0, live view of the Proxmox host and its VMs, https://pulse.corp.dvpdev.me. API user `pulse@pve`, read-only. See [pulse](pulse.md).
- 210 `dev` (10.20.0.10): D.'s Ubuntu 26.04 work machine with a desktop for agents, on its own net. See [dev](dev.md).
- 145 `mail` (10.10.10.45): Postfix + Dovecot, internal only, users from AD, submission 587 + IMAPS 993. Certificate from step-ca (ACME, renewed by certbot.timer). See [mail](mail.md).

## Internal CA (`ansible/roles/ca`)

- step-ca 0.31.0 on `ca` (10.10.10.11), ACME at `https://ca.corp.dvpdev.me/acme/acme/directory`, 7-day certificates.
- Offline root "dvpdev Homelab Root CA" trusted on the Proxmox host, every Debian VM and Caddy on OPNsense. Caddy gets its certificates from step-ca.

## Monitoring

- mon (VM 120, 10.10.10.20): Prometheus, Alertmanager, Loki, Grafana at https://grafana.corp.dvpdev.me.
  Every Debian VM pushes metrics and logs with Alloy. See [monitoring](monitoring.md).

## Services

- VM 140 `cloud` (10.10.10.40): Nextcloud 35.0.4, https://nextcloud.corp.dvpdev.me. VM 141 `wiki` (10.10.10.41): BookStack v26.12.1, https://bookstack.corp.dvpdev.me. Keycloak sign-in (AD groups hl-admins/hl-users) and mail via svc-nextcloud; local break-glass admins. See [cloud-wiki](cloud-wiki.md).

## k3s (`tofu/stacks/k3s`, `ansible/roles/k3s`)

- VMs 150 `k3s01` (server, 10.10.10.50) and 151 `k3s02` (agent, 10.10.10.51), k3s v1.37.3+k3s1, both Ready. Proxmox VM firewall on. See [k3s](k3s.md).
- D.'s kubeconfig in `~/homelab/.secrets/k3s/kubeconfig` (user `d`, valid to Dec 2027, renewed by deploy). No proxy routes for apps yet.

## GitLab, runner and OpenBao (`tofu/stacks/gitlab`, `tofu/stacks/openbao`)

- VMs 130 `git` (GitLab CE 19.6, https://gitlab.corp.dvpdev.me, registry `registry.corp.dvpdev.me`), 131 `runner` (GitLab Runner, rootless Podman), 132 `bao` (OpenBao 2.7; after a reboot `--limit openbao` unseals it). See [gitlab](gitlab.md).

## Domain `dvpdev.me`

- Registered at Namecheap, DNS on Cloudflare. No records. The AD domain `corp.dvpdev.me` is internal only.

## Open TODOs

- No backups by decision: the repo + age key are the recovery path.
- Services: see the reserved table in [conventions](conventions.md#reserved-addresses).
