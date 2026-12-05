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

## Documentation

- [Proxmox VE installation](docs/proxmox-install.md)
- [Throwaway demo container (static site)](docs/demo-container.md)

See [CONTRIBUTING.md](CONTRIBUTING.md) for branch and commit conventions.
