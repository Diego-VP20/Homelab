# OPNsense: firewall, router, reverse proxy and WireGuard for the internal nets.
# This stack only builds the VM, stopped and with an empty disk. On first deploy Ansible
# (roles/opnsense) writes the verified nano image onto the disk, boots it once with a
# bootstrap config.xml and manages the configuration from then on. See docs/opnsense.md.
# (Proxmox can't decompress .bz2 for the import content type, hence no import_from.)
locals {
  data = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml"))
  host = local.data.homelab_hosts.opnsense
  nets = local.data.homelab_networks
}

resource "proxmox_virtual_environment_vm" "opnsense" {
  name          = "opnsense"
  vm_id         = local.host.vmid
  node_name     = var.proxmox_node
  tags          = ["lab", "lan", "opnsense", "servers"]
  on_boot       = true
  started       = false # Ansible does the first boot (bootstrap), see roles/opnsense
  machine       = "q35"
  scsi_hardware = "virtio-scsi-single"
  boot_order    = ["scsi0"]

  cpu {
    type  = "host" # AES-NI and friends for VPN crypto
    cores = local.host.cores
  }

  memory {
    dedicated = local.host.memory_mb
    floating  = 0 # no ballooning on the firewall
  }

  disk {
    datastore_id = "local-zfs"
    interface    = "scsi0"
    size         = local.host.disk_gb
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  # Order matters: OPNsense sees them as vtnet0 (WAN), vtnet1 (servers), vtnet2 (lab),
  # vtnet3 (dev). New nets go last, so the others keep their number.
  # No Proxmox NIC firewall: OPNsense routes for other addresses, which the Proxmox
  # anti-spoofing filter would drop, and it is the firewall for these nets itself.
  dynamic "network_device" {
    for_each = ["lan", "servers", "lab", "dev"]
    content {
      bridge   = local.nets[network_device.value].bridge
      model    = "virtio"
      firewall = false
    }
  }

  # Bootstrap ISO goes here once (Ansible), empty otherwise.
  cdrom {
    interface = "ide2"
    file_id   = "none"
  }

  serial_device {}
  vga {
    type = "serial0"
  }

  operating_system {
    type = "other"
  }

  lifecycle {
    ignore_changes = [started, cdrom]
  }
}
