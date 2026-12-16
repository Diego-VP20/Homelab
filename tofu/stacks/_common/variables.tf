variable "state_passphrase" {
  description = "Passphrase for OpenTofu state encryption (TF_VAR_state_passphrase)."
  type        = string
  sensitive   = true
}

variable "proxmox_endpoint" {
  type    = string
  default = "https://192.168.0.3:8006/"
}

variable "proxmox_node" {
  type    = string
  default = "pve"
}
