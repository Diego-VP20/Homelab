# step-ca, the internal ACME CA (docs/pki.md).
module "vms" {
  source  = "../../modules/debian-vms"
  service = "ca"
}
