# Mail: Postfix + Dovecot, internal only (docs/mail.md). The VM comes from the shared module;
# its Proxmox firewall lives here: inbound DROP except the ports below, and no SMTP out.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "mail"
}

locals {
  data    = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml"))
  host    = local.data.homelab_hosts.mail
  servers = local.data.homelab_networks.servers.cidr
  vpn     = "10.99.0.0/24"                 # admin WireGuard on OPNsense (docs/opnsense.md)
  ca      = local.data.homelab_hosts.ca.ip # step-ca, ACME http-01
  bastion = "10.10.10.13"                  # SSH bastion (docs/conventions.md)
}

resource "proxmox_virtual_environment_firewall_options" "mail" {
  node_name     = var.proxmox_node
  vm_id         = local.host.vmid
  enabled       = true
  ipfilter      = true # only the address below may leave this NIC (anti-spoofing)
  macfilter     = true
  dhcp          = false
  ndp           = false
  radv          = false
  input_policy  = "DROP"
  output_policy = "ACCEPT"
  log_level_in  = "info"
  depends_on    = [module.vms]
}

resource "proxmox_virtual_environment_firewall_ipset" "ipfilter" {
  node_name = var.proxmox_node
  vm_id     = local.host.vmid
  name      = "ipfilter-net0"
  comment   = "Addresses net0 may use (ipfilter)"
  cidr {
    name = local.host.ip
  }
  depends_on = [module.vms]
}

resource "proxmox_virtual_environment_firewall_rules" "mail" {
  node_name = var.proxmox_node
  vm_id     = local.host.vmid

  # Inbound (policy DROP). SMTP on 25 only listens on localhost, so it isn't listed.
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "587"
    source  = "${local.servers},${local.vpn}"
    comment = "Submission (STARTTLS + auth) for services and D."
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "993"
    source  = "${local.servers},${local.vpn}"
    comment = "IMAPS"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "80"
    source  = local.ca
    comment = "ACME http-01 from step-ca (certbot standalone, only while renewing)"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "tcp"
    dport   = "22"
    source  = "${local.bastion},${local.vpn}"
    comment = "SSH/Ansible through the bastion (or the admin VPN)"
  }
  rule {
    type    = "in"
    action  = "ACCEPT"
    proto   = "icmp"
    source  = "${local.servers},${local.vpn}"
    comment = "Ping"
  }

  # Outbound: no mail to anywhere. Postfix has no route out either (default_transport = error).
  rule {
    type    = "out"
    action  = "REJECT"
    proto   = "tcp"
    dport   = "25,465,587"
    log     = "info"
    comment = "No outbound SMTP (internal-only mail)"
  }

  depends_on = [module.vms]
}
