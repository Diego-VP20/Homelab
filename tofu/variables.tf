variable "state_passphrase" {
  description = "Passphrase for OpenTofu state encryption (TF_VAR_state_passphrase)."
  type        = string
  sensitive   = true
}

variable "proxmox_endpoint" {
  type    = string
  default = "https://192.168.0.10:8006/"
}

variable "proxmox_node" {
  type    = string
  default = "pve"
}

variable "cloudflare_account_id" {
  type = string
}

variable "cloudflare_zone_id" {
  description = "Zone ID of dvpdev.me."
  type        = string
}

variable "domain" {
  type    = string
  default = "dvpdev.me"
}
