# Proxmox firewall on a VM's NIC: inbound DROP except the listed ports, and the VM may only
# send from its own IP and MAC (ipfilter/macfilter), so a compromised neighbour can't pose as
# the bastion or the proxy. Enforced on the host, so a root shell in the guest can't turn it off.
terraform {
  required_providers {
    proxmox = { source = "bpg/proxmox" }
  }
}

variable "vm_id" { type = number }
variable "ip" { type = string }
variable "node_name" {
  type    = string
  default = "pve"
}
variable "allow" {
  description = "Extra inbound TCP: [{ port, source, comment }]."
  type        = list(object({ port = number, source = string, comment = string }))
  default     = []
}

locals {
  # Admin access for every VM: SSH and ping from the admin VPN and the bastion.
  admin = [
    { proto = "tcp", port = "22", source = "10.99.0.0/24", comment = "SSH from the admin VPN" },
    { proto = "tcp", port = "22", source = "10.10.10.13", comment = "SSH from the bastion" },
    { proto = "icmp", port = null, source = "10.99.0.0/24,10.10.10.0/24", comment = "ping" },
  ]
  rules = concat(local.admin, [for a in var.allow : merge(a, { proto = "tcp", port = tostring(a.port) })])
}

resource "proxmox_virtual_environment_firewall_ipset" "ipfilter" {
  node_name = var.node_name
  vm_id     = var.vm_id
  name      = "ipfilter-net0"
  comment   = "Addresses net0 may send from"
  cidr {
    name = var.ip
  }
}

resource "proxmox_virtual_environment_firewall_rules" "in" {
  node_name = var.node_name
  vm_id     = var.vm_id
  dynamic "rule" {
    for_each = local.rules
    content {
      type    = "in"
      action  = "ACCEPT"
      proto   = rule.value.proto
      dport   = rule.value.port
      source  = rule.value.source
      comment = rule.value.comment
    }
  }
}

resource "proxmox_virtual_environment_firewall_options" "this" {
  node_name     = var.node_name
  vm_id         = var.vm_id
  enabled       = true
  input_policy  = "DROP"
  output_policy = "ACCEPT"
  macfilter     = true
  ipfilter      = true
  dhcp          = false
  ndp           = false
  radv          = false
  log_level_in  = "nolog"

  # Rules and ipset first, so the VM is never firewalled without its allow list.
  depends_on = [proxmox_virtual_environment_firewall_ipset.ipfilter, proxmox_virtual_environment_firewall_rules.in]
}
