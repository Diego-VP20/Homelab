# Single sign-on (Keycloak)

Keycloak is the OpenID Connect identity provider for every homelab app. Users and groups come
from Active Directory on dc01 (read-only). VM 112 `keycloak` (10.10.10.12), built by
`tofu/stacks/sso` and configured by `ansible/roles/sso`. Security findings and fixes:
[security](security.md#keycloak-sso).

| | |
| --- | --- |
| Public URL | `https://sso.corp.dvpdev.me` (through the OPNsense proxy) |
| Realm for apps | `corp`, issuer `https://sso.corp.dvpdev.me/realms/corp` |
| Admin console | `https://sso.corp.dvpdev.me/admin/` **over the admin VPN only** |
| Admin login | `d-admin`, password `SSO_ADMIN_PASSWORD` in `secrets.sops.yaml`, TOTP set up at first login |

The proxy recognises the admin VPN by source address. `sso.corp.dvpdev.me` resolves to
192.168.0.4, which home machines reach over the LAN rather than the tunnel, so the admin
console answers 404 there. With WireGuard up, point the name at the firewall's tunnel address
for admin work, e.g. a hosts-file line `10.99.0.1 sso.corp.dvpdev.me` (Windows:
`C:\Windows\System32\drivers\etc\hosts`), and remove it afterwards.

## Adding an app (OIDC client)

1. Add an entry to `ansible/group_vars/all/sso.yml`:
   ```yaml
   homelab_sso_clients:
     - id: gitlab                    # client_id
       name: GitLab
       redirect_uris: [https://gitlab.corp.dvpdev.me/users/auth/openid_connect/callback]
       post_logout_redirect_uris: [https://gitlab.corp.dvpdev.me/]   # optional
       # pkce: false                 # only if the app can't send PKCE S256
   ```
2. Add its secret to SOPS as `SSO_CLIENT_<ID>_SECRET` (id upper-cased, `-` becomes `_`):
   `mise exec -- sops set secrets.sops.yaml '["SSO_CLIENT_GITLAB_SECRET"]' "\"$(openssl rand -base64 32)\""`.
   The app reads the same key with `lookup('env', 'SSO_CLIENT_GITLAB_SECRET')`.
3. `make deploy` (or `--limit keycloak`) creates or updates the client.

What every app gets:

| Setting | Value |
| --- | --- |
| Discovery | `https://sso.corp.dvpdev.me/realms/corp/.well-known/openid-configuration` |
| Flow | Authorization code + PKCE S256, confidential client (`client_secret_basic` or `_post`). No implicit, no password grant. |
| Scopes | `openid profile email groups` |
| Claims | `preferred_username` (AD `sAMAccountName`), `email`, `name`, `given_name`, `family_name`, `groups` |
| `groups` | Flat AD group names starting with `hl-`, e.g. `["hl-users", "hl-admins"]` (nested membership resolved) |
| Admin rights | Map them to the group `hl-admins` |
| Redirect URIs | Exact, as listed. No wildcards. |

The apps reach Keycloak through the proxy like a browser does, so they must trust the proxy's
certificate (Caddy local CA now, step-ca later; see [opnsense](opnsense.md#reverse-proxy-how-a-service-registers)).

## Users and login

- Users live in AD (`OU=Users,OU=Homelab`). Only members of `hl-users` (directly or nested)
  can sign in. Passwords are checked against AD on every login; Keycloak never changes AD.
- Every login needs a password **and** TOTP (any authenticator app). The first login asks to
  scan a QR code. Lost phone: an admin deletes the user's OTP credential in the admin console
  (realm `corp` → Users → Credentials) and the user enrols again.
- Each user should have `mail`, `givenName` and `sn` set in AD, or Keycloak asks for them
  at login and can't save them (read-only directory).
- 5 wrong passwords lock the account in Keycloak for 1 minute, growing to 15 minutes.

## How it is built

- PostgreSQL 17 on the same VM (localhost only) holds Keycloak's data.
- Keycloak runs from the release tarball in `/opt/keycloak/keycloak-<version>` (owned by root),
  as user `keycloak` with a sandboxed systemd unit. Config: `conf/keycloak.conf`; secrets in
  `/etc/keycloak/keycloak.env` (root only).
- Port 8080 (HTTP, behind the proxy) accepts only the proxy (10.10.10.1); SSH only the
  bastion (nftables in the VM). The management port 9000 (`/health`, `/metrics`)
  listens on localhost only; Alloy scrapes it locally and pushes to mon.
- The proxy passes only the login paths (`/realms/corp/protocol/openid-connect/*`,
  `/realms/corp/login-actions/*`, `/realms/corp/account*`, `/realms/corp/.well-known/*`,
  `/resources/*`) from everywhere; the admin console, admin API and the `master` realm answer
  only to the admin VPN (10.99.0.0/24). Option `public_paths` in `proxy.yml`.
- Realms are code: `roles/sso/templates/realm-{master,corp}.json.j2`, applied by
  [keycloak-config-cli](https://github.com/adorsys/keycloak-config-cli) on every deploy, which
  reverts console edits to what those files manage. Things the files don't mention (users'
  OTP, sessions, events) are left alone.
- Ansible logs in as the `iac` service account of the master realm (`SSO_IAC_CLIENT_SECRET`).
  On a fresh install Keycloak starts with a temporary admin client `iac-bootstrap`; the first
  run creates `iac` and deletes the bootstrap client.

## Operations

- **Before dc01 exists**: `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit keycloak -e sso_ldap_enabled=false`
  works; the `corp` realm then has no users.
- **Upgrade Keycloak** (watch [releases](https://github.com/keycloak/keycloak/releases): most
  patch releases carry security fixes):
  1. Download `keycloak-<ver>.tar.gz` and `.asc`, check the signature against the Keycloak key
     (fingerprint `861A B50E 8CC6 611F B6BC 01A6 B8F1 2EA2 6FD6 EEBA`, listed on
     keycloak.org/keys), take its `sha256sum`.
  2. Set `sso_version` and `sso_sha256` in `roles/sso/defaults/main.yml`. If a newer
     keycloak-config-cli jar exists for that version, bump `sso_config_cli_*` too.
  3. `make deploy`: unpacks the new version next to the old one, builds and restarts. The
     database is migrated on start. The old directory can be deleted afterwards.
- Java and PostgreSQL get security updates automatically (unattended-upgrades).
- Logs: `journalctl -u keycloak`. Login and admin events: admin console → realm → Events
  (kept 7 days).
- No backups: losing the VM means rebuilding it from code; users then enrol TOTP again.
