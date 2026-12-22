# Dashboard

One page for everything in the homelab: **https://home.corp.dvpdev.me** (home LAN with split DNS,
or the admin VPN). It runs [Homepage](https://gethomepage.dev) on VM 114 `dash` (10.10.10.14),
built by `tofu/stacks/dashboard` and configured by `ansible/roles/dashboard`.
Security notes: [security](security.md#dashboard).

## What it shows

The page is generated from the repo, so nothing is maintained by hand. It follows `main` by
itself ([below](#follows-main)):

| Group | Source | Each tile |
| --- | --- | --- |
| Services | every route in `ansible/group_vars/all/proxy.yml` (except `home`) | link to `https://<name>.corp.dvpdev.me`, up/down dot and latency (checked through the proxy, like a user would), CPU/RAM of the VM behind it |
| Machines | every host in `ansible/group_vars/all/hosts.yml` | live CPU/RAM from Proxmox, click shows the [ways to connect](#ways-to-connect) (Ctrl+click opens the VM in Proxmox) |
| Infrastructure | fixed | Proxmox (VM/LXC counts, host CPU/RAM), OPNsense, iLO |

Plus clock, weather and bookmarks to the repo docs. Theme: dark glass, `files/custom.css`.

## How a service shows up

Add its route to `proxy.yml` as usual: it appears under Services within about 10 minutes of the
merge. Optional keys on the route, only read by the dashboard:

```yaml
homelab_proxy_routes:
  - name: git
    backend: http://10.10.10.30
    title: GitLab                 # default: dashboard_tiles[name] in roles/dashboard/defaults, else the name
    icon: gitlab.svg              # default: dashboard_tiles[name], else mdi-web
    monitor: /users/sign_in       # path for the up/down check; default dashboard_tiles[name], else /
    description: Code and CI      # default: "<host> · <service>"
    widget:                       # optional live widget, see gethomepage.dev/widgets/services/
      type: gitlab
      url: http://10.10.10.30
      key: !unsafe "{{HOMEPAGE_VAR_GITLAB_TOKEN}}" # !unsafe: Ansible must not template it
```

A widget that needs a secret: put it in `secrets.sops.yaml` as `HOMEPAGE_VAR_<NAME>` with a
read-only token, add the key name to `templates/homepage.env.j2`, and reference it as
`!unsafe "{{HOMEPAGE_VAR_<NAME>}}"` (Homepage fills it in server-side; the browser never sees it).
Icon names: [dashboardicons.com](https://dashboardicons.com) (`<name>.svg`) or `mdi-<icon>`.

## Ways to connect

Clicking a machine opens a pop-up with every way in: web pages, RDP (with an `.rdp` file for
Windows), SSH, VNC, PowerShell and the Proxmox console, and what each needs (home network, VPN,
bastion code). Homepage has no such panel, so `templates/custom.js.j2` adds it; there is no extra
service. It holds no passwords, only the name of the key in `secrets.sops.yaml`, and Homepage
serves it after login only.

It is built from `hosts.yml` and `proxy.yml`, so a new Debian or Ubuntu VM gets web page, SSH and
console by itself. For anything else, set these on the host in `hosts.yml`:

```yaml
    remote: [rdp, ssh, vnc]           # any of ssh, rdp, vnc, winrm; default [ssh] for debian and ubuntu
    web_ui: https://...               # a web page that isn't behind the proxy
    login_secret: DEV_ADMIN_PASSWORD  # name of the password's key in secrets.sops.yaml
```

These only describe the access. Opening it is the job of the machine's role and the firewall.

## Follows main

`homepage-sync.timer` on `dash` looks at `main` on GitHub every 10 minutes. After a merge it
downloads the repo and writes the page again (`ansible/dashboard-config.yml`, the same tasks as a
deploy). Nothing connects to the homelab from outside, and no CI runner holds a login.

- It only covers the page: tiles, layout, theme. Homepage's version, login and firewall still need
  `make deploy`, and so do new services themselves (their tile shows "down" until then).
- Run it now: `ssh dash sudo systemctl start homepage-sync`. Log: `journalctl -u homepage-sync`.
- Pause it: `ssh dash sudo systemctl stop homepage-sync.timer` (a deploy starts it again).

## Login

- Now: password, `DASHBOARD_AUTH_PASSWORD` in `secrets.sops.yaml`
  (`mise exec -- sops -d --extract '["DASHBOARD_AUTH_PASSWORD"]' secrets.sops.yaml`).
- Single sign-on, once Keycloak runs: register the client in `ansible/group_vars/all/sso.yml`
  (`id: homepage`, redirect URI `https://home.corp.dvpdev.me/api/auth/callback/homepage-oidc`),
  restrict it to the `hl-admins` group in Keycloak (Homepage lets in anyone the client accepts),
  add `SSO_CLIENT_HOMEPAGE_SECRET` to SOPS, set `dashboard_oidc: true` in the role defaults and
  deploy. Escape hatch if SSO breaks: `/auth/signin?autologin=0`.

## Operating it

- Deploy: `make deploy` (or `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit dash`).
  Proxy route and the Proxmox API rule live on OPNsense: deploy the firewall from `main` only.
- Update Homepage: change `dashboard_image` (tag and digest) in `roles/dashboard/defaults/main.yml`.
  Digest: `crane digest ghcr.io/gethomepage/homepage:<tag>` or the package page on GitHub.
- Logs: `ssh admin@10.10.10.14 sudo podman logs homepage`. Service: `systemctl status homepage`.
- Rotate the Proxmox token: `ssh admin@10.10.10.14 sudo rm /etc/homepage/pve-token`, then deploy.
