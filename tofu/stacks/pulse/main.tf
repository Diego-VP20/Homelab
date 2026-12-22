# Pulse (VM 115 `watch`, 10.10.10.15), served as pulse.corp.dvpdev.me. Configured by ansible/roles/pulse.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "pulse"
}

module "firewall" {
  source = "../../modules/vm-firewall"
  vm_id  = module.vms.vmids.watch
  ip     = module.vms.ips.watch
  allow  = [{ port = 7655, source = "10.10.10.1", comment = "Pulse, through the reverse proxy only" }]
}
