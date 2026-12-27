# Malware-analysis VM: a stealth Windows 11 on the lab net (internet only). This stack builds the VM, stopped and
# empty, with hardware a real PC would have: SATA SSD, Intel e1000e NIC, UEFI + Secure Boot +
# TPM 2.0, no VirtIO, no guest agent, no balloon, no tablet. Everything that needs root@pam
# (the QEMU `args` that hide the hypervisor and set the Dell firmware/disk/RAM identity) and the
# unattended install are done by Ansible (roles/lab_win11). See docs/lab-win11.md.
locals {
  data = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml"))
  host = local.data.homelab_hosts["lab-win11"]
  id   = local.host.identity
}

resource "proxmox_virtual_environment_vm" "lab_win11" {
  name          = "lab-win11"
  description   = "Malware analysis: Windows 11 disguised as a Dell Precision 7920. Assume it is infected. Docs: docs/lab-win11.md"
  vm_id         = local.host.vmid
  node_name     = var.proxmox_node
  tags          = ["lab", "lab-win11"]
  on_boot       = false         # malware lab: only runs when someone starts it
  started       = false         # Ansible installs Windows and starts it
  machine       = "pc-q35-11.1" # pinned like Proxmox does for Windows: a newer QEMU machine type looks like new hardware to Windows
  bios          = "ovmf"
  tablet_device = false # "QEMU USB Tablet" is a VM giveaway
  boot_order    = ["sata0"]

  cpu {
    type  = "host" # replaced by the args (-hypervisor, kvm=off), see roles/lab_win11
    cores = local.host.cores
  }

  memory {
    dedicated = local.host.memory_mb
    floating  = 0 # no virtio balloon device
  }

  efi_disk {
    datastore_id      = "local-zfs"
    type              = "4m"
    pre_enrolled_keys = true # Microsoft keys: Secure Boot on
  }

  tpm_state {
    datastore_id = "local-zfs"
    version      = "v2.0"
  }

  disk {
    datastore_id = "local-zfs"
    interface    = "sata0" # AHCI, not VirtIO; model/serial/firmware set in the args
    size         = local.host.disk_gb
    discard      = "on"
    ssd          = true
  }

  network_device {
    bridge      = local.data.homelab_networks[local.host.net].bridge
    model       = "e1000e" # Intel 82574L, driver ships with Windows
    mac_address = local.id.mac
    firewall    = true # Proxmox anti-spoofing/extra filter; OPNsense does the routing policy
  }

  smbios {
    manufacturer = "Dell Inc."
    product      = "Precision 7920 Tower"
    serial       = local.id.service_tag
    sku          = "073A"
    family       = "Precision"
    version      = "Not Specified" # else QEMU puts its machine type ("pc-q35-11.1") here
    uuid         = local.id.uuid
  }

  operating_system {
    type = "win11"
  }

  lifecycle {
    # Ansible owns these: install CDs, root-only args, and the power state.
    ignore_changes = [started, cdrom, kvm_arguments]
  }
}
