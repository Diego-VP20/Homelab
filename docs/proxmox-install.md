# Proxmox VE installation

How Proxmox VE 9.2 was installed on the DL380 Gen10.

## Target layout

| Setting | Value |
|---------|-------|
| Version | Proxmox VE 9.2 (Debian 13 "Trixie") |
| Disk | Single 1 TB SSD, `ext4` root + LVM-thin for guests |
| Management NIC | First port of the HPE 331i (usually `eno1`), static IP |
| Install method | iLO 5 virtual media (ISO), fallback USB stick |
| Web UI | `https://<host-ip>:8006` |

The single SSD has no redundancy. Once a second SSD is added, the plan is to
switch the P408i-a to HBA mode and rebuild on a ZFS mirror (switching modes
deletes existing arrays, so back up first).

## 1. Prepare

1. Download the Proxmox VE 9.2 ISO from <https://www.proxmox.com/en/downloads>
   and check its SHA256 against the one on the download page.
2. Pick a static IP for the host on the LAN (outside the router's DHCP range)
   and note the gateway and DNS server.
3. Connect the first 331i port (left-most of the four 1 GbE ports) to the
   network, ideally through a switch rather than a passive splitter.

## 2. Make the SSD visible to the installer

The P408i-a runs firmware 1.98, which predates "mixed mode". Unconfigured
drives are therefore not passed through to the OS, so the SSD needs a logical
drive:

1. Boot and press **F10** (Intelligent Provisioning), open
   **Smart Storage Administrator**.
2. Select the P408i-a, **Create Array**, pick the SSD, **RAID 0**, accept the
   defaults, and save.

If the SSD already shows up in the Proxmox installer, skip this step.

## 3. Boot the ISO via iLO virtual media

1. Log in to iLO (`https://<ilo-ip>`) with an account that has the
   *Virtual Media* and *Remote Console* privileges.
2. Open **Remote Console** → **HTML5 Console**.
3. In the console toolbar, click the disc icon → **CD/DVD** → **Local *.iso
   file** and select the Proxmox ISO.
4. Power on or reset the server, press **F11** (One-Time Boot Menu), and pick
   **iLO Virtual CD-ROM**.

Fallback: write the ISO to a USB stick (Rufus in DD mode, or
`dd if=proxmox-ve_9.2-*.iso of=/dev/sdX bs=4M`), plug it in, and pick it in F11.

## 4. Run the installer

1. Choose **Install Proxmox VE (Graphical)**.
2. **Target harddisk**: the 1 TB logical drive. Under **Options** keep
   `ext4` (the installer creates the `local-lvm` thin pool automatically).
3. **Location**: Switzerland, timezone Europe/Zurich, keyboard Swiss German.
4. **Password and email**: set a strong root password and a real email for
   alerts.
5. **Management network**: select the first 331i port (`eno1` or similar,
   check the MAC against the iLO *Network* page), set the hostname
   (e.g. `pve.home.arpa`), the static IP in CIDR form, gateway and DNS.
6. Confirm and install. Eject the virtual media when prompted and reboot.

## 5. First boot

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
lvs                 # data thin pool should exist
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
