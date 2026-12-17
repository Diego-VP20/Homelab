# GitLab CE (git) and its CI runner (runner). VMs from hosts.yml (service: gitlab), configured
# by ansible/roles/gitlab and roles/gitlab_runner. See docs/gitlab.md.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "gitlab"
}

locals {
  hosts = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml")).homelab_hosts
  proxy = "10.10.10.1" # OPNsense (reverse proxy, DNS) on the servers net
  vpn   = "10.99.0.0/24"
  ssh   = "10.99.0.0/24,10.10.10.13" # admin VPN and the bastion
}

# Proxmox firewall per VM, enforced on the host: a compromised guest can't turn it off.
resource "proxmox_virtual_environment_firewall_options" "vm" {
  for_each      = toset(["git", "runner"])
  node_name     = var.proxmox_node
  vm_id         = local.hosts[each.key].vmid
  enabled       = true
  input_policy  = "DROP"
  output_policy = each.key == "runner" ? "DROP" : "ACCEPT"
  ipfilter      = true # no IP spoofing on the servers net
  macfilter     = true
  depends_on    = [module.vms]
}

# ipfilter: each VM may only send from its own address (an empty set would block everything).
resource "proxmox_virtual_environment_firewall_ipset" "ipfilter" {
  for_each  = toset(["git", "runner"])
  node_name = var.proxmox_node
  vm_id     = local.hosts[each.key].vmid
  name      = "ipfilter-net0"
  cidr {
    name = local.hosts[each.key].ip
  }
  depends_on = [module.vms]
}

resource "proxmox_virtual_environment_firewall_rules" "git" {
  node_name = var.proxmox_node
  vm_id     = local.hosts.git.vmid

  rule {
    type    = "in"
    action  = "ACCEPT"
    source  = local.proxy
    proto   = "tcp"
    dport   = "80,5050"
    comment = "reverse proxy: web (gitlab.) and registry (registry.)"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    source  = local.ssh
    proto   = "tcp"
    dport   = "22"
    comment = "SSH and git over SSH (VPN, bastion)"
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

# The runner executes untrusted CI code. Ingress: SSH from the VPN only. Egress: DNS and the
# proxy (GitLab, registry) on the firewall, then the internet; every private network is blocked,
# so a job can't reach other servers, the Proxmox host or the home LAN.
resource "proxmox_virtual_environment_firewall_rules" "runner" {
  node_name = var.proxmox_node
  vm_id     = local.hosts.runner.vmid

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
    source  = local.vpn
    macro   = "Ping"
    comment = "ping"
  }
  rule {
    type    = "out"
    action  = "ACCEPT"
    dest    = local.proxy
    macro   = "DNS"
    comment = "DNS on OPNsense"
  }
  rule {
    type    = "out"
    action  = "ACCEPT"
    dest    = "${local.proxy},192.168.0.4"
    proto   = "tcp"
    dport   = "80,443"
    comment = "reverse proxy (service names resolve to 192.168.0.4)"
  }
  rule {
    type    = "out"
    action  = "ACCEPT"
    dest    = "10.10.10.20"
    proto   = "tcp"
    dport   = "9091,3100"
    comment = "monitoring: Alloy pushes metrics and logs to mon"
  }
  rule {
    type    = "out"
    action  = "DROP"
    dest    = "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,169.254.0.0/16"
    log     = "info"
    comment = "no private networks"
  }
  rule {
    type    = "out"
    action  = "ACCEPT"
    comment = "internet (images, packages)"
  }
  depends_on = [module.vms]
}

output "ips" {
  value = module.vms.ips
}
