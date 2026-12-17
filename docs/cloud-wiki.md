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

## First login

1. Trust the proxy's CA on your device (see [opnsense](opnsense.md#reverse-proxy-how-a-service-registers)).
2. Get the password: `mise exec -- sops -d --extract '["NEXTCLOUD_ADMIN_PASSWORD"]' secrets.sops.yaml`
   (or `BOOKSTACK_ADMIN_PASSWORD`). Store it in KeePassXC.
3. Both ask you to set up TOTP at first login (enforced for admins). Put the recovery codes in KeePassXC.
4. Create your daily user; don't work as the admin.

## Updates

- Debian packages (PHP, Apache, MariaDB): unattended-upgrades, daily.
- Nextcloud apps: `nextcloud-apps-update.timer`, Sundays 03:30.
- Nextcloud itself: `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit cloud --tags upgrade`
  (Nextcloud's updater, verifies signatures, latest patch of the stable channel). Then bump
  `nextcloud_version`/`nextcloud_sha256` in `roles/nextcloud/defaults/main.yml` for rebuilds.
- BookStack: bump `bookstack_version`/`bookstack_sha256` in `roles/bookstack/defaults/main.yml`
  and run the play. The new release gets its own directory, migrates, then `/var/www/bookstack`
  switches to it. Watch https://www.bookstackapp.com/blog/ for security releases.

## Still to do (once the other services run)

- **SSO**: clients `nextcloud` and `bookstack` are registered in `group_vars/all/sso.yml`
  (secrets `SSO_CLIENT_NEXTCLOUD_SECRET`, `SSO_CLIENT_BOOKSTACK_SECRET`). When Keycloak and
  step-ca are live: install the step-ca root on both VMs (`ca_trust`), then Nextcloud
  `user_oidc` and BookStack `AUTH_METHOD=oidc` (keep a local break-glass admin in Nextcloud;
  BookStack then only allows OIDC logins, so only switch once Keycloak is solid).
- **Mail**: mail.corp.dvpdev.me:587, STARTTLS, AUTH as `svc-nextcloud` (SOPS
  `NEXTCLOUD_SMTP_PASSWORD`), From `nextcloud@corp.dvpdev.me`; BookStack uses the same account.
  Needs the step-ca root on the VMs too.
