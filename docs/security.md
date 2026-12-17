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
| 6 | Planned internal networks could let VMs reach the host or the home LAN. | Lateral movement from a compromised service or the lab VM. | vmbr1/vmbr2 have no uplink and no host IP. Only OPNsense routes; lab and servers may reach the internet but never each other or the home LAN. | `pve_host/tasks/network.yml`, OPNsense thread |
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

## OPNsense

Scope: the OPNsense VM on Proxmox ([design](opnsense.md)). Checked on 2026-12-16 against
OPNsense 26.7 and Proxmox VE 9.3.1.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| O1 | Fresh install: `root`/`opnsense`, setup wizard, web UI on LAN with an anti-lockout rule. | Anyone on the first net owns the firewall. | Never booted with defaults: the first boot imports our config (random root password in SOPS, SSH keys only, wizard removed, anti-lockout off). | `tasks/bootstrap.yml`, `managed.xml.j2` |
| O2 | Default config puts LAN (DHCP server + IPv6 RA) on the first NIC, here the home LAN, if the import fails. | Rogue DHCP breaks the home network. | WAN NIC stays `link_down` until the console shows our config booted. No dnsmasq/DHCP at all. | `tasks/bootstrap.yml` |
| O3 | 26.7 image has known CVEs fixed in later patches (e.g. 26.7.7, 26.7.9, 26.7.11 advisories). | Known holes on day one. | Update to the latest patch right after bootstrap; `--tags upgrade` for later patches. | `tasks/upgrade.yml` |
| O4 | Image integrity. | Tampered image. | SHA-256 pinned from the checksum list, whose signature was verified with the release key. | `hosts.yml` → `opnsense_image` |
| O5 | Virtio NICs with hardware checksum/TSO/LRO offload. | Broken or dropped routed traffic (documented OPNsense/FreeBSD issue). | All three offloads disabled. | `managed.xml.j2` |
| O6 | Proxmox NIC firewall on a router VM. | Its MAC/IP filter drops forwarded traffic; two firewalls to debug. | Off on the OPNsense NICs only (it is the firewall). Other VMs keep it. | `tofu/stacks/opnsense` |
| O7 | WAN is a private net, so "Block private networks" would cut the home LAN off; turning it off widens WAN. | Home LAN reaches more than it should. | Off, but WAN only passes proxy, DNS, WireGuard, ping and management (SSH/UI) to the WAN address. Nothing is forwarded inward. Bogons stay blocked. | `managed.xml.j2` rules 100–111 |
| O8 | Web UI and SSH listen on every interface by default. | A compromised server or lab VM could attack the management plane. | Web UI (8443, HTTPS only) and SSH bound to WAN and VPN only, rules allow them from the home LAN and VPN, SSH keys only, console menu asks for a password. | `managed.xml.j2` |
| O9 | The lab net's Windows VM browses the internet. | A compromised VM pivots to home devices or services. | Lab may use DNS on the firewall and the internet only; home LAN, servers, VPN, proxy and firewall management blocked and logged. | rules 300–310, [lab](opnsense.md#lab-net) |
| O10 | Servers reaching home devices or the lab. | Lateral movement from a compromised service. | Servers may reach the firewall (DNS/proxy) and the internet only; RFC1918/CGNAT/link-local blocked and logged. | rules 200–220 |
| O11 | Reverse proxy runs as root (plugin default). | A Caddy bug = root on the firewall. | Accepted for now: as `www` Caddy can only bind ports ≥ 1024, which needs port forwards for 80/443. Caddy is a memory-safe Go binary, kept patched with the firewall, and only HTTP(S) is proxied; admin protocols go over WireGuard. Upgrade path: `DisableSuperuser` + ports 8080/8444 + port forwards. | `managed.xml.j2` |
| O12 | Proxy → backend TLS not verified, internal CA not widely trusted yet. | MITM inside the servers net; certificate warnings. | Accepted until step-ca: then ACME from step-ca and `tls_trust_pool`. Prefer HTTP backends meanwhile. | follow-up (ca thread) |
| O13 | WireGuard keys. | Leaked keys = access to servers and lab. | Server key in SOPS, peer private keys only on D.'s machines (`~/homelab/.secrets/wireguard`), one peer per device so one can be revoked. | `defaults/main.yml` |
| O14 | No QEMU guest agent on the firewall. | Proxmox can't freeze/shutdown cleanly via agent. | On purpose: the agent would let the host run commands inside the firewall. ACPI shutdown works. | accepted |
| O15 | Config drift from web UI edits. | Undocumented rules that the next deploy silently removes. | Managed parts are owned by the repo (documented); OPNsense keeps a backup before every change. | [opnsense.md](opnsense.md#how-it-is-managed) |
| O16 | Web UI root login without a second factor. | Stolen password = firewall. | **D.**: System → Access → Users → root → OTP seed (TOTP), then set the auth server to "Local + Timebased One Time Password". | manual |

## lab-win11 (stealth Windows 11 VM)

Scope: VM 620 on the lab net ([design](lab-win11.md)). Checked on 2026-12-16 against Proxmox
VE 9.3.1 (QEMU 11.1) and Windows 11 build 26300.9457.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| W1 | The VM browses the internet like any desktop. | A compromised Windows pivots to the home LAN, the servers or the host. | Lab net has no uplink and no host IP; OPNsense allows DNS and internet only, everything else blocked and logged (O9). Proxmox NIC firewall on. | `tofu/stacks/lab-win11`, OPNsense rules 300–310 |
| W2 | Host-to-guest channels (QEMU guest agent, SPICE, shared folders, clipboard). | Each is a path between Windows and the host. | None of them: no agent, no SPICE, no VirtIO drivers or services, no virtiofs. | `tofu/stacks/lab-win11` |
| W3 | Hiding the hypervisor needs QEMU `args`, which only root@pam can set. | Pressure to widen the API token. | Ansible sets them over root SSH (`qm set`); the token stays limited (finding 13). | `roles/lab_win11/tasks/main.yml` |
| W4 | The answer file holds the local password and D.'s product key in plain text. | Secrets left on the host or in `C:\Windows\Panther`. | Password from SOPS, key from `~/homelab/.secrets` (never in the repo). The answer CD and its folder are mode 600 and deleted after Setup; the first-logon script deletes Windows' copy of the answer file and the AutoLogon password; the log contains no secrets. | `roles/lab_win11` |
| W5 | Remote access (RDP, SSH) to a machine on an internet-facing net. | Password guessing or exploits from the internet or the lab net. | Nothing is forwarded to the lab net. RDP with NLA and SSH with keys only (no passwords), both limited to the admin VPN (10.99.0.0/24) in the Windows firewall too. | `templates/firstlogon.ps1.j2` |
| W6 | Automatic BitLocker device encryption on Windows 11 24H2+. | Recovery key saved nowhere (local account); a lost vTPM state would lock the disk. | Turned off in the answer file. The disk lives on the host's ZFS pool, which is the trust boundary anyway. | `templates/autounattend.xml.j2` |
| W7 | Hidden hypervisor = no Hyper-V enlightenments. | Slower timers/IPIs; Windows left VBS/Memory integrity off on this build. | Accepted: 6 vCPUs are plenty for a desktop. VBS can be turned on in Windows Security (nested Hyper-V works, host has `kvm_intel nested=1`), at the cost of speed and a visible Hyper-V. | accepted |
| W8 | Spoofed identity values are public in the repo. | Anyone reading the repo can recognise this VM. | Accepted: the disguise is aimed at software inside the VM, not at readers of the repo. | `hosts.yml` |
| W9 | Windows updates and Defender. | Unpatched desktop on the internet. | Windows Update and Defender stay on (defaults); the VM is not domain-joined and not managed by Ansible after install. | accepted |
| W10 | Snapshot `clean-install` and TPM/EFI state on the single SSD, no backups. | Disk loss loses the VM. | IaC reinstalls it unattended (finding 11). Keep personal data in it reproducible or synced elsewhere. | accepted |
| W11 | Extra firmware tables (SMBIOS file, ACPI SSDT) are loaded by QEMU running as root. | A tampered file changes what the guest firmware sees. | Generated/copied from the repo by Ansible into root-owned `/var/lib/homelab` (0644); the SSDT is compiled from the reviewed `.asl` source. | `roles/lab_win11/files` |
