# dev

D.'s daily work machine: an Ubuntu 26.04 LTS desktop for coding and running agents. Agents can
see the screen, take screenshots and click.

| | |
| --- | --- |
| Host | `dev`, VMID 210, 10.20.0.10 on its own net (vmbr3) |
| Size | 8 cores, 32 GB RAM, 200 GB disk (thin) |
| Desktop | Xfce on X11, one session of `d` on display `:10`, started at boot |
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

To see the desktop, use Remote Desktop (`mstsc` on Windows, Remmina or FreeRDP on Linux) with
`10.20.0.10`, port 3389, user `d`. The first connection warns about the certificate, because the
machine made it itself.

The desktop follows the size of your window, sound plays on your PC, and copying text works both ways. Files copy from
`dev` to your PC with copy and paste, but not the other way: use `scp` for that. Leave the keyboard
layout on `dev` as it is, yours is translated on the way in.

`d` has passwordless sudo. The password is for Remote Desktop and the Proxmox
console, which only shows a text login:

```bash
mise exec -- sops -d --extract '["DEV_ADMIN_PASSWORD"]' secrets.sops.yaml
```

## Agents and the screen

The session belongs to Remote Desktop (xrdp), but starts at boot and keeps running when you
disconnect, so agents can use it at any time and you see what they do. `DISPLAY=:10` is set for SSH
sessions too, so this works from any shell on the machine:

```bash
scrot /tmp/screen.png               # screenshot
xdotool mousemove 400 300 click 1   # click
wmctrl -l                           # list windows
```

The screen is 1920x1080 after a boot, then keeps the size of the last RDP window. Agents should take
a new screenshot before clicking, because coordinates change when the window does. The size can't be
changed from inside the session (`xrandr` is refused), only by connecting with another window size.

xrdp can't find its running session again after a restart, so its services refuse `systemctl
restart`. Updates and changes to `sesman.ini` apply when the VM reboots.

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
