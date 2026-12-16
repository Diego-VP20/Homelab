variable "service" {
  description = "Build the Debian hosts in hosts.yml whose `service` is this."
  type        = string
}

variable "node_name" {
  type    = string
  default = "pve"
}

variable "datastore_id" {
  type    = string
  default = "local-zfs"
}
