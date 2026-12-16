# Security assessment: foundation

Scope: the Proxmox host, the automation (OpenTofu, Ansible, secrets) and the defaults every
VM inherits. Each service adds its own assessment in its PR (see [conventions](conventions.md)).
Checked on 2026-12-16 against Proxmox VE 9.3.1.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| 1 | SSH on the host accepted root **password** logins (`PermitRootLogin yes`, password auth on by default). | Password guessing from anything on the LAN. | Keys only: `PermitRootLogin prohibit-password`, `PasswordAuthentication no`. | `pve_host/tasks/security.yml` |
| 2 | Proxmox firewall **disabled**: web UI (8006), SSH and other host services open to every network the host touches. | Once VMs exist, anything bridged to `lan` can reach the host. | Datacenter firewall on, inbound policy DROP, allow SSH/8006/ping from 192.168.0.0/24 only. | `pve_host/tasks/security.yml` |
| 3 | API role `HomelabIaC` had `Sys.Modify`, `Sys.Console`, `Datastore.Allocate`, `Pool.Allocate`, `VM.Migrate`. | A leaked token could change host networking, open a host shell and manage storage. | Trimmed to VM/disk/image privileges. Image downloads use `Sys.AccessNetwork` instead of `Sys.Modify`. Role enforced on every deploy. | `pve_host/defaults/main.yml` |
| 4 | Old token `tofu@pve!provider` (role `TofuProvisioner`) still valid, secret in `~/.config/homelab/secrets.env`. | A second, forgotten credential. | User and role deleted by Ansible. Delete the old secrets file. | `pve_host/tasks/security.yml` |
| 5 | Web UI login for `root@pam` has no second factor. | A stolen root password gives full control. | **D.**: Datacenter → Permissions → Two Factor → add TOTP for root@pam (recovery keys into KeePassXC). | manual |
| 6 | Planned internal networks could let VMs reach the host or the home LAN. | Lateral movement from a compromised service or from malware in the lab. | vmbr1/vmbr2 have no uplink and no host IP. Only OPNsense routes, with lab → anything denied except the VPN. | `pve_host/tasks/network.yml`, OPNsense thread |
| 7 | Public repo holds the state and secrets. | Leaked infrastructure secrets. | State and plans encrypted by OpenTofu (AES-GCM, enforced). Other secrets in SOPS + age. gitleaks in CI. The age key exists only on D.'s machine + KeePassXC. | `tofu/stacks/_common/versions.tf`, `.sops.yaml` |
| 8 | Base images downloaded by "latest" URL. | Silent changes, supply-chain tampering. | Pinned dated build, verified by SHA-512 at download. | `hosts.yml` → `homelab_images` |
| 9 | VM defaults. | Weak defaults copied into every service. | UEFI + Secure Boot, SSH keys only, no root login, no password, automatic security updates, guest agent, NIC firewall (anti-spoofing ready). Tested on a throwaway VM. | `modules/debian-vms`, `roles/debian_base` |
| 10 | Provider talks to the API with `insecure = true` (self-signed certificate). | MITM on the LAN could capture the token. | Accepted for now (wired LAN, firewall on). Once step-ca runs, issue the host a certificate and drop `insecure`. | follow-up |
| 11 | No backups (by decision). | Disk loss = rebuild from code; data inside services is lost. | Recovery path is this repo + age key. Services keep data that matters reproducible or exportable. | accepted |
| 12 | The admin SSH key `~/.ssh/id_ed25519` on D.'s desktop opens root on the host and admin on every VM. | Desktop compromise = homelab compromise. | **D.**: make sure the key has a passphrase (`ssh-keygen -p -f ~/.ssh/id_ed25519`). | manual |
| 13 | Stealth lab settings need `args`, which only root@pam can set. | Pressure to give the API token root-level rights. | Lab thread sets them with Ansible over root SSH; the token stays limited. | lab thread |

Not changed, on purpose:
- iLO stays on the LAN (Shared Network Port), never exposed. Its own account handling is unchanged.
- Host package upgrades stay manual, because Proxmox upgrades should be watched:
  `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --tags upgrade`.
- The subscription popup patch stays. It only edits a UI JavaScript file.
