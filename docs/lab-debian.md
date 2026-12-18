# lab-debian

A plain Debian 13 VM to tinker with, on the lab net next to [lab-win11](lab-win11.md):
internet through OPNsense, no access to the home LAN, the servers net or the VPN.
Nothing on it is managed beyond the baseline, so break it as you like.

| | |
| --- | --- |
| Host | `lab-debian`, VMID 630, 10.66.0.30 (lab net) |
| Size | 4 cores, 8 GB RAM, 40 GB disk (thin) |
| Built by | `tofu/stacks/lab-debian` (modules/debian-vms) + the `lab_debian` play (`debian_base`) |

## Log in

SSH (key only, from a machine on the admin WireGuard, which routes 10.66.0.0/24; no bastion):

```bash
ssh admin@10.66.0.30
```

`admin` has passwordless sudo. The password below is only for the Proxmox console (noVNC),
for when SSH is broken. It avoids y/z and symbols, so the de-CH keyboard mapping can't garble it.

```bash
mise exec -- sops -d --extract '["LAB_DEBIAN_ADMIN_PASSWORD"]' secrets.sops.yaml
```

## Build or rebuild

```bash
make init apply STACK=lab-debian
cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit lab-debian
```

Start over from a clean image: `bash scripts/with-secrets tofu -chdir=tofu/stacks/lab-debian destroy`,
then the two commands above (remove the old host key with `ssh-keygen -R 10.66.0.30`).
