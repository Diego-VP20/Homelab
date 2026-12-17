# Nextcloud (VM 140, 10.10.10.40). Configured by ansible/roles/nextcloud.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "cloud"
}

module "firewall" {
  source = "../../modules/vm-firewall"
  vm_id  = module.vms.vmids.cloud
  ip     = module.vms.ips.cloud
  allow  = [{ port = 80, source = "10.10.10.1", comment = "HTTP from the reverse proxy" }]
}
