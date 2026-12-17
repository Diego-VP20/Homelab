# Keycloak (SSO): one Debian VM, configured by ansible/roles/sso. See docs/sso.md.
module "vms" {
  source  = "../../modules/debian-vms"
  service = "sso"
}
