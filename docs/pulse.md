# Pulse

A live view of the Proxmox host and every VM on it: **https://pulse.corp.dvpdev.me** (home LAN
with split DNS, or the admin VPN). It runs [Pulse](https://github.com/rcourtman/Pulse) on VM 115
`watch` (10.10.10.15), built by `tofu/stacks/pulse` and configured by `ansible/roles/pulse`.
Security notes: [security](security.md#pulse).

## What it is for

| Page | Answers | A new VM shows up |
| --- | --- | --- |
| Pulse | Which machines exist right now, their load, disks and IP addresses | by itself, within a minute or so |
| [Homepage](dashboard.md) | Where are my services? | after its entry in `hosts.yml` is deployed |
| [Grafana](monitoring.md) | What happened inside a machine, logs, alert mails | after the baseline play |

Pulse reads the Proxmox API as `pulse@pve` and changes nothing. Its own alerts only show on the
page; alert mails stay with Alertmanager.

**IP addresses** come from the guest agent inside each VM, so they stay empty for:

- Windows VMs: Pulse may not use their guest agent, because of an open Pulse issue with
  unexpected Windows restarts ([security](security.md#pulse), P2).
- VMs without a running guest agent.

**Memory** can read near 100% on a healthy VM. Without data from inside, Pulse shows the RAM
Proxmox has handed to the VM, and a VM rarely gives RAM back. So `pulse_no_memory_alerts`
(`roles/pulse/defaults/main.yml`) turns the memory alert off for `dash`, `dc01`, `lab-win11`,
`opnsense` and `watch`; their other alerts stay on. Grafana has the real numbers for the Linux
VMs and `opnsense`.

## Login

- Keycloak ("single sign-on"), for members of `hl-admins`.
- Break-glass: user `admin`, password `PULSE_ADMIN_PASSWORD` in `secrets.sops.yaml`.

## Operating it

- Deploy: `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit watch`.
  Proxy route and the Proxmox API rule live on OPNsense: deploy the firewall from `main` only.
- Update: read the release notes, change tag and digest of `pulse_image` in
  `roles/pulse/defaults/main.yml`, deploy.
- Logs: `ssh watch sudo podman logs pulse`. Service: `systemctl status pulse`.
- Rotate the Proxmox token: `ssh watch sudo rm /etc/pulse/pve-token`, then deploy.
- After the Proxmox certificate changes, deploy again: Pulse pins its fingerprint.
- **Before the first backup, replication or live clone of a VM**, read Pulse's
  [backup safety notes](https://github.com/rcourtman/Pulse/blob/main/docs/VM_DISK_MONITORING.md#backup-safety):
  its guest agent reads can disturb the freeze.
- History (metrics) lives in `/var/lib/pulse` on the VM and is lost with it.
