# SSH bastion (docs/bastion.md). A VM rather than an LXC: it is the one host exposed to
# the admin VPN, so it gets its own kernel.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "bastion"
}
