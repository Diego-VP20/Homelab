# D.'s Ubuntu desktop for daily coding and agents, on its own net, see docs/dev.md.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "dev"
}
