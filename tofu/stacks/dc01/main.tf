# dc01: Windows Server 2025 Core domain controller (AD DS, DNS, AD CS). See docs/dc01.md.
# This stack downloads the checksum-verified Windows and VirtIO ISOs and builds the VM stopped,
# with an empty disk and the Windows ISO (ide2). On first deploy Ansible (roles/dc01) adds the
# VirtIO CD (ide0) and an answer-file CD (ide3), boots the unattended install, removes both
# CDs and takes over over WinRM. (The provider manages only one CD drive.)
# No template VM: dc01 is the only Windows Server so far.
locals {
  data = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml"))
  host = local.data.homelab_hosts.dc01
  net  = local.data.homelab_networks[local.host.net]
  isos = local.data.windows_isos
}

resource "proxmox_download_file" "virtio" {
  node_name           = var.proxmox_node
  datastore_id        = "local"
  content_type        = "iso"
  url                 = local.isos.virtio.url
  file_name           = basename(local.isos.virtio.url)
  checksum            = local.isos.virtio.sha256
  checksum_algorithm  = "sha256"
  overwrite_unmanaged = true
}

resource "proxmox_download_file" "server" {
  node_name           = var.proxmox_node
  datastore_id        = "local"
  content_type        = "iso"
  url                 = local.isos.server_2025.url
  file_name           = basename(local.isos.server_2025.url)
  checksum            = local.isos.server_2025.sha256
  checksum_algorithm  = "sha256"
  overwrite_unmanaged = true
}

resource "proxmox_virtual_environment_vm" "dc01" {
  name          = "dc01"
  vm_id         = local.host.vmid
  node_name     = var.proxmox_node
  tags          = ["dc01", local.host.net]
  on_boot       = true
  started       = false         # Ansible does the first boot (unattended install), see roles/dc01
  machine       = "pc-q35-11.1" # Proxmox pins the machine version for Windows guests (stable virtual hardware)
  bios          = "ovmf"
  scsi_hardware = "virtio-scsi-single"
  boot_order    = ["scsi0", "ide2"] # empty disk falls through to the installer once

  cpu {
    type  = "host"
    cores = local.host.cores
  }

  memory {
    dedicated = local.host.memory_mb
    floating  = 0 # no ballooning on the DC
  }

  efi_disk {
    datastore_id      = "local-zfs"
    type              = "4m"
    pre_enrolled_keys = true # Secure Boot on
  }

  tpm_state {
    datastore_id = "local-zfs"
    version      = "v2.0"
  }

  disk {
    datastore_id = "local-zfs"
    interface    = "scsi0"
    size         = local.host.disk_gb
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  network_device {
    bridge   = local.net.bridge
    model    = "virtio"
    firewall = true
  }

  cdrom {
    interface = "ide2"
    file_id   = proxmox_download_file.server.id
  }

  # Installed from the VirtIO ISO on first logon; don't block apply waiting for it.
  agent {
    enabled = true
    trim    = true
    wait_for_ip {
      disabled = true
    }
  }

  operating_system {
    type = "win11" # also right for Server 2022/2025 (Hyper-V enlightenments)
  }

  lifecycle {
    ignore_changes = [started, cdrom, boot_order]
  }
}
