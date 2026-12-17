# OpenBao (bao): the secrets manager. VM from hosts.yml (service: openbao), configured by
# ansible/roles/openbao. Not behind the reverse proxy: API/UI only from the servers net and the
# admin VPN. See docs/gitlab.md#openbao.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "openbao"
}

locals {
  host = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml")).homelab_hosts.bao
  vpn  = "10.99.0.0/24"
  ssh  = "10.99.0.0/24,10.10.10.13" # admin VPN and the bastion
}

# Proxmox firewall on the VM, enforced on the host.
resource "proxmox_virtual_environment_firewall_options" "bao" {
  node_name     = var.proxmox_node
  vm_id         = local.host.vmid
  enabled       = true
  input_policy  = "DROP"
  output_policy = "ACCEPT"
  ipfilter      = true
  macfilter     = true
  depends_on    = [module.vms]
}

# ipfilter: the VM may only send from its own address (an empty set would block everything).
resource "proxmox_virtual_environment_firewall_ipset" "bao" {
  node_name = var.proxmox_node
  vm_id     = local.host.vmid
  name      = "ipfilter-net0"
  cidr {
    name = local.host.ip
  }
  depends_on = [module.vms]
}

resource "proxmox_virtual_environment_firewall_rules" "bao" {
  node_name = var.proxmox_node
  vm_id     = local.host.vmid

  rule {
    type    = "in"
    action  = "ACCEPT"
    source  = "10.10.10.0/24,${local.vpn}"
    proto   = "tcp"
    dport   = "8200"
    comment = "OpenBao API/UI (TLS)"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    source  = local.ssh
    proto   = "tcp"
    dport   = "22"
    comment = "SSH (VPN, bastion)"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    source  = "${local.vpn},10.10.10.0/24"
    macro   = "Ping"
    comment = "ping"
  }
  depends_on = [module.vms]
}

output "ips" {
  value = module.vms.ips
}
