# Homelab

Personal homelab built on an HPE ProLiant DL380 Gen10, running Proxmox VE.

## Hardware

| Component | Details |
|-----------|---------|
| Server | HPE ProLiant DL380 Gen10, 2U, SFF bays |
| CPU | 2x Intel Xeon Gold 6128 (6C/12T, 3.4/3.7 GHz) = 12C/24T |
| RAM | 256 GB DDR4 (4x 64 GB) |
| Storage controller | HPE Smart Array P408i-a SR Gen10 |
| Disk | 1x 1 TB SATA SSD (Port 1I, Box 3, Bay 1) |
| NICs | HPE 331i 1 GbE 4-port (embedded), HPE 562FLR-SFP+ 10 GbE 2-port |
| Power | 2x 800 W Platinum PSU (one connected) |
| Management | iLO 5 (Advanced licence), LAN only |

## Automation

Everything after the Proxmox install is code, so the setup can be rebuilt:

| Folder | Tool | Manages |
| --- | --- | --- |
| `tofu/` | [OpenTofu](https://opentofu.org) | Proxmox containers (Cloudflare provider ready for DNS) |
| `ansible/` | [Ansible](https://docs.ansible.com) | Host settings and the software inside the containers |

OpenTofu's state (`tofu/terraform.tfstate`) is committed, but always encrypted with a passphrase (AES-GCM), so the repo only holds ciphertext. Secrets live in `~/.config/homelab/secrets.env` on the admin machine.

First time on a machine:

```bash
mise install                       # OpenTofu + Ansible at the pinned versions
bash scripts/secrets-setup.sh      # Cloudflare token and state passphrase (hidden input)
bash scripts/pve-tofu-token.sh     # Proxmox API token for OpenTofu
make init
```

Day to day:

```bash
make plan      # what would OpenTofu change?
make apply     # create or change containers
make check     # Ansible dry run with diff
make deploy    # configure host and containers
```

To rebuild from scratch: install Proxmox ([guide](docs/proxmox-install.md)), add the admin SSH key, then `make apply && make deploy`. On a new container the deploy prints a fresh GitHub deploy key to add to the site repo (read-only); run `make deploy` again afterwards.

## Documentation

- [Current state](docs/STATE.md)
- [Proxmox VE installation](docs/proxmox-install.md)

See [CONTRIBUTING.md](CONTRIBUTING.md) for branch and commit conventions.
