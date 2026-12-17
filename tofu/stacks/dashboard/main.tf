# Homepage dashboard (home.corp.dvpdev.me): one small Debian VM, configured by ansible/roles/dashboard.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "dashboard"
}
