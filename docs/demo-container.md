# Throwaway demo container (static site)

Run a static website (e.g. an Astro build) in a disposable LXC container on
Proxmox, then delete it after the demo. The site is built on the workstation,
so the container needs no Node.js, no repo access and no deploy keys.

| Setting | Value |
|---------|-------|
| Type | Unprivileged LXC, Debian 13 |
| CT ID | `900` (any free ID) |
| Resources | 1 core, 512 MB RAM, 4 GB disk on `local-zfs` |
| Network | `vmbr0`, DHCP (or a static IP) |
| Web server | Caddy on port 80 |

## 1. Build the site (workstation / WSL)

```bash
cd ~/Coding/<site>
npm ci
npm run build                      # output in dist/
tar -C dist -czf /tmp/site.tgz .
scp /tmp/site.tgz root@<pve-ip>:/tmp/site.tgz
```

## 2. Create the container (Proxmox host shell)

```bash
pveam update
T=$(pveam available --section system | awk '/debian-13-standard/ {print $2}' | sort | tail -1)
pveam download local "$T"

pct create 900 "local:vztmpl/$T" \
  --hostname site-demo \
  --cores 1 --memory 512 --swap 512 \
  --rootfs local-zfs:4 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp \
  --unprivileged 1 --features nesting=1 \
  --password
pct start 900
```

For a fixed address use `ip=192.168.0.<x>/24,gw=192.168.0.1` instead of
`ip=dhcp`.

## 3. Install Caddy and deploy the site

```bash
pct exec 900 -- bash -c 'apt-get update && apt-get install -y caddy'
pct push 900 /tmp/site.tgz /tmp/site.tgz
pct exec 900 -- bash -c '
  mkdir -p /var/www/site && tar -xzf /tmp/site.tgz -C /var/www/site
  printf ":80 {\n\troot * /var/www/site\n\tfile_server\n\tencode gzip\n}\n" > /etc/caddy/Caddyfile
  systemctl reload caddy
'
pct exec 900 -- ip -4 -br addr show eth0   # open http://<this-ip>/
```

To redeploy after a change, rebuild, copy the new `site.tgz` and repeat the
`pct push` / `tar` lines.

## 4. Limitations of a plain static host

- Netlify-only features do not work: Netlify Forms submissions,
  `_redirects` rules and Netlify Identity / OAuth login for a CMS.
- Do not publish from a CMS admin page on the demo if it is wired to the
  production repository; it would commit to the real site.
- For an auto-updating demo (git pull + build on a schedule), see the site
  repository's own self-hosting guide instead.

## 5. Delete after the demo

```bash
pct stop 900 && pct destroy 900 --purge
rm /tmp/site.tgz
```

Optionally take a snapshot before the demo (`pct snapshot 900 clean`) to roll
back with `pct rollback 900 clean`.
