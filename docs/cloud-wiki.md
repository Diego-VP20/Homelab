# Nextcloud and wiki

Two Debian 13 VMs on the servers net, reached only through the reverse proxy.

| | Nextcloud | Wiki (BookStack) |
| --- | --- | --- |
| URL | https://nextcloud.corp.dvpdev.me | https://bookstack.corp.dvpdev.me |
| VM | `cloud`, 10.10.10.40, VMID 140 | `wiki`, 10.10.10.41, VMID 141 |
| Size | 2 cores, 3 GB RAM, 12 GB OS + 30 GB data | 1 core, 1.5 GB RAM, 8 GB OS + 10 GB data |
| Version | 35.0.4 (GPG-verified tarball) | v26.12.1 |
| Admin | `ncadmin` / SOPS `NEXTCLOUD_ADMIN_PASSWORD` | `admin@corp.dvpdev.me` / SOPS `BOOKSTACK_ADMIN_PASSWORD` |
| Code | `tofu/stacks/cloud`, `ansible/roles/nextcloud` | `tofu/stacks/wiki`, `ansible/roles/bookstack` |

Route names (`nextcloud`, `bookstack`) differ from the host names on purpose: both become DNS
records, and the same name would get two A records.

## Why BookStack, not Outline

- Outline has no local passwords: it needs an OIDC provider (or Slack/Google) or SMTP magic links
  to log in at all, so it could not run before Keycloak and locks everyone out when Keycloak is
  down. BookStack has local accounts with TOTP now and OIDC/LDAP later.
- Outline needs PostgreSQL, Redis and a Node server (~1 GB RAM); BookStack is PHP + MariaDB and
  idles at ~150 MB.
- Outline is BSL-licensed; BookStack is MIT, with a steady stream of security releases.

## Layout on each VM

- Apache + mod_php (the apps' own `.htaccess` files carry their hardening), MariaDB on the
  local socket only (`roles/mariadb`). Plain HTTP on port 80; TLS ends on the proxy.
- The data disk (`hosts.yml` → `data_disk_gb`, `roles/data_disk`) is mounted at `/srv`:
  - cloud: `/srv/nextcloud/data` (files), `/srv/nextcloud/config` (config.php with the instance
    secret; `/var/www/nextcloud/config` links there), `/srv/mysql` (bound to `/var/lib/mysql`).
  - wiki: `/srv/bookstack/storage` (uploads, sessions, logs; every release links to it), `/srv/mysql`.
  - The OS disk holds only what Ansible can rebuild. MariaDB and Apache don't start without `/srv`.
- Proxmox firewall per VM (`tofu/modules/vm-firewall`): inbound only HTTP from the proxy
  (10.10.10.1), SSH from the admin VPN and the bastion, ping; the VM can only send from its own
  IP and MAC.

## Sign-in

- **Everyday login: "Log in with Keycloak"** on both sites, with your AD account (password +
  Keycloak TOTP). Only members of `hl-users` get in. Roles follow AD groups at every login:
  - Nextcloud: groups `hl-*` are created and synced. Members of `hl-admins` are put into
    Nextcloud's `admin` group by `/usr/local/sbin/nextcloud-sync-admins` (after every cron
    run, every 5 minutes), and removed again when they leave `hl-admins`.
  - BookStack: `hl-admins` → Admin role, `hl-users` → Editor role (`external_auth_id`).
- Nextcloud doesn't ask for its own second factor on Keycloak logins (Keycloak already did).
- **Break-glass** when Keycloak is down:
  - Nextcloud: the local login form still works for `ncadmin` (SOPS `NEXTCLOUD_ADMIN_PASSWORD`,
    Nextcloud TOTP enforced). Get the password with
    `mise exec -- sops -d --extract '["NEXTCLOUD_ADMIN_PASSWORD"]' secrets.sops.yaml | wl-copy` (`| clip.exe` in WSL)
    (straight to the clipboard, never onto the screen) and keep it in KeePassXC.
  - BookStack allows only Keycloak logins. Run its play with `-e bookstack_auth_method=standard`
    to switch back to local logins (`admin@corp.dvpdev.me`, SOPS `BOOKSTACK_ADMIN_PASSWORD`,
    MFA enforced again), and run it without the flag to switch back.

## Mail

Both send through mail.corp.dvpdev.me:587 (STARTTLS, certificate checked against the
homelab root) as AD account `svc-nextcloud` (SOPS `NEXTCLOUD_SMTP_PASSWORD`), From
`nextcloud@corp.dvpdev.me` ("BookStack" as the display name for the wiki). Only
corp.dvpdev.me mailboxes receive mail ([mail](mail.md)). Users need `mail` set in AD to get
notifications.

## Updates

- Debian packages (PHP, Apache, MariaDB): unattended-upgrades, daily.
- Nextcloud apps: `nextcloud-apps-update.timer`, Sundays 03:30.
- Nextcloud itself: `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit cloud --tags upgrade`
  (Nextcloud's updater, verifies signatures, latest patch of the stable channel). Then bump
  `nextcloud_version`/`nextcloud_sha256` in `roles/nextcloud/defaults/main.yml` for rebuilds.
- BookStack: bump `bookstack_version`/`bookstack_sha256` in `roles/bookstack/defaults/main.yml`
  and run the play. The new release gets its own directory, migrates, then `/var/www/bookstack`
  switches to it. Watch https://www.bookstackapp.com/blog/ for security releases.
