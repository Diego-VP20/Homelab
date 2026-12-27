# OPNsense

The firewall and router for the internal nets, the reverse proxy for every service and the
admin VPN. VM 101, OPNsense 26.7 (nano image), built by `tofu/stacks/opnsense` and configured
by `ansible/roles/opnsense`. Security findings and fixes: [security](security.md#opnsense).

## Network

```
home LAN 192.168.0.0/24 ── vtnet0 WAN 192.168.0.4 ─┐
                                                   │ OPNsense
servers 10.10.10.0/24 (vmbr1) ── vtnet1 10.10.10.1 ┤ (default gw 192.168.0.1)
lab 10.66.0.0/24 (vmbr2) ─────── vtnet2 10.66.0.1  ┤
dev 10.20.0.0/24 (vmbr3) ─────── vtnet3 10.20.0.1  ┤
admin VPN 10.99.0.0/24 ───────── wg0 10.99.0.1     ┘
```

| From → to | Allowed |
| --- | --- |
| home LAN → firewall | reverse proxy 80/443, DNS 53, WireGuard 51820/udp, ping; SSH 22 and web UI 8443 (management) |
| home LAN → servers, lab, dev | nothing (only through the proxy or the VPN) |
| servers → firewall | DNS, proxy, ping |
| servers → internet | yes (NAT on 192.168.0.4) |
| servers → home LAN, lab, dev, VPN | blocked and logged |
| lab → firewall | nothing (the lab uses public DNS) |
| lab → internet | yes (NAT on 192.168.0.4), except TCP 22, 23, 25, 135, 139, 445, 465, 587 and 3389 |
| lab → home LAN, servers, VPN | blocked and logged |
| dev → firewall | DNS, proxy, ping |
| dev → internet | yes (NAT on 192.168.0.4) |
| dev → home LAN, servers, lab, VPN | blocked and logged |
| admin VPN → servers, lab, dev, firewall | yes (SSH into servers only via the [bastion](bastion.md)) |

No DHCP anywhere: every machine has a static address (cloud-init). No IPv6.

## How it is managed

- `config.xml` is merged, not replaced: `files/merge_config.py` writes the parts in
  `templates/managed.xml.j2` (interfaces, gateway, rules, WireGuard, DNS, Caddy, SSH, web UI,
  root account) and keeps everything OPNsense adds itself. Each change leaves a backup in
  System → Configuration → History.
  After a merge, `files/resave_models.php` loads the managed settings through OPNsense's own
  models: it rejects invalid values (the run fails before anything is reloaded) and fills in
  defaults the template leaves out.
- **Changes in the web UI to managed parts are overwritten on the next deploy.** Change the
  template instead. The UI is fine for looking, and for things the template doesn't manage.
- `make deploy` (or `ansible-playbook site.yml --limit firewall`) applies it; a change reloads
  the services (`rc.reload_all`), which briefly interrupts traffic.
- Upgrades to the latest patch: `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit firewall --tags upgrade`
  (reboots if the kernel changed). Major upgrades (26.7 → 27.1): web UI, after reading the notes.
- Logins: SSH as root with the admin key; web UI `https://192.168.0.4:8443` as root, password
  `OPNSENSE_ROOT_PASSWORD` in `secrets.sops.yaml` (`mise exec -- sops -d secrets.sops.yaml`).

### First boot (bootstrap)

OPNsense has no cloud-init, so `tasks/bootstrap.yml` does it once, on the Proxmox host:

1. Downloads the nano image, checks it against the signed checksum (`opnsense_image` in
   `hosts.yml`) and writes it onto the VM's empty disk.
2. Builds a CD with `conf/config.xml` (release defaults + managed parts) and inserts it.
3. Unplugs the WAN NIC (`link_down=1`), boots, and answers OPNsense's config importer on the
   serial console (`files/bootstrap_console.py`). A failed import would boot the defaults,
   which run a DHCP server on the first NIC: the home LAN. That's why the NIC stays unplugged
   until the console shows our hostname.
4. Plugs the NIC in, waits for SSH, removes the CD and the secrets, and writes
   `/var/lib/homelab/opnsense-101.bootstrapped` on the host. Delete that file (and re-run) only
   to rebuild the firewall from scratch: the disk is overwritten.

Then the normal run updates to the latest patch and installs the Caddy plugin.

## Reverse proxy: how a service registers

1. Add the route to `ansible/group_vars/all/proxy.yml`:
   ```yaml
   homelab_proxy_routes:
     - name: git                     # → git.corp.dvpdev.me
       backend: http://10.10.10.30   # scheme://ip[:port] on the servers net
   ```
2. Run the firewall play. It adds a Caddy site (`/usr/local/etc/caddy/caddy.d/homelab.conf`)
   and a DNS record `git.corp.dvpdev.me → 192.168.0.4` in Unbound.
   Optional `public_paths: [/app/*, ...]`: only those paths answer from home and servers,
   everything else (admin UIs, APIs) only from the admin VPN (404 otherwise). Don't name a
   route like a machine in `hosts.yml`: both get a DNS record.
3. Nothing to open on OPNsense: the firewall may always reach the servers net. If the
   service runs its own host firewall, allow its port from 10.10.10.1.

Notes for services:
- The proxy terminates TLS. Prefer plain `http://` backends. `https://` backends are
  verified against the homelab root, with the backend's `<host>.corp.dvpdev.me` (from its IP
  in `hosts.yml`) as server name; see [pki](pki.md).
- The proxy talks to backends from 10.10.10.1. Services that need the client's address get it
  from `X-Forwarded-For` (trust 10.10.10.1 only).
- Certificates: one Let's Encrypt wildcard `*.corp.dvpdev.me` via Cloudflare DNS-01
  (`templates/homelab-acme.global.j2`), so devices trust it out of the box. All routes are
  host matchers inside that one site (`templates/homelab.conf.j2`); unknown names are dropped.
  Details: [pki](pki.md#lets-encrypt-on-the-proxy).
- Anything that isn't HTTP(S) (SSH, RDP, databases) goes over the admin VPN, not the proxy.

## DNS

- Unbound on the firewall answers on WAN (home), servers, lab and VPN. It resolves
  the internet itself (DNSSEC on) and holds `corp.dvpdev.me` records: one per proxy route
  (→ 192.168.0.4) and one per machine in `hosts.yml` (→ its IP).
- Home devices: send only `corp.dvpdev.me` to 192.168.0.4 (split DNS), e.g. on Linux
  `resolvectl dns <if> 192.168.0.4 && resolvectl domain <if> ~corp.dvpdev.me`; on Windows
  `Add-DnsClientNrptRule -Namespace ".corp.dvpdev.me" -NameServers 192.168.0.4`.
- Once dc01 exists, Unbound forwards the rest of `corp.dvpdev.me` (AD's SRV records, dynamic
  names) to 10.10.10.10. Its own records above still win, so names resolve when dc01 is down;
  AD DNS gets the same records from the same YAML ([dc01](dc01.md#dns)).

## Admin VPN (WireGuard)

- Server on 192.168.0.4:51820, tunnel 10.99.0.0/24. Peers in `roles/opnsense/defaults/main.yml`
  (public keys only). Client configs with the private keys live in
  `~/homelab/.secrets/wireguard/<peer>.conf` on D.'s machines (moved by the USB sync), never
  in the repo.
- Windows: import `d-windows.conf` into the WireGuard app; WSL uses it too. Debian:
  `sudo cp d-debian.conf /etc/wireguard/homelab.conf && sudo wg-quick up homelab`.
- The tunnel only carries the internal nets. From outside home it works over Tailscale
  (the LAN subnet route reaches 192.168.0.4).
- New peer: generate a keypair (`wg genkey | tee k | wg pubkey`), add it with the next free IP.

## Lab net

10.66.0.0/24 holds one machine, the malware-analysis VM ([lab-win11](lab-win11.md), 10.66.0.20).
Assume it is infected. It has internet access on purpose (NAT on 192.168.0.4), but can't reach the
home LAN, the servers, the VPN, the proxy or anything on the firewall. It uses public DNS, because
ours would tell malware the name and address of every server. The ports malware uses to send spam or
spread (SMTP, SMB, RDP, SSH, Telnet) are blocked and logged, so it can't do that from our address.
Nothing on the home LAN or servers net can start a connection to it; admin access
is over the VPN.
