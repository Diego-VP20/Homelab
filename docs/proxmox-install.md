# Proxmox VE installation

How Proxmox VE 9.2 was installed on the DL380 Gen10.

## Target layout

| Setting | Value |
|---------|-------|
| Version | Proxmox VE 9.2 (Debian 13 "Trixie") |
| Disk | Single 1 TB SSD, ZFS (single-disk "raid0" pool `rpool`) |
| Management NIC | HPE 331i port 1 (MAC `08:f1:ea:ea:8b:70`), static `192.168.0.10/24` |
| Hostname | `pve.home.arpa` |
| Install method | Unattended install (answer file baked into the ISO), booted via iLO virtual media |
| Web UI | `https://192.168.0.10:8006` |

The single SSD has no redundancy. ZFS was chosen so that a second SSD can be
added later with `zpool attach` (plus copying the boot partition with
`proxmox-boot-tool`) to turn the pool into a mirror without reinstalling.

## Storage controller

The P408i-a is in **Mixed mode**: drives without a logical drive are passed
through to the OS as raw disks. The SSD therefore needs **no array**; leave
it unconfigured so ZFS sees the disk directly and SMART works. This can be
checked via Redfish under `Systems/1/SmartStorage/ArrayControllers`.

## 1. Build the auto-install ISO (WSL / Debian)

1. Download the Proxmox VE ISO from <https://www.proxmox.com/en/downloads>
   and check its SHA256 against the one on the download page.
2. Install the tooling from the Proxmox no-subscription repository:

   ```bash
   sudo curl -fso /usr/share/keyrings/proxmox-archive-keyring.gpg \
     https://enterprise.proxmox.com/debian/proxmox-archive-keyring-trixie.gpg
   printf 'Types: deb\nURIs: http://download.proxmox.com/debian/pve\nSuites: trixie\nComponents: pve-no-subscription\nSigned-By: /usr/share/keyrings/proxmox-archive-keyring.gpg\n' \
     | sudo tee /etc/apt/sources.list.d/pve-install-repo.sources
   sudo apt update && sudo apt install -y proxmox-auto-install-assistant xorriso
   ```

3. Write `answer.toml` (keep it and the password out of the repo):

   ```toml
   [global]
   keyboard = "de-ch"
   country = "ch"
   fqdn = "pve.home.arpa"
   mailto = "root@pve.home.arpa"
   timezone = "Europe/Zurich"
   root-password-hashed = "<output of: openssl passwd -6>"
   reboot-on-error = false

   [network]
   source = "from-answer"
   cidr = "192.168.0.10/24"
   gateway = "192.168.0.1"
   dns = "192.168.0.1"
   filter.ID_NET_NAME_MAC = "*08f1eaea8b70"

   [disk-setup]
   filesystem = "zfs"
   zfs.raid = "raid0"
   filter.ID_MODEL = "*Vi550*"
   ```

4. Validate and build:

   ```bash
   proxmox-auto-install-assistant validate-answer answer.toml
   proxmox-auto-install-assistant prepare-iso proxmox-ve_9.2-1.iso \
     --fetch-from iso --answer-file answer.toml
   ```

## 2. Boot the ISO via iLO virtual media

Two ways to attach the ISO:

- **URL (preferred):** serve the ISO over HTTP on the LAN and attach it with
  Redfish `Managers/1/VirtualMedia/2/Actions/VirtualMedia.InsertMedia`
  (`Image`, `Inserted: true`, `WriteProtected: true`). The web server **must
  support HTTP Range requests** (206 responses); Python's `http.server` does
  not, and iLO then fails to boot the media. When serving from WSL with
  mirrored networking, allow the port in the Hyper-V firewall (admin
  PowerShell):

  ```powershell
  New-NetFirewallHyperVRule -Name WSL-HTTP-8080 -DisplayName "WSL HTTP 8080" `
    -Direction Inbound -VMCreatorId '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}' `
    -Protocol TCP -LocalPorts 8080 -Action Allow
  ```

- **Local file:** HTML5 Remote Console → disc icon → **CD/DVD → Local *.iso
  file**. The ISO streams from that browser tab, so the tab must stay open for
  the whole install. Opening the console from another device ends the stream
  and the install fails with `device offline, dev sr0`.

Then boot it once: reset the server and press **F11** (or **F9 → One-Time
Boot Menu**) and pick **iLO Virtual USB 3 : iLO Virtual CD-ROM**. Setting a
one-time boot override via Redfish (`Systems/1` `Boot`) needs the *Configure
iLO Settings* privilege. Without it, the default UEFI boot order tries
network boot on every NIC first and never reaches the virtual CD.

In the Proxmox boot menu choose **Install Proxmox VE (Automated)**. The
install takes about 6 minutes and reboots on its own. Eject the virtual media
right after that reboot. The installer adds a **Linux Boot Manager** entry at
the top of the UEFI boot order, so the server boots from the SSD.

iLO account privileges used: Virtual Media, Virtual Power and Reset, Host
BIOS, Host Storage (remove them again when done).

## 3. Network after the install

The data port needs a cable. With only one cable available, either use a
switch, or enable **iLO Shared Network Port** (LOM, port 1) and move the
cable from the dedicated iLO port to 331i port 1, so iLO and Proxmox share
it.

## 4. First boot

Open `https://<host-ip>:8006`, log in as `root`, realm *Linux PAM*.

### Repositories (no subscription)

In **Datacenter → <node> → Updates → Repositories**:

1. Disable the `pve-enterprise` and Ceph enterprise repositories.
2. **Add** → **No-Subscription**.

Then update from the node shell:

```bash
apt update && apt full-upgrade -y
reboot
```

### Sanity checks

```bash
pveversion
zpool status        # rpool should be ONLINE
ip -br a            # vmbr0 should carry the static IP
```

Also check the SSD in iLO (**System Information → Storage**) now that an OS is
running, because of the blinking bay LED seen before the install.

## Notes

- One vCPU equals one host thread. Keep single VMs at 12 vCPU or fewer and
  enable NUMA on larger VMs (2 sockets, only 2 of 6 memory channels per CPU
  populated).
- Backups must not live only on the same SSD. Use an external target or
  Proxmox Backup Server.
- Never expose iLO or the Proxmox web UI directly to the internet.
- Remote access goes through Tailscale only: the Windows desktop on the LAN
  is a subnet router advertising `192.168.0.0/24` (route approved in the
  Tailscale admin console, key expiry disabled for that machine).
