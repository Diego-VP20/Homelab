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
| 6 | Planned internal networks could let VMs reach the host or the home LAN. | Lateral movement from a compromised service or the lab VM. | The internal bridges have no uplink and no host IP, not even an IPv6 link-local one. Only OPNsense routes; lab and servers may reach the internet but never each other or the home LAN. | `pve_host/tasks/network.yml`, OPNsense thread |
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
| O9 | The lab net runs live malware with internet access. | It pivots to home devices or services, maps the servers through our DNS, or attacks others from our address. | Internet only: home LAN, servers, VPN and the whole firewall (DNS included) blocked and logged, and so are outbound SMTP, SMB, RDP, SSH and Telnet. Residual: malware can still reach its own servers over other ports; pull the virtual cable if that matters. | rules 301–315, [lab](opnsense.md#lab-net) |
| O10 | Servers reaching home devices or the lab. | Lateral movement from a compromised service. | Servers may reach the firewall (DNS/proxy) and the internet only; RFC1918/CGNAT/link-local blocked and logged. | rules 200–220 |
| O11 | Reverse proxy runs as root (plugin default). | A Caddy bug = root on the firewall. | Accepted for now: as `www` Caddy can only bind ports ≥ 1024, which needs port forwards for 80/443. Caddy is a memory-safe Go binary, kept patched with the firewall, and only HTTP(S) is proxied; admin protocols go over WireGuard. Upgrade path: `DisableSuperuser` + ports 8080/8444 + port forwards. | `managed.xml.j2` |
| O12 | Proxy → backend TLS not verified, internal CA not widely trusted yet. | MITM inside the servers net; certificate warnings. | Accepted until step-ca: then ACME from step-ca and `tls_trust_pool`. Prefer HTTP backends meanwhile. | follow-up (ca thread) |
| O13 | WireGuard keys. | Leaked keys = access to servers and lab. | Server key in SOPS, peer private keys only on D.'s machines (`~/homelab/.secrets/wireguard`), one peer per device so one can be revoked. | `defaults/main.yml` |
| O14 | No QEMU guest agent on the firewall. | Proxmox can't freeze/shutdown cleanly via agent. | On purpose: the agent would let the host run commands inside the firewall. ACPI shutdown works. | accepted |
| O15 | Config drift from web UI edits. | Undocumented rules that the next deploy silently removes. | Managed parts are owned by the repo (documented); OPNsense keeps a backup before every change. | [opnsense.md](opnsense.md#how-it-is-managed) |
| O16 | Web UI root login without a second factor. | Stolen password = firewall. | **D.**: System → Access → Users → root → OTP seed (TOTP), then set the auth server to "Local + Timebased One Time Password". | manual |

## lab-win11 (malware-analysis VM)

Scope: VM 620 on the lab net ([design](lab-win11.md)). Checked on 2026-12-16 against Proxmox
VE 9.3.1 (QEMU 11.1) and Windows 11 build 26300.9457.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| W1 | The VM runs live malware and has internet access (on purpose). | It pivots to the home LAN, the servers or the host. | Lab net has no uplink and no host IP; OPNsense allows the internet only, everything else blocked and logged (O9). Proxmox NIC firewall on. Off unless someone starts it. | `tofu/stacks/lab-win11`, OPNsense rules 301–315 |
| W2 | Host-to-guest channels (QEMU guest agent, SPICE, shared folders, clipboard). | Each is a path between Windows and the host. | None of them: no agent, no SPICE, no VirtIO drivers or services, no virtiofs. | `tofu/stacks/lab-win11` |
| W3 | Hiding the hypervisor needs QEMU `args`, which only root@pam can set. | Pressure to widen the API token. | Ansible sets them over root SSH (`qm set`); the token stays limited (finding 13). | `roles/lab_win11/tasks/main.yml` |
| W4 | The answer file holds the local password and D.'s product key in plain text. | Secrets left on the host or in `C:\Windows\Panther`. | Password from SOPS, key from `~/homelab/.secrets` (never in the repo). The answer CD and its folder are mode 600 and deleted after Setup; the first-logon script deletes Windows' copy of the answer file and the AutoLogon password; the log contains no secrets. | `roles/lab_win11` |
| W5 | Remote access (RDP, SSH) to a machine on an internet-facing net. | Password guessing or exploits from the internet or the lab net. | Nothing is forwarded to the lab net. RDP with NLA and SSH with keys only (no passwords), both limited to the admin VPN (10.99.0.0/24) in the Windows firewall too. | `templates/firstlogon.ps1.j2` |
| W6 | Automatic BitLocker device encryption on Windows 11 24H2+. | Recovery key saved nowhere (local account); a lost vTPM state would lock the disk. | Turned off in the answer file. The disk lives on the host's ZFS pool, which is the trust boundary anyway. | `templates/autounattend.xml.j2` |
| W7 | Hidden hypervisor = no Hyper-V enlightenments. | Slower timers/IPIs. VBS/Memory integrity can't run: VT-x is hidden, because Windows turned VBS on by itself and then crashed (0x133), and it shows a hypervisor to malware. | Accepted: the VM is assumed infected anyway, so its own kernel protection matters little. | accepted |
| W8 | Spoofed identity values are public in the repo. | Anyone reading the repo can recognise this VM. | Accepted: the disguise is aimed at software inside the VM, not at readers of the repo. | `hosts.yml` |
| W9 | Windows updates and Defender. | Unpatched machine on the internet. | Windows Update and Defender stay on (defaults); the VM is not domain-joined and not managed by Ansible after install. | accepted |
| W10 | Snapshot `clean-install` and TPM/EFI state on the single SSD, no backups. | Disk loss loses the VM. | IaC reinstalls it unattended (finding 11). Keep personal data in it reproducible or synced elsewhere. | accepted |
| W11 | Extra firmware tables (SMBIOS file, ACPI SSDT) are loaded by QEMU running as root. | A tampered file changes what the guest firmware sees. | Generated/copied from the repo by Ansible into root-owned `/var/lib/homelab` (0644); the SSDT is compiled from the reviewed `.asl` source. | `roles/lab_win11/files` |
| W12 | VM escape through a QEMU bug. Our patched package is held on the host, so it misses Proxmox's updates: 11.1.3-4 lacked fixes for CVE-2026-137688 (vhost-net), CVE-2026-144214 (e1000e, this VM's NIC) and CVE-2026-132203 (xhci). | Malware takes over the host and with it every VM. | Rebuilt on 11.1.3-7. A daily CI job goes red as soon as Proxmox has a newer version. The play refuses to touch the VM if the host runs another build. Installing it and restarting the VMs is manual. | `patches/pve-qemu` |

## step-ca

Scope: the internal CA on `ca` (VM 111) and how certificates are trusted ([design](pki.md)).
Checked on 2026-12-16 against step-ca 0.31.0 (released that day).

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| C1 | Critical step-ca CVEs in the last year: ACME/SCEP authorization bypass (CVE-2025-44005, < 0.29.0), unauthenticated issuance through SCEP UpdateReq (CVE-2026-30836, < 0.30.0), SSH cert revocation by any token (CVE-2025-66406), TPM attestation panic (GHSA-9qq8-cgcv-qmc9). | Anyone reaching the CA gets certificates for any allowed name. | Upstream package (0.31.0) from Smallstep's signed repo, included in unattended-upgrades and restarted after upgrades. Only the ACME provisioner exists: no SCEP, SSHPOP, JWK or device attestation. | `roles/ca/tasks/main.yml`, `ca.json.j2` |
| C2 | `step ca init` keeps the **root key on the CA host** and adds a password (JWK) provisioner, often with the remote admin API. | Taking over the VM = the root key; a guessed password = any certificate. | Root key is offline (only in SOPS, used on the admin machine to sign the intermediate). Intermediate key is made on the VM and never leaves it. `enableAdmin: false`, no JWK, no SSH CA. | `roles/ca`, [pki](pki.md#trust-chain) |
| C3 | Every device trusts the root, so a misused CA could sign certificates for **any** website. | MITM of D.'s banking, mail, etc. from a compromised homelab. | Critical name constraints on the root and the intermediate (`corp.dvpdev.me`, 10.10.10.0/24, 192.168.0.0/24), plus a step-ca policy (`*.corp.dvpdev.me`, 10.10.10.0/24, no wildcards). | `pki.yml`, `roles/ca/defaults/main.yml` |
| C4 | ACME has no client authentication: whoever can pass a challenge gets the certificate. | A compromised host gets certs for other names. | ACME API (443) reachable only from the servers net and the admin VPN (nftables, policy drop); lab and home LAN can't reach it. Challenges only http-01/tls-alpn-01 against the name's own IP. Residual: IP/ARP spoofing inside the servers net; closing it needs the Proxmox VM firewall `ipfilter` on every VM (foundation follow-up). | `templates/nftables.conf.j2` |
| C5 | No CRL/OCSP. | A stolen leaf key stays valid. | 7-day certificates (passive revocation); an exposed intermediate is replaced by deleting it and redeploying. | `ca.json.j2`, [pki](pki.md#how-it-is-managed) |
| C6 | The upstream package is only a binary; people run it as root. | A step-ca bug = root on the VM, key overwrite. | Own systemd unit: user `step-ca`, only `CAP_NET_BIND_SERVICE`, read-only config and key (root-owned, group-readable), `ProtectSystem=strict`, syscall filter and the usual sandboxing. | `files/step-ca.service` |
| C7 | Root key stored in the public repo (encrypted). | age key leak = root key leak. | Same protection as every other secret (age key on D.'s machine + KeePassXC). The name constraints cap the damage. Never printed; only passed to openssl through a file descriptor. | `secrets.sops.yaml` (`CA_ROOT_KEY`) |
| C8 | Package supply chain. | Tampered step-ca binary. | HTTPS repo, signature checked by apt against a key pinned in the repo (fingerprint `35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3`), not downloaded at deploy time. | `files/smallstep.asc` |
| C9 | SSH on the CA VM. | Admin access from any server. | SSH only from the bastion; keys only, no root (`debian_base`). | `defaults/main.yml` |
| C10 | No backups. | VM loss = ACME accounts and issued-cert list lost. | Accepted: rebuild re-signs a new intermediate automatically; clients register again. | accepted |
| O12 | (OPNsense) proxy → backend TLS not verified, Caddy's own local CA. | MITM inside the servers net; certificate warnings. | **Fixed**: the proxy serves a Let's Encrypt wildcard and verifies `https://` backends against the step-ca root, by host name. | `opnsense/templates/homelab.*.j2` |
| 10 | (foundation) OpenTofu talks to Proxmox with `insecure = true`. | MITM on the LAN could capture the token. | Still open: the host can't reach the CA (home LAN → servers is blocked). Next step: a 1-year cert for `pve.corp.dvpdev.me` + 192.168.0.3 issued at deploy time, once D.'s machines trust the root. | follow-up |

## Bastion

Scope: the SSH jump host ([design](bastion.md)) and the firewall rules that make it the only
SSH path into the servers net. Checked on 2026-12-16 against Debian 13 (OpenSSH 10.0p2).

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| B1 | The admin VPN could SSH to every server directly. | A bastion that can be bypassed adds nothing; no single place to log and control access. | OPNsense: VPN → bastion :22 allowed, VPN → servers :22 blocked and logged. Ansible jumps through it too. | `opnsense/templates/managed.xml.j2` rules 398/399, `group_vars/debian.yml` |
| B2 | Key-only login: one stolen key (or unlocked laptop) = every server. | Single factor for the whole servers net. | Second factor on the bastion: key **and** TOTP (`AuthenticationMethods publickey,keyboard-interactive`, PAM asks only for the code, no password). Seed in SOPS, file root-owned 0600. | `roles/bastion` |
| B3 | Agent forwarding on a jump host. | Whoever controls the bastion uses your agent to reach every server. | `AllowAgentForwarding no`; docs use ProxyJump (end-to-end auth, key stays on the client). | `sshd.conf.j2`, [bastion](bastion.md) |
| B4 | Default sshd forwards to any host/port and allows X11, tunnels, reverse and socket forwards. | Bastion used as a pivot or open proxy into the servers net or the internet. | `AllowTcpForwarding local`, `PermitOpen *:22`, and nftables on the bastion lets port-22 connections out only to the servers net (not the firewall), checked on the resolved IP; X11, `PermitTunnel`, `GatewayPorts`, stream-local forwarding off. | `sshd.conf.j2` |
| B5 | Brute force / connection floods. | Guessing TOTP codes, resource exhaustion. | sshd's built-in `PerSourcePenalties` (5 s per failed connection, refused after 3, up to 2 min: one VPN address is shared by every terminal on a device, so longer locks D. out) instead of fail2ban (no extra daemon or log parsing), `MaxAuthTries 3`, `LoginGraceTime 30`, plus the TOTP behind a key. | `defaults/main.yml` |
| B6 | Bastion reachable from more than the VPN. | Wider attack surface (servers, lab, home LAN). | nftables on the bastion: input policy drop, SSH only from 10.99.0.0/24; the firewall already blocks home LAN and lab. | `nftables.conf.j2` |
| B7 | LXC vs VM. | An LXC shares the host kernel: a kernel bug on the most exposed host = Proxmox host. | Full VM (UEFI + Secure Boot, 1 vCPU, 1 GB). | `tofu/stacks/bastion` |
| B8 | No audit trail. | Can't tell who reached which server when. | `LogLevel VERBOSE` (key fingerprint per login), every outgoing jump logged by nftables (`bastion-jump:`), persistent journal (500 MB). | `roles/bastion` |
| B9 | Session contents aren't recorded. | No keystroke record of what was done on a server. | Accepted: ProxyJump sessions are end-to-end encrypted. Recording needs a terminating proxy (Teleport, Warpgate), which is a second SSH CA/identity system to secure; revisit with AD/Keycloak. | accepted |
| B10 | OpenSSH 10.x CVEs in 2026 (e.g. CVE-2026-35414, CVE-2026-59999 forwarding bypass, CVE-2026-60000 GSSAPI). | Known holes in the one exposed daemon. | Debian security updates via unattended-upgrades (`debian_base`); GSSAPI off (Debian default), forwarding restricted (B4). | `debian_base` |
| B11 | Shared client connection (`ControlPersist 1h`) on D.'s machine (also CVE-2026-35388, unconfirmed mux sessions). | Anything running as D. can use the open connection without the TOTP for up to an hour. | Accepted: the same user already holds the SSH key. Socket in `~/.ssh` (0700). Close early with `ssh -O exit bastion`. | [bastion](bastion.md) |
| B12 | TOTP replay inside its 30 s window. | A code seen over the shoulder works once more. | Accepted: `DISALLOW_REUSE` makes PAM rewrite the file (breaks IaC idempotency); the attacker would also need the SSH key and the VPN. | `tasks/main.yml` |
| B13 | `admin` has passwordless sudo on the bastion (cloud-init). | Bastion compromise via admin = root there. | Accepted: same key + TOTP as the jump itself; root there gives no keys for the servers (nothing stored on the bastion). | accepted |

## dc01

Scope: the domain controller dc01 (AD DS, AD DNS, AD CS enterprise root CA) on Windows Server
2025 Core ([design](dc01.md)). Checked on 2026-12-16 against Server 2025 build 26100 and the
AD CS research up to Certighost (2026).

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| D1 | Install media is months behind; 2026 brought critical AD CS bugs (Certighost CVE-2026-54121: any user can impersonate a DC; CVE-2026-62818 RCE) and Server 2025 DC bugs (wrong firewall profile after reboot, restart loops). | Known holes on day one. | Windows Update (security, critical, rollups) runs before promotion and before the CA is installed, and on every deploy (`--tags upgrade`). | `tasks/main.yml` |
| D2 | Install media integrity. | Tampered ISO. | Evaluation and VirtIO ISOs pinned by SHA-256 (taken once over HTTPS; neither is published signed). | `hosts.yml` → `windows_isos` |
| D3 | Answer file holds the Administrator password in plain text. | Password left on the host. | The answer-file CD lives only for the first boot; Ansible ejects and deletes it once WinRM answers. | `tasks/bootstrap.yml` |
| D4 | Management plane. Server Core still offers WinRM over HTTP (5985) to every network. | Credential theft, lateral movement. | WinRM over HTTPS only, Basic auth and unencrypted traffic off, 5986 allowed from the admin VPN only. RDP stays off. | `templates/bootstrap.ps1.j2` |
| D5 | LDAP simple binds and NTLM relay to LDAP. | Cleartext passwords, relay to the DC. | LDAP signing required (`LDAPServerIntegrity=2`), channel binding always (`LdapEnforceChannelBinding=2`). Services bind over LDAPS. | `tasks/hardening.yml` |
| D6 | NTLMv1/LM and RC4/DES Kerberos. | Crackable hashes, Kerberoasting with RC4. | NTLMv2 only (`LmCompatibilityLevel=5`), Kerberos AES only, domain-wide by GPO "Homelab Baseline". | `tasks/hardening.yml` |
| D7 | Any user may join 10 computers (`ms-DS-MachineAccountQuota`). | RBCD / relay attacks. | Quota 0. | `tasks/hardening.yml` |
| D8 | Print spooler on a DC; NetBIOS and LLMNR. | Coercion (PrinterBug), name-poisoning. | Server 2025 Core ships without the spooler. NetBIOS over TCP/IP off, LLMNR off by GPO. SMB signing required (2025 default, enforced). | `tasks/hardening.yml` |
| D9 | Default password policy (7 chars, no lockout). | Password guessing. | 14 chars min, complexity, lockout after 10 tries for 15 min, no forced expiry (NIST). | `tasks/hardening.yml` |
| D10 | No backups (by decision). | A deleted user or OU is gone for good. | AD recycle bin on. Everything in OU=Homelab is rebuilt from code; passwords live in SOPS. | `tasks/domain.yml` |
| D11 | Ansible doesn't verify the WinRM certificate (it connects by IP; the certificate names the host). | MITM on the path. | Accepted: the path is WireGuard to OPNsense, then the internal bridge. WinRM uses the CA-issued certificate after setup. | `group_vars/windows.yml` |
| D12 | Service accounts used for LDAP lookups. | A leaked bind password = interactive logon. | Plain users in `hl-svc-accounts`, denied interactive, RDP, batch and service logon on the DC; passwords in SOPS. D.'s admin account is separate from his daily one and in Protected Users. | `tasks/accounts.yml` |
| D13 | Local admin passwords of future members. | One password everywhere. | Windows LAPS schema and GPO (encrypted in AD, 20 chars). | `tasks/hardening.yml`, `tasks/accounts.yml` |
| D14 | DNS: open zone transfers, recursion to the internet without DNSSEC. | Domain map leaks, spoofed answers. | Zone transfers off, secure dynamic updates only, forwarding only to Unbound on OPNsense (DNSSEC), no root hints. | `tasks/dns.yml` |
| D15 | Server 2025 DCs as schema master corrupt the schema when an app extends it (Exchange case). | Broken replication. | Not hit: no schema extensions except Windows LAPS (Microsoft's own). Re-check before extending the schema. | note |
| A1 | Default templates published (User, WebServer, SubCA, EFS, ...). ESC1/ESC15/ESC17: templates with requester-supplied subject + server/client auth. | Certificates for any name, incl. a DC or admin. | Only `KerberosAuthentication` (DC) and `Machine` (members) are published, both take the subject from AD. | `tasks/adcs.yml` |
| A2 | `EDITF_ATTRIBUTESUBJECTALTNAME2` (ESC6). | Any request may add a SAN. | Flag forced off. | `tasks/adcs.yml` |
| A3 | Unencrypted RPC enrollment (ESC11), web enrollment (ESC8). | NTLM relay to the CA. | `IF_ENFORCEENCRYPTICERTREQUEST` on; no Web Enrollment, CES, CEP or NDES installed. | `tasks/adcs.yml` |
| A4 | Weak certificate mapping (ESC9/ESC10/ESC16). | Impersonation through altered UPNs. | `StrongCertificateBindingEnforcement=2` on the KDC. | `tasks/hardening.yml` |
| A5 | CA on the DC itself. | CA key and DC fall together. | Accepted: both are tier 0 and on the same host anyway; one VM keeps the lab lean. | accepted |
| A6 | CA key in software (no HSM). | Key theft with admin on dc01. | Accepted; RSA 4096, SHA-256, 10 years. The root is not name-constrained (unlike step-ca's), so a compromised dc01 could issue certificates any machine trusting it accepts for any name: trust it only on homelab machines, and treat dc01 as tier 0. | accepted |
| A7 | Linux services trust a second CA (step-ca). | Mixed trust. | Separate on purpose: step-ca is name-constrained and can't sign an AD CS sub-CA. Its root is published to AD for Windows members; the AD root is committed for Linux. | `tasks/adcs.yml` |
| A8 | Evaluation licence. | The server shuts down hourly after 180 days unless rearmed. | Ansible tries D.'s key before promotion; otherwise rearm (`slmgr /rearm`, 5×). See [dc01](dc01.md#licence). | `tasks/main.yml` |

Manual for D.: put a strong password into `DC01_D_ADMIN_PASSWORD`/`DC01_D_PASSWORD` if you prefer your own (`sops set`), and keep the Administrator and DSRM passwords in KeePassXC.

## Keycloak (SSO)

Scope: Keycloak on VM 112 and its exposure through the proxy ([design](sso.md)). Checked on
2026-12-16 against Keycloak 26.8.3 (released 2026-12-15) and keycloak-config-cli 6.6.0.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| K1 | Keycloak ships many security fixes per patch release: 26.8.1 to 26.8.3 alone fix about 55 CVEs, e.g. OTP enrolment bypass (CVE-2026-114438, CVE-2026-94218), stored XSS on the login page (CVE-2026-107889), unauthenticated SAML DoS (CVE-2026-107123, -107602, -110931), disk exhaustion via the theme cache (CVE-2026-110932). | Known holes stay open if the version drifts. | Pinned to 26.8.3, the latest. Upgrade procedure in [sso](sso.md#operations); check releases regularly. | `roles/sso/defaults/main.yml` |
| K2 | Tarball and config tool come from the internet. | Tampered release. | Keycloak tarball's GPG signature checked against the release key (fingerprint listed on keycloak.org/keys), then pinned by SHA-256; config-cli jar pinned by SHA-256. | `defaults/main.yml` |
| K3 | Many default-on features this lab doesn't use carry most of the recent CVEs: authorization services/UMA, fine-grained admin permissions, CIBA, device flow, token exchange, PAR, DPoP, organizations, SCIM, Kerberos (KDC spoofing CVE-2026-95503), impersonation, JWT authorization grant, federated client auth, workflows. | Attack surface for nothing. | Disabled with `features-disabled`. | `sso_features_disabled` |
| K4 | Admin console, admin REST API, the `master` realm, SAML endpoints and dynamic client registration answer to anyone who reaches Keycloak. | Admin login guessing, unauthenticated SAML parser bugs, rogue client registration. | The proxy passes only the OIDC, login, account and static paths of realm `corp`; everything else answers 404 except from the admin VPN. | `proxy.yml` (`public_paths`), `opnsense/templates/homelab.conf.j2` |
| K5 | A fresh install uses a temporary bootstrap admin. | A long-lived, forgotten super-admin credential. | The first run creates a permanent `iac` service account (secret in SOPS) and deletes `iac-bootstrap`. The human admin `d-admin` is separate. | `tasks/main.yml`, `realm-master.json.j2` |
| K6 | No second factor by default. | A phished or guessed AD password opens every app. | Password **and** TOTP for every browser login, in both `master` and `corp` (stricter than admins only; relax per realm if ever needed). | `_mfa_flow.json.j2` |
| K7 | Brute-force protection off by default. | Password guessing against AD through Keycloak. | On: lockout after 5 failures, 1 min growing to 15 min, temporary (no permanent lockout to abuse). Only `hl-users` members can log in at all. | `_mfa_flow.json.j2`, `realm-corp.json.j2` |
| K8 | Forwarded headers trusted from anyone (spoofed client IP, host or scheme; cf. CVE-2026-96445). | Bypassed checks, poisoned links. | Fixed `hostname`, `proxy-headers=xforwarded` with `proxy-trusted-addresses=10.10.10.1`; nftables lets only the proxy reach port 8080. | `keycloak.conf.j2`, `nftables.conf.j2` |
| K9 | Health and metrics endpoints leak internals. | Recon. | Management port 9000 bound to localhost, never proxied; Alloy scrapes it locally. | `keycloak.conf.j2` |
| K10 | LDAP federation: plaintext binds, unverified certificates, write access, every domain account allowed. | Credentials sniffed, AD changed from Keycloak, too many accounts exposed. | LDAPS only, AD CS root in Keycloak's truststore with hostname verification; read-only bind account `svc-keycloak` (no logon rights on dc01); `READ_ONLY` mode, no Kerberos, no password writes; user filter: nested members of `hl-users`. | `realm-corp.json.j2` |
| K11 | Weak client defaults: wildcard redirect URIs, implicit flow, password grant, public clients. | Token theft via open redirects, password phishing by apps. | Per client: exact redirect URIs, code flow with PKCE S256, confidential secret from SOPS, no implicit, no direct grants. | `realm-corp.json.j2`, [sso](sso.md#adding-an-app-oidc-client) |
| K12 | Java service with write access to its own code. | A Keycloak RCE persists or plants code. | Dedicated `nologin` user; install tree owned by root, only `data/` writable; systemd sandbox (`ProtectSystem=strict`, no capabilities, `NoNewPrivileges` and more). | `keycloak.service.j2` |
| K13 | Database credentials. | DB takeover. | PostgreSQL listens on localhost only; random password in SOPS, passed to psql as a variable, never on a command line. | `tasks/main.yml` |
| K14 | Secrets on the VM (DB password, client secrets in the rendered realm files). | Readable by other local users. | `/etc/keycloak/keycloak.env` and realm files are root-only (0600). Keycloak keeps client secrets in its DB (accepted: local only). | `tasks/main.yml` |
| K15 | Config drift from console edits. | Silent weakening (e.g. MFA turned off). | Realms are re-applied on every deploy (import cache off). | `tasks/main.yml` |
| K16 | Audit trail. | No record of who logged in or changed what. | Login and admin events kept 7 days (admin event details off, they can contain secrets). | `_mfa_flow.json.j2` |
| K17 | Runtime packages (Java, PostgreSQL, OS). | Unpatched runtime. | Debian packages with unattended security upgrades (`debian_base`). | `debian_base` |
| K18 | No backups (by decision). | Losing the VM loses enrolled TOTP secrets and events. | Accepted: rebuild from code, users enrol TOTP again. Users and groups live in AD. | accepted |
| K19 | `corp` realm reachable over plain HTTP. | Session cookies without `Secure`. | `sslRequired: all`; the proxy always terminates TLS. | `realm-corp.json.j2` |

## Mail

Scope: Postfix + Dovecot on `mail` ([design](mail.md)), internal only. Checked on 2026-12-16
against Debian 13 packages Postfix 3.10.13-0+deb13u1 and Dovecot 2.4.1+dfsg1-6+deb13u7.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| M1 | Open relay (classic Postfix misconfiguration: wide `mynetworks`, permissive relay rules). | Anyone on the net sends mail as anyone, anywhere. | `mynetworks` = localhost only, `reject_unauth_destination` first in every relay rule, port 25 bound to 127.0.0.1, submission needs AD login. | `main.cf.j2`, `tasks/main.yml` (master.cf) |
| M2 | A compromised service or the mail server sends mail to the internet (spam, data exfiltration, home IP blacklisted). | Abuse of D.'s residential IP. | Three layers: Postfix has no relayhost and `default_transport = error`; Proxmox VM firewall rejects outbound TCP 25/465/587; OPNsense blocks TCP 25/465/587 from the whole servers net to the internet. | `main.cf.j2`, `tofu/stacks/mail`, `managed.xml.j2` rules 212–214 |
| M3 | Cleartext passwords (IMAP 143, SMTP AUTH without TLS). | AD passwords sniffed on the servers net or VPN. | IMAP 143 off, IMAPS only; `ssl = required`, `auth_allow_cleartext = no`; Postfix `smtpd_tls_auth_only`, submission `smtpd_tls_security_level = encrypt`; TLS 1.2+ only, high ciphers. | `dovecot.conf.j2`, `main.cf.j2` |
| M4 | Internal sender spoofing (a service sends as `d@` or as another service). | Phishing inside the lab, misleading alerts. | `reject_sender_login_mismatch`: a login may only use its own address (and `+tag`) or an explicit alias. | `sender_login.pcre.j2`, master.cf submission |
| M5 | Password guessing against AD through IMAP/SMTP AUTH. | AD account takeover. | Only reachable from servers + VPN; passwords checked by binding as the user, so AD lockout/expiry apply; Dovecot `auth_failure_delay`, Postfix `smtpd_client_auth_rate_limit`. Accepted: AD lockout can be used to lock `d` out from a compromised server. | `dovecot.conf.j2`, `main.cf.j2`, dc01 policy |
| M6 | LDAP lookups in cleartext or to a fake DC; lookup password readable. | Stolen bind password, forged users. | LDAPS only (dc01 enforces signing + channel binding), certificate verified against the AD root CA only (`/etc/ldap/ldap.conf`: `TLS_CACERT`, `TLS_REQCERT demand`; Dovecot 2.4.1 ignores `ssl_client_ca_file` for LDAP, found while testing). `svc-mail` is a read-only account outside `Mail Users`; its password sits in a root-only 0600 file, `no_log` in Ansible. | `tasks/main.yml` |
| M7 | Dovecot 2.4 LDAP/SQL filter injection when `auth_username_chars` is empty (CVE-2026-24031, CVE-2026-27860, 2.4 regressions). | Login as another user / filter bypass. | `auth_username_chars` left at its safe default (no `*()\`), documented in the config. | `dovecot.conf.j2` |
| M8 | Other Dovecot 2.4 advisories in 2026: passwd-file path traversal (CVE-2026-0394), managesieve memory exhaustion (CVE-2026-27858), XCLIENT auth skip in the submission service (CVE-2026-4200), IMAP COMPRESS/THREAD DoS (CVE-2026-73209, CVE-2026-40017). | Pre-auth crash or bypass. | Smallest surface: only `imap` + `lmtp`, no passwd-file passdb, no managesieve/sieve/pop3, no Dovecot submission service, `login_trusted_networks` empty. Debian backports fixes (DSA-6526-1) and unattended-upgrades installs them daily. Remaining DoS risk accepted (reachable from servers + VPN only). | `dovecot.conf.j2`, `debian_base` |
| M9 | Postfix 3.10 over-read with `rbl_reply_maps` (CVE-2026-43964). | smtpd crash. | Fixed in Debian 3.10.12+ (we get 3.10.13); no RBLs configured anyway. | packages |
| M10 | Every AD account gets a mailbox / disabled accounts keep access. | Mail for accounts that shouldn't have it. | Users must be in `Mail Users` (nested allowed) and not disabled; LMTP refuses anyone else. | `dovecot.conf.j2` |
| M11 | Self-signed certificate until step-ca exists. | MITM inside the servers net; clients taught to click through. | Temporary. With `homelab_acme_directory` set the role switches to step-ca (ACME, 7-day leaves, renewed 3 days early). | `tasks/main.yml` |
| M12 | User enumeration (VRFY, RCPT probing). | Learn AD logins. | `disable_vrfy_command`; port 25 not reachable from other hosts; on 587 only logged-in clients get to RCPT. | `main.cf.j2` |
| M13 | The VM attacks neighbours or spoofs addresses after a compromise. | Lateral movement. | Proxmox VM firewall: inbound DROP except the needed ports (SSH only from the bastion), IP filter + MAC filter on. | `tofu/stacks/mail` |
| M14 | Disk fills from a runaway sender (alert storm). | Mail and logs stop. | 25 MiB message limit; Postfix refuses mail when the queue file system runs low. Accepted: no quotas yet. | `main.cf.j2` |
| M15 | No backups (homelab decision). | Mail lost with the disk. | Accepted. Mail here is notifications, not records. | accepted |

Not done, on purpose:
- No spam/virus filtering (postscreen, rspamd, ClamAV) and no SPF/DKIM/DMARC/MTA-STS: no mail
  arrives from or goes to the internet.
- No webmail. Mail is read with an IMAP client over the VPN (or Nextcloud Mail).

## Monitoring

Scope: mon (Prometheus, Alertmanager, Loki, Grafana, exporters), the Alloy agent on every
Debian VM and the firewall changes for them ([design](monitoring.md)). Checked on 2026-12-16
against Prometheus 3.13.7 LTS, Alertmanager 0.35.1, Grafana 13.4, Loki 3.7, Alloy 1.22,
prometheus-pve-exporter 3.12.0 and idrac_exporter 3.1.0.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| M1 | Prometheus, Loki and Alertmanager have no authentication. Prometheus' and Loki's push endpoints share the port with their query and admin APIs. | Any server that may push could also read every machine's metrics and logs (logs can hold secrets) or delete data. | Servers push to write-only Alloy receivers on mon (9091 metrics, 3100 logs). Loki listens on 127.0.0.1 only; Prometheus and Alertmanager only from localhost and the admin VPN (VM firewall). Loki's ruler API off. | `receivers.alloy.j2`, `loki.yml.j2`, `tofu/stacks/monitoring` |
| M2 | Pushes are unauthenticated. | A compromised server floods mon's disk or pushes fake series for other hosts. | Loki ingestion and per-stream limits, Prometheus capped at 15 GB / 7 days, 40 GB disk. Fake series: accepted for now; follow-up is mTLS from step-ca on the receivers. | `loki.yml.j2`, `defaults/main.yml` |
| M3 | Grafana had several 2026 advisories (e.g. CVE-2026-27876 SQL expressions RCE, CVE-2026-21721 dashboard privilege escalation, CVE-2026-9703 Viewer editing Loki rules through the proxy). | Takeover of Grafana and its data sources. | Grafana, Loki and Alloy from Grafana's signed apt repo (key pinned in the repo) with automatic updates. Its preinstalled apps (e.g. Logs/Metrics Drilldown) come from grafana.com and are signature-checked; installing other plugins is off. Grafana is reachable only from the proxy (VM firewall: 3000 from 10.10.10.1). Sign-up, anonymous and basic auth, public dashboards, external snapshots, `/metrics`, plugin admin and update checks off; secure cookies, HSTS, CSP. Data sources and dashboards are provisioned read-only. | `grafana.env.j2`, `roles/alloy` |
| M4 | Grafana starts with `admin`/`admin`. | Anyone reaching the proxy owns Grafana. | Random `GRAFANA_ADMIN_PASSWORD` from SOPS, set on first start and reset whenever it changes. SSO through Keycloak (TOTP) with strict role mapping (hl-admins = Admin, hl-users = Viewer, others refused). The local admin stays as break-glass. | `tasks/main.yml`, `grafana.env.j2` |
| M5 | The Proxmox exporter needs API access; the usual guide uses root or `verify_ssl: false`. | A leaked credential controls the host; MITM of the API. | Dedicated `prometheus@pve` with PVEAuditor (read-only). Token made on the host by Ansible, secret stored only on mon. TLS checked against the cluster CA. | `tasks/main.yml` |
| M6 | The iLO exporter needs an iLO login; iLO's certificate is self-signed. | A leaked login or MITM gives access to the server's management. | Dedicated iLO account for the exporter with the Login privilege only (read-only, revocable on its own), kept outside the repo (`~/homelab/.secrets/ilo.env`). iLO's own certificate pinned and its name verified (no `insecure_skip_verify`). | `defaults/main.yml`, `files/ilo.pem` |
| M7 | mon must reach the Proxmox API and iLO on the home LAN, which servers may never reach. | A compromised mon can talk to two management interfaces. | Three narrow rules from 10.10.10.20 only: 192.168.0.3:8006, 192.168.0.2:443 and the firewall's node_exporter. Everything else from servers to the LAN stays blocked; both logins are read-only. | `managed.xml.j2` rules 207-209 |
| M8 | OPNsense's node_exporter listens on every interface by default (home LAN included). | System details leak to the LAN. | Bound to 10.10.10.1, rule 207 lets only mon in, `exec` collector off. | `managed.xml.j2` |
| M9 | Exporters and Prometheus run with secrets on disk. | Another local process reads them. | Hardened systemd units: `DynamicUser`, no capabilities, `ProtectSystem=strict`, syscall filter. Secrets are root-only files passed as systemd credentials. Exporters listen on 127.0.0.1. | `unit.service.j2` |
| M10 | Supply chain: binaries from GitHub and PyPI. | Tampered downloads. | Pinned versions with SHA-256 (from GitHub's release digests); Prometheus on the 3.13 LTS line. pve-exporter pinned on PyPI, its dependencies are not hash-pinned (accepted). These don't auto-update: bump on advisories. | `defaults/main.yml` |
| M11 | mon VM exposed on the servers net. | Lateral movement into mon. | Proxmox VM firewall policy DROP with IP and MAC filter; only SSH (VPN, bastion), 3000 (proxy), 9091/3100 (servers), 9090/9093 (VPN), 1514 (firewall), ping. | `tofu/stacks/monitoring` |
| M12 | Logs and syslog travel in clear text on the servers net. | Sniffing on the servers net. | Accepted inside the servers net (no SPAN, IP filter on every VM). Follow-up with step-ca: TLS for pushes and syslog. | follow-up |
| M13 | Alert mails. | Credentials sent in clear or to a fake server. | STARTTLS required, server certificate checked against the system CAs (step-ca root via `ca_trust`). SMTP only turns on once `GRAFANA_SMTP_PASSWORD` exists. | `alertmanager.yml.j2`, `grafana.env.j2` |
| M14 | Alloy CVE-2026-75889 (ServiceMonitor bearerTokenFile). | File read through Kubernetes objects. | Not used here (no Kubernetes discovery); Alloy's UI on 127.0.0.1, auto-updated. | `roles/alloy` |

## Nextcloud and wiki

Scope: VMs `cloud` (Nextcloud 35.0.4) and `wiki` (BookStack v26.12.1), see [cloud-wiki](cloud-wiki.md).
Checked on 2026-12-16 against the Nextcloud and BookStack security advisories and docs.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| N1 | Nextcloud core and apps get regular CVEs (2026: core CVE-2026-45279; user_oidc CVE-2026-45156/45284; groupfolders, spreed, files_lock). | Known holes stay open. | Latest release (35.0.4, 2026-12-10). Apps update weekly by timer; core with `--tags upgrade`; PHP/Apache/MariaDB by unattended-upgrades. Only needed apps enabled. | `roles/nextcloud` |
| N2 | Tampered download. | Backdoored install. | Tarball signature checked against the Nextcloud Security key (2880 6A87 … A724 937A), sha256 pinned. Integrity check passes. | `nextcloud/defaults` |
| N3 | Behind a proxy, `X-Forwarded-For` decides the client IP for brute-force protection and logs. | Spoofed IPs dodge throttling; wrong links/redirects. | `trusted_proxies` = 10.10.10.1 only, `overwriteprotocol` https, one `trusted_domains` entry. Only the proxy can reach port 80 (N7). | `homelab.config.php.j2` |
| N4 | Data directory inside or reachable from the web root. | Anyone downloads files and the log. | Data on `/srv/nextcloud/data` outside the web root, 0750 www-data. Tested: 404. | `roles/nextcloud` |
| N5 | Weak or default admin. | Takeover. | Non-default admin name, 32-char random password from SOPS, TOTP enforced for the admin group. Brute-force protection on. | `roles/nextcloud` |
| N6 | Sharing sends data out: password-less public links, federation, lookup server. | Data leaks. | Link shares need a password and expire after 30 days by default; federated sharing and lookup server off, federation/support/survey/first-run apps disabled. | `nextcloud/defaults` |
| N7 | Flat servers net: a compromised neighbour (CI runner, k3s) reaches every port and can spoof the proxy's IP. | Lateral movement, forged proxy headers. | Proxmox VM firewall (host-enforced): inbound DROP except HTTP from 10.10.10.1, SSH from VPN/bastion, ping; ipfilter + macfilter stop IP/MAC spoofing. Tested: VPN and wiki can't reach cloud:80. | `modules/vm-firewall` |
| N8 | Database reachable over the network. | Credential guessing, data theft. | MariaDB `skip-networking` (socket only), one user per app with a SOPS password, root only via unix socket. | `roles/mariadb` |
| N9 | Version banners. | Easier targeting. | `ServerTokens Prod`, `ServerSignature Off`, `TraceEnable Off`, `expose_php Off`. HSTS set. | both roles |
| N10 | Background jobs by AJAX run only when someone browses. | Cleanup and security jobs (tokens, brute-force table) don't run. | systemd timer every 5 minutes. | `roles/nextcloud` |
| N11 | Nextcloud code is writable by www-data (needed by its updater and app store). | A web RCE can modify code. | Accepted (Nextcloud's supported model); integrity check flags changes. | accepted |
| N12 | Server-side encryption off. | None extra here: the key would sit on the same VM. | Accepted. Disk only on the host; no external storage. | accepted |
| N13 | ImageMagick (php-imagick) has a long CVE history. | RCE through crafted images. | Not installed; previews use GD. | `roles/nextcloud` |
| N15 | Keycloak is reached through the proxy's private address; Nextcloud's HTTP client refuses private addresses (SSRF guard). | Turning the guard off lets a user make Nextcloud fetch internal URLs. | `allow_local_remote_servers` on, which is needed for OIDC. Mitigated: federation and remote shares off, the servers net can't reach the home LAN or lab (OPNsense), and the other services need logins. | `homelab.config.php.j2` |
| N16 | SSO sign-in (user_oidc 8.13; 2026 advisories CVE-2026-45156/45284 fixed in it). | Account mix-up, admin by claim. | uid = `preferred_username`, no bearer-token login, PKCE forced, only `hl-*` groups imported, admin = `hl-admins` + local `ncadmin` (synced every 5 minutes, removals too). App auto-updates weekly. | `roles/nextcloud` |
| N17 | SMTP password in `homelab.config.php`. | Readable by the web server user. | Needed by Nextcloud; file 0640 www-data, AD account only in `Mail Users` and can only reach corp.dvpdev.me mailboxes. | accepted |
| N14 | Data shares the single SSD, no backups (foundation #11). | Disk loss = data loss. | Data on its own virtual disk (easy to copy/move), config.php with it. Keep anything important exported. | accepted |
| W1 | BookStack 2026 advisories: MFA brute force (v26.03.5), role escalation through registration (v26.03.2), attachment permissions (v26.05.4), OIDC/LDAP empty-ID mix-up and SAML replay (v26.12.1). | Known holes. | v26.12.1 (released 2026-12-16); upgrade = bump version + sha256. | `bookstack/defaults` |
| W2 | Fresh install has `admin@admin.com` / `password`. | Instant takeover. | First deploy turns it into `admin@corp.dvpdev.me` with a SOPS password (`create-admin --initial`); MFA enforced for the Admin role; registration off. | `roles/bookstack` |
| W3 | Default upload storage serves images to anyone with the URL. | Leaks of restricted content. | `STORAGE_TYPE=local_secure_restricted`: images and attachments only for users who may see the page. | `env.j2` |
| W4 | Debug mode / exposed `.env`. | Secrets (APP_KEY, DB password) leak. | `APP_ENV=production`, `APP_DEBUG=false`; web root is `public/`, `.env` 0640 root:www-data. Tested: 404. | `roles/bookstack` |
| W5 | Code writable by the web server. | A web bug persists as a backdoor. | Code owned by the `bookstack` user; www-data writes only `storage/` (data disk) and `bootstrap/cache`. | `roles/bookstack` |
| W6 | Proxy headers, cookies, SSRF, scripts in pages. | Spoofed IPs, cookie theft, server-side fetches, stored XSS. | `APP_PROXIES=10.10.10.1`, secure cookies, `ALLOW_UNTRUSTED_SERVER_FETCHING=false`, `ALLOW_CONTENT_SCRIPTS=false`, robots off. | `env.j2` |
| W7 | Release has no signature; PHP dependencies come from composer. | Supply-chain tampering. | Tag archive sha256 pinned; dependencies pinned by `composer.lock`. | accepted |
| W8 | AUTH_METHOD=oidc disables local logins in BookStack. | Keycloak outage locks everyone out of the wiki. | OIDC since 2026-12-17 (Keycloak enforces TOTP, PKCE S256). Break-glass: `-e bookstack_auth_method=standard` switches back to the local admin with MFA. | `bookstack/defaults` |
| W9 | Roles from SSO claims. | Anyone in AD becoming admin. | Only `hl-admins` maps to Admin, `hl-users` to Editor; roles removed when the group goes (`OIDC_REMOVE_FROM_GROUPS`). | `env.j2`, `roles/bookstack` |

## Dashboard

Scope: Homepage on VM 114 `dash` ([design](dashboard.md)). Checked on 2026-12-16 against
Homepage v2.10.0 and its published advisories.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| D1 | Homepage has no login by default; its widget proxy fetches data from backends with stored tokens. | Anyone on the home LAN sees a map of the lab and live data from every widget. | Built-in auth on: random password in SOPS now, Keycloak OIDC (MFA, `hl-admins` only) later. | `templates/homepage.env.j2` |
| D2 | Past advisories: auth bypass via Next.js revalidation header (GHSA-qxcr-4rv3-v23r, fixed 2.6.0), widget proxy methods (GHSA-669x-4pg4-w24r, 2.2.0), path traversal (GHSA-rg3r-jprv-xq38), path disclosure (GHSA-c4qv-fm8g-wm67), request forgery and DNS rebinding (GHSA-24m5-7vjx-9x37, CVE-2024-42364). | Known holes if an old image runs. | v2.10.0 pinned by digest. `HOMEPAGE_ALLOWED_HOSTS` = the one proxy name, which blocks DNS rebinding. | `defaults/main.yml`, `templates/homepage.container.j2` |
| D3 | Official container runs as root and is usually given the Docker socket. | A Homepage bug = root on the VM (or on every container). | Podman, no socket. Runs as uid 1000 inside an automatic user namespace (an unused host uid, not `admin`), read-only root filesystem, all capabilities dropped, no-new-privileges, config mounted read-only. | `templates/homepage.container.j2` |
| D4 | Widget credentials in plain config files. | Tokens leak through the repo or a config read. | No secrets in config: values come from `{{HOMEPAGE_VAR_*}}` in a root-only env file. The Proxmox token is created on the host by Ansible and stored only on the VM (never in the repo). | `tasks/main.yml` |
| D5 | Proxmox stats need the Proxmox API from the servers net, which is otherwise blocked. | A compromised dashboard reaches the host's management API. | One firewall rule: only 10.10.10.14 to 192.168.0.3:8006. Token is read-only (`homepage@pve`, role PVEAuditor, can't start, stop or change anything). | `managed.xml.j2` rule 205 |
| D6 | Homepage doesn't verify TLS certificates of backends (by design). | MITM between dash and Proxmox could read the read-only token. | Accepted, same as foundation finding 10: path is internal (servers net → OPNsense → host). Revisit when step-ca issues the host a certificate. | follow-up |
| D7 | The VM listens on 3000 and 22 to the whole servers net. | Lateral movement from another service. | nftables, policy drop: 3000 only from the proxy (10.10.10.1), SSH only from the bastion. | `templates/nftables.conf.j2` |
| D8 | Password login has no rate limit. | Guessing the password. | Accepted for now: 44-character random password, reachable only from the home LAN/VPN; Keycloak replaces it. | follow-up (SSO) |
| D9 | The page loads icons (jsDelivr) in the browser and weather (Open-Meteo) on the VM. | Outbound requests reveal that the lab exists. | Accepted: no data is sent beyond icon names and city-level coordinates. | `templates/widgets.yaml.j2` |
| D10 | No backups (by decision). | A deleted user or OU is gone for good. | AD recycle bin on. Everything in OU=Homelab is rebuilt from code; passwords live in SOPS. | `tasks/domain.yml` |

## Pulse

Scope: Pulse v6.11.0 on VM 115 `watch` ([design](pulse.md)). Checked on 2026-12-22 against its
docs, release notes and published advisories.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| P1 | Pulse's own setup script gives its Proxmox user `PVEDatastoreAdmin` on `/storage`, and it can install agents as root. | A compromised Pulse could delete disks and images, or run code on hosts. | Neither is used. Ansible makes `pulse@pve` with PVEAuditor (read-only); the token is stored only on `watch`. No agents. | `roles/pulse/tasks/main.yml` |
| P2 | Known issue in v6.11.0: "guest freezes and unexpected Windows guest restarts remain unresolved". Pulse asks the guest agent inside each VM for disk use and IP addresses. | dc01 restarts and takes logins with it. | Windows VMs get `VM.Audit` only, so Pulse can't talk to their guest agent (their IP and disk use stay empty). Freezes are tied to backups, replication and live clones, which this homelab doesn't use: stop Pulse first if that changes. | `pulse_no_agent_role` |
| P3 | Frequent advisories (10 in October and November 2026: token redirection, cross-site admin writes, missing authorization), mostly in agents, multi-org mode and the assistant. | Takeover of Pulse and what its token can read. | v6.11.0 pinned by digest; those features stay unused. Reachable only through the proxy. Sign-in through Keycloak (TOTP) for `hl-admins` only; local `admin` with a random password from SOPS as break-glass. Doesn't update itself: bump on advisories. | `defaults/main.yml`, `pulse.env.j2` |
| P4 | The container starts as root by default. | A Pulse bug = root on the VM. | Podman, no socket. uid 1000 in an automatic user namespace, read-only root filesystem, no capabilities, no-new-privileges, memory limit. | `pulse.container.j2` |
| P5 | Usage telemetry is on by default. | Data about the homelab leaves it. | `PULSE_TELEMETRY=false`. Network discovery is off. | `pulse.container.j2` |
| P6 | `watch` must reach the Proxmox API on the home LAN. | A compromised Pulse reaches a management interface. | One rule: only 10.10.10.15 to 192.168.0.3:8006. The host's certificate is pinned by fingerprint, read over SSH on every deploy. | `managed.xml.j2` rule 206, `tasks/main.yml` |
| P7 | VM exposed on the servers net. | Lateral movement. | Proxmox VM firewall, policy DROP: 7655 from the proxy only, SSH from the bastion and VPN, IP and MAC filter. | `tofu/stacks/pulse` |
| P8 | Pulse trusts forwarding headers from the proxy, and Caddy passes a client's own `Forwarded` header on. | Someone on the home LAN could fake their address in Pulse's log and its login lockout. | Accepted: the local password is random and 43 characters long. | accepted |

## k3s

Scope: the k3s playground cluster ([design](k3s.md)). Checked on 2026-12-16 against
k3s v1.37.3+k3s1 (latest stable), the k3s CIS hardening guide and the k3s security advisories.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| K1 | The usual install is `curl https://get.k3s.io \| sh` (unpinned script, latest binary). | Supply-chain tampering, silent upgrades. | Pinned release binary, SHA-256 verified by Ansible; systemd unit and config from the repo, no install script. | `roles/k3s/defaults`, `tasks/main.yml` |
| K2 | Known advisories: GHSA-m4hf-6vgr-75r2 (unauthenticated API DoS via TLS SAN stuffing), GHSA-jxr7-mqhw-9p98 (path traversal in etcd snapshot restore), GHSA-cxm9-4m6p-24mc (bootstrap data encrypted with an empty token). | Known holes. | Pinned version has all fixes; `tls-san-security` stays on (default) with a fixed SAN list; no etcd snapshots (SQLite); tokens are always set. Upgrade path documented. | `config.yaml.j2`, [k3s](k3s.md#operations) |
| K3 | Secrets are stored in plain text in the datastore by default. | Anyone with a copy of the DB reads every Secret. | `secrets-encryption` with the `secretbox` provider (XSalsa20-Poly1305). The key sits on the same disk: this protects copies of the DB, not a stolen disk. | `config.yaml.j2` |
| K4 | No pod security by default (CIS 5.2). | Privileged/host-path pods = root on the node. | Pod Security Admission `restricted` (enforce, audit, warn) cluster-wide; only `kube-system` exempt. Per-namespace relaxation is an explicit label. | `files/psa.yaml` |
| K5 | No network policies by default (CIS 5.3.2); pods can reach every pod and the whole servers net. | A compromised playground app attacks DC, GitLab, mail. | Policies for `kube-system` (guide) and a `baseline` per namespace: in from same namespace + Traefik; out to DNS, same namespace, internet and the proxy only, never RFC1918/CGNAT/link-local. | `templates/homelab-policies.yaml.j2` |
| K6 | No API audit log by default (CIS 1.2.16-19). | No trace of who did what. | Audit policy at Metadata level (no bodies, so no secrets in the log); health checks, leases and control-plane/node reads dropped; 30 days or 300 MB (about three weeks at idle). | `files/audit.yaml`, `config.yaml.j2` |
| K7 | Flannel's default VXLAN (8472/udp) is unauthenticated and unencrypted on a net shared with other VMs. | Any servers-net host can inject packets into the pod network. | `flannel-backend: wireguard-native`: pod traffic between nodes encrypted and authenticated. | `config.yaml.j2` |
| K8 | Nodes expose API, kubelet, ServiceLB (80/443) and flannel to the whole servers net. | Wide attack surface next to core services. | Proxmox VM firewall, input DROP: SSH and 6443 from VPN/bastion (6443 also between nodes), 80 from the proxy (10.10.10.1) only, 10250 and 51820/udp between nodes, ping. 443 is not open: the proxy does TLS. | `tofu/stacks/k3s/main.tf` |
| K9 | One shared token joins servers and agents; a raw token doesn't verify the server. | A leaked agent token could add a control-plane node; MITM on join. | Separate agent token (agents only), generated on the server, never in the repo; agents get it in the `K10<ca-hash>` form that pins the server CA. | `tasks/main.yml` |
| K10 | The default admin kubeconfig (`k3s.yaml`) is `system:masters`: it bypasses RBAC and can't be revoked. | A leaked copy is permanent cluster-admin. | D. gets a personal client cert (user `d`, 1 year, key made locally and never copied), bound to cluster-admin by a ClusterRoleBinding that revokes it. `k3s.yaml` stays root-only (0600) on k3s01. | `tasks/kubeconfig.yml` |
| K11 | CIS host and component items k3s leaves to the operator. | Benchmark gaps. | `protect-kernel-defaults` + sysctls, kubelet streaming timeout, TLS cipher list, pod PID limit (4096), EventRateLimit, `service-account-extend-token-expiration=false`, terminated-pod GC, server certificate files 0600 (1.1.20), no default service-account token (5.1.5), AppArmor installed for containerd's default profile. | `roles/k3s` |
| K12 | Playground workloads run on the same servers net as core services. | A compromised node is a foothold in `servers`. | Core services stay outside the cluster (design); K5 + K8 limit pods and nodes; PSA keeps pods off the node. Residual: core services must not trust the k3s IPs. | accepted |
| K13 | Proxy → Traefik is plain HTTP inside the servers net. | Sniffing on the servers net. | Accepted (the convention for backends): TLS ends at the proxy with step-ca certificates. End-to-end TLS later via cert-manager + the step-ca ACME issuer if needed. | follow-up |

Not done, on purpose: `AlwaysPullImages` (CIS marks it permissive, it breaks pre-loaded
images); image signature or policy admission (Kyverno) is a later step if apps go beyond
tinkering.

## GitLab, runner and OpenBao

Scope: GitLab CE (`git`), its runner (`runner`) and OpenBao (`bao`) ([design](gitlab.md)).
Checked on 2026-12-16 against GitLab CE 19.6.4, GitLab Runner 19.6.3 and OpenBao 2.7.3.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| G1 | GitLab ships critical fixes almost every month (Dec 2026: CVE-2026-151084, ExifTool RCE via uploaded images, fixed in 19.6.4; 19.6.3 fixed 30 others incl. an auth bypass, CVE-2026-109113). | Known RCE/auth bypass on an outdated instance. | Installed 19.6.4. Package pinned to one minor; patch releases installed automatically by unattended-upgrades from packages.gitlab.com. | `roles/gitlab/tasks/repo.yml` |
| G2 | Package repo trusted by an unpinned key (the install-script pattern). | Swapped key = malicious packages. | Repo key checked against its fingerprint on every run, used only for that repo (`Signed-By`). | `repo.yml` |
| G3 | Defaults: open sign-up, public/internal projects allowed, admins without 2FA, password usable for Git over HTTPS. | Strangers register, code leaks, password guessing. | Enforced each deploy: sign-up off, private defaults, public visibility disabled, 2FA required for admins, admin mode (re-auth for admin actions), Git over HTTPS only with tokens. | `roles/gitlab/files/settings.rb` |
| G4 | Webhooks/integrations can call internal addresses (SSRF). | GitLab used to reach other servers. | Local requests from webhooks, integrations and system hooks disallowed. | `settings.rb` |
| G5 | Initial root password written to `/etc/gitlab/initial_root_password`. | Readable credential on disk. | Random password from SOPS, passed only as an environment variable on first install. | `roles/gitlab/tasks/main.yml` |
| G6 | GitLab's nginx reachable by anything on the servers net; spoofed `X-Forwarded-For`. | Bypassing the proxy, forged client IPs in logs and rate limits. | Proxmox firewall: 80/5050 only from the proxy (10.10.10.1), SSH only from VPN/bastion. Real IP trusted only from 10.10.10.1. | `tofu/stacks/gitlab`, `gitlab.rb.j2` |
| G7 | Telemetry (usage ping), Gravatar. | Data leaves the homelab. | Off. | `gitlab.rb.j2`, `settings.rb` |
| G8 | CI jobs are arbitrary code; common runner setups run them as root (Docker socket, privileged DinD). | Job → root on the runner → everything it can reach. | Docker executor on **rootless Podman**; the runner service and jobs run as `gitlab-runner`; `privileged = false`, `no-new-privileges`; the runner is a VM (own kernel), not an LXC. | `roles/gitlab_runner` |
| G9 | Runner can reach the whole servers net, Proxmox and the home LAN. | Lateral movement from a malicious job. | Proxmox firewall on the runner: egress only to DNS/proxy on the firewall, the monitoring VM and the internet; all private ranges dropped and logged; ingress SSH from VPN/bastion only. | `tofu/stacks/gitlab` |
| G10 | Runner registration with long-lived tokens. | Leaked token registers rogue runners. | Authentication-token flow: a one-day root token limited to `create_runner` + `admin_mode` creates the runner and is revoked right away. Runner token only in `config.toml` (0600, owned by gitlab-runner). | `roles/gitlab_runner/tasks/register.yml` |
| G11 | Runner and GitLab drift apart in version. | Incompatibilities. | Runner pinned to GitLab's minor (19.6), patches automatic. | `roles/gitlab_runner/defaults/main.yml` |
| G12 | Images and volumes pile up. | Full disk stops CI. | Weekly `podman system prune` (older than 7 days). | `podman-prune.timer` |
| B1 | OpenBao starts uninitialised; root token and unseal keys are shown once. | Lost keys = lost secrets; leaked keys = all secrets. | Initialised by Ansible: Shamir 3 shares / threshold 2, stored in SOPS (age) + KeePassXC; Ansible unseals after reboots. No auto-unseal: the static seal would put the key on the same disk. | `roles/openbao/tasks/unseal.yml`, [unsealing](gitlab.md#unsealing) |
| B2 | Root token kept. | A leaked root token is full control. | Accepted until Keycloak runs: then OIDC admin login, root token revoked and regenerated only when needed. | follow-up |
| B3 | No audit trail by default. | Secret reads go unnoticed. | File audit device declared in the config (API creation stays disabled), daily rotation, 14 days. | `openbao.hcl.j2` |
| B4 | The package's TLS certificate has no DNS name; clients end up skipping verification. | MITM on the servers net. | Own certificate for `bao.corp.dvpdev.me` + IPs, TLS 1.2+. Moves to step-ca (ACME) once it is live. | `roles/openbao/tasks/main.yml` |
| B5 | Secrets manager next to everything else on one L2 net. | Anything on the servers net probes the API. | Not behind the proxy (no home LAN access); Proxmox firewall: 8200 from servers + VPN, SSH from VPN/bastion; a VM, not an LXC. | `tofu/stacks/openbao` |
| B6 | Release integrity. | Tampered package. | `.deb` sha256 pinned from `checksums.txt`, whose GPG signature was verified against the OpenBao release key. | `roles/openbao/defaults/main.yml` |
| B7 | Recent advisories (2.5.x: audit header leak CVE-2026-46358, cross-namespace leases CVE-2026-45808, JWT XSS CVE-2026-33758). | Known holes. | 2.7.3 (latest) includes the fixes. Upgrade = version + sha256 change. | `roles/openbao/defaults/main.yml` |
| X1 | A Proxmox VM firewall with `ipfilter` needs an `ipfilter-net0` IP set: Proxmox doesn't fill it from cloud-init for VMs, and the empty set blocks all IPv4. | Broken VM, or ipfilter turned off to "fix" it. | IP set with the VM's own address in each stack. | `tofu/stacks/gitlab`, `tofu/stacks/openbao` |

Manual for **D.**: on the first GitLab login as root, set up 2FA (GitLab asks). Copy the
OpenBao unseal keys and root token into KeePassXC, then delete `~/homelab/.secrets/openbao-init.json`.

## Let's Encrypt on the proxy

Scope: public certificates for the reverse proxy via Cloudflare DNS-01 ([pki](pki.md#lets-encrypt-on-the-proxy)).
Checked on 2026-12-16 against os-caddy 2.2.5 / Caddy 2.11.9 on OPNsense 26.7.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| L1 | A Cloudflare token with broad rights (global API key, all zones, account settings). | A leaked token takes over the public domain (MX, web, NS records). | Scoped API token: only Zone → DNS → Edit on `dvpdev.me`, one-year expiry, optional client IP filter. Never the global API key. | D. (Cloudflare), [pki](pki.md#lets-encrypt-on-the-proxy) |
| L2 | The token sits in a config file on the firewall and could leak through logs or `--diff`. | Token in session logs or Ansible output. | SOPS in the repo; on the firewall only in `caddy.d/homelab-acme.global`, mode 0600; the Ansible task has `no_log` and `diff: false`; not in config.xml or its backups. | `roles/opnsense/tasks/main.yml` |
| L3 | Certificate Transparency publishes every name a public CA signs. | Internal service names become public knowledge (useful for reconnaissance). | One wildcard `*.corp.dvpdev.me`; individual names never reach the logs. They are still not resolvable or reachable from the internet. | `templates/homelab.conf.j2` |
| L4 | A wildcard key covers every name. | Stealing it allows impersonating any `corp.dvpdev.me` name. | The key stays on the firewall, which already terminates all proxied TLS; a firewall compromise would expose the traffic anyway. Names other than the configured routes are dropped (`abort`). | accepted |
| L5 | DNS-01 propagation checks against the local Unbound, which answers `corp.dvpdev.me` itself. | Failed or stuck validations (rate limit: 5 failures per hour). | Caddy checks propagation against 1.1.1.1/1.0.0.1. | `homelab-acme.global.j2` |

## dev (work machine)

Scope: VM 210 on the dev net ([design](dev.md)). Agents run here with D.'s logins and sudo.

| # | Finding | Risk | Fix | Where |
| --- | --- | --- | --- | --- |
| D1 | Agents run arbitrary code and read untrusted content. | A tricked agent attacks the servers, the host or the home LAN. | Own net: internet and the reverse proxy only, everything private blocked and logged. | OPNsense rules 320–340 |
| D2 | The desktop starts at boot and never locks, and the keyring with the apps' logins has no password. | Whoever reaches the session is logged in. | Only Remote Desktop (password, see D6) and a shell as `d` (SSH, keys only) reach it; the VM's own screen shows a text login. Accepted: anyone with the disk or a shell as `d` can read the saved logins. | `roles/workstation` |
| D3 | Software from vendors outside Ubuntu. | A tampered package. | Signed apt repos with pinned key fingerprints; T3 Code pinned by SHA-256. ChatGPT and the two command-line installers publish no pinned checksum here and are trusted over HTTPS. | `roles/workstation` |
| D4 | Passwordless sudo and saved logins (GitHub, Claude, OpenAI). | A tricked agent can use those accounts. | Accepted: that is the machine's purpose. Give accounts only the access they need. | accepted |
| D5 | No backups (by decision). | Losing the disk loses unpushed work. | Accepted: push to git. | accepted |
| D6 | Remote Desktop (3389) signs in with a password, unlike SSH. | Password guessing. | The firewall lets only the admin VPN into the dev net; long random password from SOPS; TLS 1.2+ only; root refused. Accepted: no lockout, a self-signed certificate, and xrdp updates only take effect at the next reboot. | `roles/workstation`, OPNsense rule 403 |
