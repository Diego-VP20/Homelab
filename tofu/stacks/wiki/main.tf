# BookStack wiki (VM 141, 10.10.10.41). Configured by ansible/roles/bookstack.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "wiki"
}

module "firewall" {
  source = "../../modules/vm-firewall"
  vm_id  = module.vms.vmids.wiki
  ip     = module.vms.ips.wiki
  allow  = [{ port = 80, source = "10.10.10.1", comment = "HTTP from the reverse proxy" }]
}
