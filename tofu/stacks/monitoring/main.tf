# mon (10.10.10.20): Prometheus, Alertmanager, Grafana, Loki. See docs/monitoring.md.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "monitoring"
}

locals {
  hosts   = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml"))
  mon     = local.hosts.homelab_hosts.mon
  servers = local.hosts.homelab_networks.servers.cidr
  proxy   = local.hosts.homelab_hosts.opnsense.ip # reverse proxy and syslog sender
  vpn     = "10.99.0.0/24"                        # admin WireGuard (roles/opnsense)
  bastion = "10.10.10.13"
}

# Proxmox firewall on the VM's NIC: drop everything that isn't listed, and only let the VM
# send from its own address (ipfilter).
resource "proxmox_virtual_environment_firewall_ipset" "ipfilter" {
  node_name = var.proxmox_node
  vm_id     = local.mon.vmid
  name      = "ipfilter-net0"
  cidr {
    name = local.mon.ip
  }
  depends_on = [module.vms]
}

resource "proxmox_virtual_environment_firewall_rules" "mon" {
  node_name = var.proxmox_node
  vm_id     = local.mon.vmid

  rule {
    type    = "in"
    action  = "ACCEPT"
    macro   = "SSH"
    source  = "${local.vpn},${local.bastion}"
    comment = "Admin SSH from the VPN and the bastion"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "3000"
    source  = local.proxy
    comment = "Grafana, through the reverse proxy only"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "9091,3100"
    source  = local.servers
    comment = "Metrics and logs pushed by Alloy on every server"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "9090,9093"
    source  = local.vpn
    comment = "Prometheus and Alertmanager UIs for the admin"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "1514"
    source  = local.proxy
    comment = "Firewall logs (syslog) from OPNsense"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    macro   = "Ping"
    source  = "${local.servers},${local.vpn}"
    comment = "Ping"
  }
  depends_on = [module.vms]
}

resource "proxmox_virtual_environment_firewall_options" "mon" {
  node_name     = var.proxmox_node
  vm_id         = local.mon.vmid
  enabled       = true
  ipfilter      = true
  macfilter     = true
  input_policy  = "DROP"
  output_policy = "ACCEPT"
  depends_on    = [proxmox_virtual_environment_firewall_ipset.ipfilter, proxmox_virtual_environment_firewall_rules.mon]
}
