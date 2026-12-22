# dev

D.'s daily work machine: an Ubuntu 26.04 LTS desktop for coding and running agents. Agents can
see the screen, take screenshots and click.

| | |
| --- | --- |
| Host | `dev`, VMID 210, 10.20.0.10 on its own net (vmbr3) |
| Size | 8 cores, 32 GB RAM, 200 GB disk (thin) |
| Desktop | Xfce on X11, logged in automatically as `d` on display `:0` |
| Tools | Claude Code and Codex (command line), Claude, ChatGPT and T3 Code (desktop), VS Code, gh, git, Firefox |
| Built by | `tofu/stacks/dev` (modules/debian-vms) + `roles/workstation` |

Xfce and not Ubuntu's GNOME, because GNOME only runs on Wayland there, which keeps programs from
capturing or clicking in other windows.

## Connect

Over the [admin VPN](opnsense.md#admin-vpn-wireguard). The client config needs `10.20.0.0/24` in
`AllowedIPs`.

```bash
ssh d@10.20.0.10
```

To see the desktop, open an SSH tunnel and point a VNC viewer at `localhost:5900`:

```bash
ssh -L 5900:localhost:5900 d@10.20.0.10
```

The Proxmox console shows the same screen. `d` has passwordless sudo; the password is only for the
Proxmox console:

```bash
mise exec -- sops -d --extract '["DEV_ADMIN_PASSWORD"]' secrets.sops.yaml
```

## Agents and the screen

`DISPLAY=:0` is set for SSH sessions too, so this works from any shell on the machine:

```bash
scrot /tmp/screen.png               # screenshot
xdotool mousemove 400 300 click 1   # click
wmctrl -l                           # list windows
```

## Network

Internet and the reverse proxy (GitLab and the other web services). No access to the servers net,
the home LAN, the lab or the VPN, so a misbehaving agent can't reach them. Use git over HTTPS with
GitLab, SSH to it is blocked.

## Build, rebuild, grow

```bash
make init apply STACK=dev
cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit dev
```

More disk: raise `disk_gb` in `hosts.yml`, `make apply STACK=dev`, reboot the VM (cloud-init grows
the filesystem). It can't shrink. There is no backup, so push your work.
