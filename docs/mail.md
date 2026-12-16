# Mail (internal only)

Postfix + Dovecot on `mail` (10.10.10.45, VM 145, Debian 13), built by `tofu/stacks/mail` and
configured by `ansible/roles/mail`. Security findings and fixes: [security](security.md#mail).

Mail only flows inside `corp.dvpdev.me`. Nothing is sent to or received from the internet:
no MX record, no relay, no outbound SMTP. That is D.'s decision (2026-12-16).

## What it offers

| Endpoint | For | Rules |
| --- | --- | --- |
| `mail.corp.dvpdev.me:587` | services (GitLab, Grafana, Nextcloud) and D.'s mail client sending | STARTTLS required, AUTH PLAIN/LOGIN with an AD account in `Mail Users` |
| `mail.corp.dvpdev.me:993` | reading mail (D.'s client, Nextcloud Mail) | IMAPS, AD login |
| `127.0.0.1:25` | the mail host itself (cron, unattended-upgrades) | not reachable from other hosts |

Reachable from the servers net and the admin VPN (10.99.0.0/24) only. From home, connect the
WireGuard tunnel first; the name resolves to 10.10.10.45 through OPNsense's DNS.

## Users and addresses

- Users are AD accounts (dc01) in `CN=Mail Users,OU=Groups,OU=Homelab,DC=corp,DC=dvpdev,DC=me`
  (nested groups count). Disabled accounts and non-members have no mailbox and can't log in.
- Address = `<sAMAccountName>@corp.dvpdev.me` (e.g. `d@`), plus `+tag` variants. Logins may be
  `d`, `D` or `d@corp.dvpdev.me`.
- Passwords are checked by AD (Dovecot binds as the user over LDAPS), so AD's lockout and
  expiry apply. Dovecot looks users up with the read-only `svc-mail` account
  (`MAIL_LDAP_BIND_PASSWORD`, owned by the dc01 role).
- A login may only send as its own address, or as an alias in `mail_sender_aliases`
  (`roles/mail/defaults/main.yml`): `gitlab@` → `svc-gitlab`, `grafana@` → `svc-grafana`,
  `nextcloud@` → `svc-nextcloud`.
- `root` and `postmaster` go to `d` (`mail_postmaster`).
- Mail to an unknown user bounces back to the sender. Mail to any other domain is refused at
  SMTP time (`554 Relay access denied`).

### Service settings (GitLab, Grafana, Nextcloud…)

```
host: mail.corp.dvpdev.me   port: 587   security: STARTTLS (required)   auth: plain/login
user: svc-<service>         password: <SERVICE>_SMTP_PASSWORD in secrets.sops.yaml
from: <service>@corp.dvpdev.me (alias above) or svc-<service>@corp.dvpdev.me
```

A new sender: add the account to `Mail Users` (dc01 role) and, for a nicer From address, an
entry in `mail_sender_aliases`. The service must trust the certificate (step-ca root, or the
self-signed one until step-ca exists).

## Certificates

- Until step-ca exists, the role makes a self-signed certificate
  (`/etc/ssl/mail/self-signed.crt`). Clients have to accept it once.
- When `homelab_acme_directory` is set (`group_vars/all/pki.yml`, step-ca role), the role
  switches to a certificate from step-ca: `certbot certonly --standalone` (http-01 on port 80,
  open only to 10.10.10.11), renewed by `certbot.timer` 3 days before expiry (leaves last 7
  days), deploy hook reloads Postfix and Dovecot. certbot trusts step-ca through the system
  bundle, so the `ca_trust` role must have run on the host.
- Dovecot verifies dc01's LDAPS certificate against the AD root CA
  (`ansible/files/pki/ad-root-ca.crt`, from the dc01 role).

## Storage

Maildir under `/var/vmail/<login>/Maildir`, owned by the `vmail` user (uid 5000). No quota,
25 MiB message limit. No backups (homelab decision): mail is lost with the disk.

## Network rules

- Proxmox VM firewall (`tofu/stacks/mail`): inbound DROP except 587/993 and ping from servers +
  VPN, SSH from the bastion only, 80 from step-ca. Outbound TCP 25/465/587 rejected. IP and MAC
  filter on (the VM can't spoof addresses).
- OPNsense: rules 212–214 block TCP 25/465/587 from the whole servers net to the internet.
- Postfix: no relayhost, `default_transport = error`, so even a misconfiguration can't send out.

## Build and deploy

Needs dc01 deployed (LDAPS, `svc-mail`, `Mail Users`, `ansible/files/pki/ad-root-ca.crt`) and
`MAIL_LDAP_BIND_PASSWORD` in `secrets.sops.yaml`; the role stops with a clear message otherwise.

```bash
make init STACK=mail && make plan STACK=mail && make apply STACK=mail
cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit mail
```

The OPNsense rules come with the next firewall deploy (from `main`, since the rule list is
owned by the repo).

## Checks

```bash
# on mail (ssh mail, through the bastion: run `ssh bastion` first)
sudo doveadm user d                      # AD lookup works, d is in Mail Users
sudo doveadm auth test d                 # password check against AD
printf 'Subject: test\n\nhi\n' | sudo sendmail d   # local delivery
sudo journalctl -u postfix@- -u dovecot -n 50

# from a server or the VPN
openssl s_client -connect mail.corp.dvpdev.me:993 -quiet
openssl s_client -starttls smtp -connect mail.corp.dvpdev.me:587
```
