# Debian 13 VM to tinker with on the lab net (internet only), see docs/lab-debian.md.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "lab-debian"
}
