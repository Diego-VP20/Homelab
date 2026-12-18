terraform {
  required_version = ">= 1.10"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.126"
    }
  }

  # Each stack keeps its state in tofu/stacks/<stack>/terraform.tfstate, committed. It is always encrypted
  # (enforced below), so the repo only ever holds ciphertext.
  encryption {
    key_provider "pbkdf2" "main" {
      passphrase = var.state_passphrase
    }
    method "aes_gcm" "main" {
      keys = key_provider.pbkdf2.main
    }
    state {
      method   = method.aes_gcm.main
      enforced = true
    }
    plan {
      method   = method.aes_gcm.main
      enforced = true
    }
  }
}

provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = true # self-signed PVE certificate, LAN only (see docs/security.md)
  # API token comes from PROXMOX_VE_API_TOKEN.
}
