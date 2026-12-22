# Shared base images (see homelab_images in ansible/group_vars/all/hosts.yml).
locals {
  images = yamldecode(file("${path.module}/../../../ansible/group_vars/all/hosts.yml")).homelab_images
}

resource "proxmox_download_file" "image" {
  for_each            = local.images
  node_name           = var.proxmox_node
  datastore_id        = "local"
  content_type        = "import"
  url                 = each.value.url
  file_name           = try(each.value.file_name, basename(each.value.url))
  checksum            = try(each.value.sha512, each.value.sha256)
  checksum_algorithm  = can(each.value.sha512) ? "sha512" : "sha256"
  overwrite_unmanaged = true
}
