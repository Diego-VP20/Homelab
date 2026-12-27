# Conventions

How this repo is laid out and how a service adds its piece. Read this before building a service.

## Layout

| Path | What |
| --- | --- |
| `ansible/group_vars/all/hosts.yml` | **Single source of truth**: networks, base images and every machine (VMID, IP, size). Read by Ansible and OpenTofu. |
| `ansible/group_vars/all/proxy.yml` | Reverse-proxy routes (`<name>.corp.dvpdev.me` to backend). |
| `ansible/group_vars/all/main.yml` | Timezone, domain, admin SSH keys. |
| `ansible/inventory.yml` | Groups only (`proxmox`, `debian`, later `windows`, `lab`). |
| `ansible/roles/<role>/` | One role per service, plus `pve_host` (the Proxmox host) and `debian_base` (every Debian VM). |
| `ansible/site.yml` | One play per service. |
| `tofu/stacks/<stack>/` | One OpenTofu root per service, each with its own encrypted state (`terraform.tfstate`, committed). `base` holds the shared images. |
| `tofu/stacks/_common/` | Provider, state encryption, variables. Symlinked into every stack. |
| `tofu/modules/debian-vms/` | Builds all Debian VMs of one service from `hosts.yml`. |
| `secrets.sops.yaml` | Repo secrets, encrypted with SOPS + age. |
| `docs/` | This page, [security](security.md), [state](STATE.md), [install](proxmox-install.md), [opnsense](opnsense.md), [lab-win11](lab-win11.md). |
| `docs/` | This page, [security](security.md), [state](STATE.md), [install](proxmox-install.md), [opnsense](opnsense.md), [pki](pki.md), [bastion](bastion.md), [dc01](dc01.md), [sso](sso.md), [monitoring](monitoring.md), [cloud-wiki](cloud-wiki.md), [dashboard](dashboard.md), [pulse](pulse.md). |

Separate stacks mean separate state files, so threads working on different services never
overwrite each other's state. Only one person or thread applies a given stack at a time.

## Networks and IP plan

| Net | Bridge | CIDR | Gateway / DNS | Purpose |
| --- | --- | --- | --- | --- |
| `lan` | vmbr0 (eno1) | 192.168.0.0/24 | 192.168.0.1 | Home LAN. Only the host, iLO and OPNsense's WAN leg. |
| `servers` | vmbr1 (no uplink, no host IP) | 10.10.10.0/24 | 10.10.10.1 (OPNsense; forwards `corp.dvpdev.me` to dc01). Windows members: 10.10.10.10 | All services. |
| `lab` | vmbr2 (no uplink, no host IP) | 10.66.0.0/24 | 10.66.0.1 (OPNsense) | Isolated malware-analysis VM. Internet only, never to `lan` or `servers`. |
| `dev` | vmbr3 (no uplink, no host IP) | 10.20.0.0/24 | 10.20.0.1 (OPNsense) | D.'s work machine. Internet and the reverse proxy, never `lan`, `servers` or `lab`. |
| admin VPN | WireGuard on OPNsense | 10.99.0.0/24 | | D.'s devices, to reach `servers` for SSH/Ansible. |

The Proxmox host has no address on vmbr1/vmbr2/vmbr3, so nothing on those nets can reach the host.
k3s keeps its default pod/service CIDRs (10.42.0.0/16, 10.43.0.0/16), which don't overlap.

Home LAN statics (192.168.0.2 to .31): .1 router, .2 iLO, .3 Proxmox, .4 OPNsense WAN, the rest free.

### VMIDs

- `servers`: VMID = 100 + last octet (10.10.10.10 is VMID 110).
- `dev`: VMID = 200 + last octet (10.20.0.10 is VMID 210).
- `lab`: VMID = 600 + last octet (10.66.0.20 is VMID 620).
- 9000 to 9099: templates (Windows). 9900 to 9999: throwaway tests, never committed.

### Reserved addresses

Reserve here first, then add the host to `hosts.yml` when it is built. Sizes are starting
points (disks are thin on ZFS). Keep 250 to 300 GB of the SSD actually free.

| Host | IP | VMID | OS | Service |
| --- | --- | --- | --- | --- |
| opnsense | 10.10.10.1, 10.66.0.1, 10.20.0.1, 192.168.0.4 | 101 | OPNsense | firewall, router, reverse proxy, WireGuard |
| dc01 | 10.10.10.10 | 110 | Windows Server Core | AD DS, DNS, AD CS |
| ca | 10.10.10.11 | 111 | Debian | step-ca |
| keycloak | 10.10.10.12 | 112 | Debian | Keycloak (served as `sso`, see [sso](sso.md)) |
| bastion | 10.10.10.13 | 113 | Debian | SSH bastion |
| dash | 10.10.10.14 | 114 | Debian | Homepage dashboard ([dashboard](dashboard.md)) |
| watch | 10.10.10.15 | 115 | Debian | Pulse, live view of Proxmox (route `pulse`, [pulse](pulse.md)) |
| mon | 10.10.10.20 | 120 | Debian | Prometheus, Grafana, Loki (7-day retention) |
| git | 10.10.10.30 | 130 | Debian | GitLab |
| runner | 10.10.10.31 | 131 | Debian | GitLab runner |
| bao | 10.10.10.32 | 132 | Debian | OpenBao |
| cloud | 10.10.10.40 | 140 | Debian | Nextcloud (route `nextcloud`) |
| wiki | 10.10.10.41 | 141 | Debian | BookStack wiki (route `bookstack`) |
| mail | 10.10.10.45 | 145 | Debian | Postfix + Dovecot (internal only) |
| k3s01, k3s02 | 10.10.10.50, .51 | 150, 151 | Debian | k3s |
| win11 | 10.10.10.60 | 160 | Windows 11 Ent. | optional domain-joined client |
| lab-win11 | 10.66.0.20 | 620 | Windows 11 Ent. | malware analysis: stealth Windows 11 (internet only) |
| dev | 10.20.0.10 | 210 | Ubuntu 26.04 | D.'s work machine ([dev](dev.md)) |

## Names and DNS

- Hostnames: short, lowercase, by function (`git`, `mon`); numbered when there are several
  (`dc01`, `k3s01`); `lab-` prefix on the lab net. FQDN: `<host>.corp.dvpdev.me`.
- AD domain `corp.dvpdev.me` (NetBIOS `CORP`), internal only: no public DNS records.
  dc01 is the authoritative DNS for `servers`.
- Service names: `<service>.corp.dvpdev.me` (e.g. `git`, `grafana`, `sso`), always through the
  reverse proxy.
- Proxmox tags on each VM: service name + net (set by the module).

## Reverse proxy and access from home

The home router can't route to 10.10.10.0/24, so home devices only ever talk to OPNsense at
192.168.0.4:

- Every service name resolves to 192.168.0.4 for home devices (OPNsense's DNS answers
  `corp.dvpdev.me`). Home machines send that zone to 192.168.0.4 with split DNS (e.g.
  `resolvectl domain` / NetworkManager `~corp.dvpdev.me`), since the router can't forward zones.
- Inside `servers` and over the admin VPN the same names resolve to 192.168.0.4 too (the
  firewall answers on all its addresses); once dc01 exists it serves them from AD DNS.
- The proxy (Caddy on OPNsense) terminates TLS and forwards to the backend. Certificates come
  from Let's Encrypt (one wildcard, Cloudflare DNS-01), so devices need nothing installed.
  Services that need their own certificate get it from step-ca, see [pki](pki.md).
- A service adds its route to `ansible/group_vars/all/proxy.yml`. The OPNsense role turns
  that list into Caddy sites and DNS records. Details: [opnsense](opnsense.md#reverse-proxy-how-a-service-registers).
- Admin access (SSH, Ansible, RDP) goes through WireGuard on OPNsense, never through the proxy.
  SSH into the servers net goes through the [bastion](bastion.md) (key + TOTP).
  SSH into the servers net goes through the [bastion](bastion.md) (key + TOTP).
- Nothing is port-forwarded on the home router.

## Secrets

- `secrets.sops.yaml` (encrypted with age, safe to commit) holds every repo secret as a flat
  `UPPER_SNAKE` key. `scripts/with-secrets` exports them as environment variables, so OpenTofu
  reads `TF_VAR_*` keys and Ansible uses `lookup('env', 'GITLAB_ROOT_PASSWORD')`.
  Prefix keys with the service. Edit with `mise exec -- sops secrets.sops.yaml`.
  New random value: `openssl rand -base64 32`.
- The age private key exists only in `~/.config/sops/age/keys.txt` on D.'s machine and as a
  copy in KeePassXC. Losing both means losing every repo secret and all state.
- The Proxmox API token lives only in `~/homelab/.secrets/proxmox.env` (not in the repo).
- OpenTofu state is encrypted by OpenTofu itself (AES-GCM, passphrase `TF_VAR_state_passphrase`
  from the SOPS file) and committed. Plans are encrypted too.
- gitleaks runs in CI. Never commit plaintext secrets, `.env` files or `.claude` files.

## VM and container templates

- **Debian 13 and Ubuntu 26.04 VMs** (`os` in `hosts.yml`): no template VM. `tofu/stacks/base` downloads the pinned, checksummed
  cloud image, and `modules/debian-vms` imports it per VM with cloud-init (static IP,
  user `admin` with D.'s SSH key, no password). Defaults: q35, UEFI + Secure Boot, CPU type
  `host`, virtio-scsi-single with discard, NIC firewall on, guest agent. Ansible's
  `debian_base` then installs the guest agent and automatic security updates, and locks SSH
  to keys only with no root login.
- **LXC**: the Debian 13 template is on the host (`pve_host`). Use
  `proxmox_virtual_environment_container` directly, unprivileged, no nesting unless needed.
  Prefer VMs for anything exposed.
- **Windows Server**: no template yet (dc01 is the only one). `tofu/stacks/dc01` downloads the
  pinned evaluation and VirtIO ISOs; `roles/dc01` installs unattended from an answer-file CD
  and manages the host over WinRM (HTTPS, admin VPN only). Build a sysprepped template (VM
  9000+) once a second Windows Server is needed. See [dc01](dc01.md).
- **Lab stealth VM** is not built from a template: e1000e NIC, SATA disk, no VirtIO, no guest
  agent, TPM + Secure Boot, 256 GB thin disk. The hidden-hypervisor and SMBIOS/disk/MAC spoofing
  `args` can only be set by root@pam, so the lab thread sets them with Ansible over root SSH
  (`qm set`), not through the API token.

## Adding a service (checklist for service threads)

1. **Security assessment first**: known issues of the software and setup, and how you fix
   them. Put the fixes in code and the assessment in your PR description.
2. Reserve or confirm the IP/VMID in the table above. Add the host to
   `ansible/group_vars/all/hosts.yml` with `service: <name>`.
3. Create the stack:
   ```bash
   mkdir tofu/stacks/<name> && ln -s ../_common/versions.tf ../_common/variables.tf tofu/stacks/<name>/
   ```
   A host that keeps data gets `data_disk_gb` in `hosts.yml` (second disk, mounted at `/srv` by
   `roles/data_disk`). Firewall the VM with `modules/vm-firewall` (see `tofu/stacks/cloud`).
   For Debian hosts, `main.tf` is just:
   ```hcl
   module "vms" {
     source  = "../../modules/debian-vms"
     service = "<name>"
   }
   ```
4. Add the host to the right group in `ansible/inventory.yml`, create `ansible/roles/<name>/`
   and add a play to `ansible/site.yml`.
5. Put secrets in `secrets.sops.yaml` and proxy routes in `ansible/group_vars/all/proxy.yml`.
   Metrics, dashboards and alerts: see [monitoring](monitoring.md#adding-your-service-convention).
6. Run `make plan STACK=<name>`, `make apply STACK=<name>`, `make deploy`. Commit the changed
   `tofu/stacks/<name>/terraform.tfstate` and `.terraform.lock.hcl` in the same PR.
7. Add a line to [STATE.md](STATE.md).

Git: branches `<type>/<description>` (never containing `claude`), Conventional Commits, no
attribution trailers. See [CONTRIBUTING.md](../CONTRIBUTING.md).
