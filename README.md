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
| `tofu/` | [OpenTofu](https://opentofu.org) + [bpg/proxmox](https://registry.terraform.io/providers/bpg/proxmox) | VMs and images, one stack per service |
| `ansible/` | [Ansible](https://docs.ansible.com) | The Proxmox host and everything inside the VMs |
| `secrets.sops.yaml` | [SOPS](https://getsops.io) + [age](https://age-encryption.org) | Secrets, encrypted in the repo |

OpenTofu state is committed but always encrypted. Start with [docs/conventions.md](docs/conventions.md).

First time on a machine (needs the age key in `~/.config/sops/age/keys.txt` and the Proxmox
token in `~/homelab/.secrets/proxmox.env`, see [conventions](docs/conventions.md#secrets)):

```bash
mise install          # OpenTofu, Ansible, SOPS, age at the pinned versions
make init             # providers for the base stack (STACK=<name> for others)
```

Day to day:

```bash
make plan STACK=base     # what would OpenTofu change?
make apply STACK=base    # create or change VMs, then commit the state file
make check               # Ansible dry run with diff
make deploy              # configure host and VMs
```

To rebuild from scratch: install Proxmox ([guide](docs/proxmox-install.md)), add the admin SSH
key, run `make deploy` (host), then `make apply` for each stack and `make deploy` again.

## Documentation

- [Conventions](docs/conventions.md): layout, IP plan, naming, proxy, secrets, how to add a service
- [Security assessment](docs/security.md)
- [OPNsense](docs/opnsense.md): firewall, reverse proxy (how a service registers), DNS, admin VPN
- [Single sign-on (Keycloak)](docs/sso.md): how an app adds OIDC login
- [Mail](docs/mail.md): internal-only Postfix + Dovecot, how services send mail
- [Pulse](docs/pulse.md): live view of Proxmox and its VMs
- [GitLab, runner and OpenBao](docs/gitlab.md)
- [Current state](docs/STATE.md)
- [Proxmox VE installation](docs/proxmox-install.md)

See [CONTRIBUTING.md](CONTRIBUTING.md) for branch and commit conventions.
