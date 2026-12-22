# The Debian 13 and Ubuntu VMs of one service: every host in ansible/group_vars/all/hosts.yml with
# `service: <var.service>` and `os: debian` or `os: ubuntu`, built straight from the cloud image
# (no template VM to keep in sync; tofu/stacks/base downloads the image).
# Secure defaults: UEFI + Secure Boot, key-only login for the `admin` user (or `user` in hosts.yml), no password,
# Proxmox firewall on the NIC (MAC/IP spoofing protection), guest agent for clean shutdowns.
terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox" }
  }
}

locals {
  data     = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml"))
  ssh_keys = yamldecode(file("${path.module}/../../../ansible/group_vars/all/main.yml")).admin_ssh_keys
  images = {
    for os, img in { debian = local.data.homelab_images.debian_13, ubuntu = local.data.homelab_images.ubuntu_2604 } :
    os => "local:import/${try(img.file_name, basename(img.url))}"
  }
  hosts = {
    for name, h in local.data.homelab_hosts : name => merge(h, {
      net = local.data.homelab_networks[h.net]
      tag = h.net
    }) if h.service == var.service && contains(keys(local.images), h.os)
  }
}

resource "proxmox_virtual_environment_vm" "this" {
  for_each      = local.hosts
  name          = each.key
  vm_id         = each.value.vmid
  node_name     = var.node_name
  tags          = sort(distinct(concat([var.service, each.value.tag], try(each.value.tags, []))))
  on_boot       = true
  machine       = "q35"
  bios          = "ovmf"
  scsi_hardware = "virtio-scsi-single"

  cpu {
    type  = "host"
    cores = each.value.cores
  }

  memory {
    dedicated = each.value.memory_mb
  }

  efi_disk {
    datastore_id      = var.datastore_id
    type              = "4m"
    pre_enrolled_keys = true
  }

  disk {
    datastore_id = var.datastore_id
    interface    = "scsi0"
    import_from  = local.images[each.value.os]
    size         = each.value.disk_gb
    discard      = "on"
    iothread     = true
    ssd          = true
  }

  # Optional data disk (hosts.yml `data_disk_gb`), so service data never shares the OS disk.
  # In the guest: /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1 (roles/data_disk).
  # ponytail: it lives and dies with the VM; detach it in Proxmox before a destroy you want to survive.
  dynamic "disk" {
    for_each = try(each.value.data_disk_gb, 0) > 0 ? [each.value.data_disk_gb] : []
    content {
      datastore_id = var.datastore_id
      interface    = "scsi1"
      size         = disk.value
      file_format  = "raw"
      discard      = "on"
      iothread     = true
      ssd          = true
    }
  }

  network_device {
    bridge   = each.value.net.bridge
    model    = "virtio"
    firewall = true
  }

  # Ansible installs qemu-guest-agent on first run; don't block apply waiting for it.
  agent {
    enabled = true
    trim    = true
    wait_for_ip {
      disabled = true
    }
  }

  serial_device {}

  # Desktop VMs (hosts.yml `desktop: true`): a real screen, shown in the Proxmox console.
  dynamic "vga" {
    for_each = try(each.value.desktop, false) ? [1] : []
    content {
      type   = "virtio"
      memory = 64
    }
  }

  operating_system {
    type = "l26"
  }

  initialization {
    datastore_id = var.datastore_id
    ip_config {
      ipv4 {
        address = "${each.value.ip}/${split("/", each.value.net.cidr)[1]}"
        gateway = each.value.net.gateway
      }
    }
    dns {
      servers = each.value.net.dns
    }
    user_account {
      username = try(each.value.user, "admin")
      keys     = local.ssh_keys
    }
  }

  lifecycle {
    # Cloud-init only matters on first boot; later changes are Ansible's job.
    ignore_changes = [initialization]
  }
}

output "ips" {
  value = { for name, h in local.hosts : name => h.ip }
}

output "vmids" {
  value = { for name, vm in proxmox_virtual_environment_vm.this : name => vm.vm_id }
}
