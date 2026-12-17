# k3s: D.'s Kubernetes playground, 1 server (k3s01) + 1 agent (k3s02). See docs/k3s.md.
# Ansible (roles/k3s) installs and hardens k3s. This stack builds the VMs and their
# Proxmox firewall: everything else on the servers net is shared with core services,
# so the nodes only accept what the cluster needs (docs/security.md, finding K8).
module "vms" {
  source  = "../../modules/debian-vms"
  service = "k3s"
}

locals {
  data  = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml"))
  nodes = { for n, h in local.data.homelab_hosts : n => h if h.service == "k3s" }
  peers = join(",", [for h in local.nodes : h.ip])

  admin   = "10.99.0.0/24,10.10.10.13"                  # admin VPN + bastion (docs/conventions.md)
  proxy   = local.data.homelab_networks.servers.gateway # OPNsense (Caddy)
  servers = local.data.homelab_networks.servers.cidr

  # [proto, port, source, comment]
  rules = [
    ["tcp", "22", local.admin, "SSH from VPN/bastion"],
    ["tcp", "6443", "${local.admin},${local.peers}", "Kubernetes API"],
    ["tcp", "80", local.proxy, "Traefik, from the reverse proxy only"],
    ["tcp", "10250", local.peers, "kubelet (metrics-server)"],
    ["udp", "51820", local.peers, "flannel wireguard-native"],
  ]
}

resource "proxmox_virtual_environment_firewall_options" "node" {
  for_each      = local.nodes
  node_name     = var.proxmox_node
  vm_id         = each.value.vmid
  enabled       = true
  input_policy  = "DROP"
  output_policy = "ACCEPT"
  macfilter     = true
  dhcp          = false
  ndp           = false
  radv          = false
  log_level_in  = "info"

  depends_on = [module.vms]
}

resource "proxmox_virtual_environment_firewall_rules" "node" {
  for_each  = local.nodes
  node_name = var.proxmox_node
  vm_id     = each.value.vmid

  dynamic "rule" {
    for_each = local.rules
    content {
      type    = "in"
      action  = "ACCEPT"
      proto   = rule.value[0]
      dport   = rule.value[1]
      source  = rule.value[2]
      comment = rule.value[3]
    }
  }

  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "icmp"
    source  = "${local.servers},10.99.0.0/24"
    comment = "ping"
  }

  depends_on = [module.vms]
}
