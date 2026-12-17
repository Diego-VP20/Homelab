# Internal PKI (step-ca)

Every service on the servers net gets real TLS certificates automatically over ACME from
**step-ca** on `ca` (10.10.10.11, VM 111). Built by `tofu/stacks/ca` and `ansible/roles/ca`;
roots are trusted by `ansible/roles/ca_trust`. Security findings: [security](security.md#step-ca).

**Browser-facing names don't use step-ca.** Everything you open through the reverse proxy
(`<route>.corp.dvpdev.me`) is served with one public **Let's Encrypt wildcard certificate**
(`*.corp.dvpdev.me`), validated with DNS-01 at Cloudflare, so personal devices need nothing
installed and certificate logs show only the wildcard. step-ca is for server-to-server TLS
(proxy to backends, internal APIs, k3s, mail between servers), and only servers trust its root.

## For services: how to get a certificate

| What | Value |
| --- | --- |
| ACME directory | `https://ca.corp.dvpdev.me/acme/acme/directory` (Ansible: `homelab_acme_directory`) |
| Root CA | "dvpdev Homelab Root CA 2", in `homelab_ca_roots['homelab-root-ca']` (`group_vars/all/pki.yml`) |
| Root on every Debian VM and the Proxmox host | `/usr/local/share/ca-certificates/homelab-root-ca.crt`, part of `/etc/ssl/certs/ca-certificates.crt` |
| Allowed names | `<anything>.corp.dvpdev.me` and IPs in 10.10.10.0/24. No wildcards. |
| Lifetime | 7 days. Clients must renew automatically (Caddy, certbot, lego and cert-manager do). |
| Challenges | `http-01` (port 80) or `tls-alpn-01` (port 443) on your host |

Rules:

1. Request your **machine name** `<host>.corp.dvpdev.me` (it resolves to your own IP). Never
   request a proxy route name: those resolve to the proxy (192.168.0.4), which covers them
   with its Let's Encrypt wildcard. A host must not share its name with a proxy route (both get an
   A record in Unbound).
2. Let 10.10.10.11 reach the challenge port (80 or 443) through your host firewall.
3. Trust nothing extra: the system bundle already holds the root (role `ca_trust`, in the
   Debian and Proxmox plays). Apps with their own bundle (Java, Node) point at
   `/etc/ssl/certs/ca-certificates.crt` or the root file above.
4. Behind the proxy, plain `http://` backends are fine. An `https://` backend is verified
   against the root, with `<host>.corp.dvpdev.me` as the server name (looked up from the
   backend IP in `hosts.yml`), so its certificate must be for that name.

Client examples:

```bash
# certbot (Debian package): non-HTTP services such as Postfix/Dovecot
certbot certonly --standalone --server https://ca.corp.dvpdev.me/acme/acme/directory \
  -d mail.corp.dvpdev.me --deploy-hook 'systemctl reload postfix dovecot'
# certbot's default renewal window (30 days) is longer than the lifetime; set it in
# /etc/letsencrypt/renewal/mail.corp.dvpdev.me.conf:  renew_before_expiry = 3 days
```

```caddyfile
# Caddy on a service host (global options)
{
	acme_ca https://ca.corp.dvpdev.me/acme/acme/directory
}
```

```yaml
# cert-manager on k3s
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: homelab }
spec:
  acme:
    server: https://ca.corp.dvpdev.me/acme/acme/directory
    caBundle: <base64 of the root PEM>
    privateKeySecretRef: { name: homelab-acme }
    solvers: [{ http01: { ingress: {} } }]
```

## Trust chain

```
dvpdev Homelab Root CA 2          RSA 4096, until 2036, OFFLINE: key only in secrets.sops.yaml (CA_ROOT_KEY)
└── dvpdev Homelab Intermediate CA   ECDSA P-256, 5 years, key only on the ca VM
    └── leaf certificates            7 days, ACME

corp AD CS root (dc01 thread)     separate root for Windows: user/computer certs, LDAPS, RDP
```

Both the root and the intermediate carry critical **name constraints**: only
`corp.dvpdev.me` (and subdomains), 10.10.10.0/24 and 192.168.0.0/24. A device that trusts our
root can't be fooled into accepting a certificate for any other name, even if the CA VM is
taken over.

**Why AD CS is a separate root, not a parent or child of this one:** AD CS issues user and
computer certificates (UPN, e-mail, smart card logon) that the name constraints would refuse,
and an Enterprise Root is how AD CS publishes its own CRLs and trust through AD. Linking the
two would also make AD CS's CRL and renewal ceremonies depend on an offline root here. So
there are two roots, both distributed:

- Linux hosts: `ca_trust` installs every entry in `homelab_ca_roots`. The dc01 thread adds
  the AD CS root there (e.g. key `corp-adcs-root`).
- Windows domain members: AD distributes the AD CS root itself; the dc01 thread publishes
  ours with `certutil -dspublish -f homelab-root-ca.crt RootCA`.
- OPNsense: Caddy uses the root file `/usr/local/etc/caddy/homelab-root-ca.crt`.
- D.'s devices: install once (below).

## Trusting the root on your devices

Not needed for anything behind the proxy. Only for talking to a service directly with a
step-ca certificate (e.g. an internal API over the VPN).

The PEM is in `ansible/group_vars/all/pki.yml`. Check the fingerprint before trusting it:
SHA-256 `C2:C3:6B:AB:7D:D1:43:47:18:5D:5C:D7:C4:E5:5D:DF:D3:E9:64:14:4B:62:E4:58:A9:12:3C:83:CC:97:F6:D7`.

```bash
# Debian / WSL
awk '/BEGIN CERT/{p=1} p{sub(/^ +/,""); print} /END CERT/{exit}' ansible/group_vars/all/pki.yml \
  | sudo tee /usr/local/share/ca-certificates/homelab-root-ca.crt && sudo update-ca-certificates
```

```powershell
# Windows (current user), with the PEM saved as homelab-root-ca.crt. Firefox uses it too (enterprise roots are on by default on Windows).
Import-Certificate -FilePath homelab-root-ca.crt -CertStoreLocation Cert:\CurrentUser\Root
```

## Let's Encrypt on the proxy

- `roles/opnsense/templates/homelab-acme.global.j2` sets Caddy's issuer to Let's Encrypt with the
  Cloudflare DNS challenge (`cert_issuer acme`, `dns cloudflare`, resolvers 1.1.1.1). The file is
  root-only (0600) and its task never logs or diffs the token.
- Token: `CLOUDFLARE_DNS_API_TOKEN` in `secrets.sops.yaml`, a Cloudflare API token with only
  Zone → DNS → Edit on `dvpdev.me`. **It expires 2027-12-16**: before then, create a new one the
  same way, `sops set` it and redeploy the firewall from main.
- Limits that matter: 5 identical certificates per week (only by rebuilding the firewall over
  and over) and 5 failed validations per name per hour. One wildcard renewed by Caddy stays far
  below them.
- A route name must be one label (`grafana`, not `a.b`) to be covered by the wildcard.

## How it is managed

- step-ca comes from Smallstep's apt repository (key pinned in `roles/ca/files/smallstep.asc`)
  and is updated by unattended-upgrades like the rest of the system; it restarts after an upgrade.
- Config: `roles/ca/templates/ca.json.j2`. Only the ACME provisioner exists: no admin API,
  no passwords, no SSH CA, no SCEP.
- The intermediate is renewed by the next `make deploy` once it has less than a year left, or
  when it doesn't match the root. Ansible makes a new key and CSR on the VM and signs it on
  the admin machine with `CA_ROOT_KEY` (so deploy runs through `scripts/with-secrets`).
- Rebuilding the VM from scratch is safe: a new intermediate is signed automatically. The
  database (ACME accounts, issued-cert list) is lost; clients register again on their own.
- If the intermediate key is ever exposed: delete `/etc/step-ca/intermediate.crt` on the VM
  and run `make deploy`. Leaf certificates expire within 7 days, so there is no revocation list.
- If the root key is ever exposed: make a new root (command below), store the key with
  `sops set`, replace the PEM in `pki.yml`, delete the intermediate on the VM, `make deploy`,
  and re-trust it on your devices.

Root creation (the key goes straight into SOPS and is never written elsewhere unencrypted
except a temporary file that is shredded). The first root was replaced on 2026-12-16, the
day it was made, because its key had been printed into session logs. Never print decrypted
secrets (`sops -d`, `env`) in a shared session:

```bash
openssl req -x509 -new -newkey rsa:4096 -nodes -keyout key -out root.crt -sha256 -days 3650 \
  -subj "/O=dvpdev/CN=dvpdev Homelab Root CA 2" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:1" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" -addext "subjectKeyIdentifier=hash" \
  -addext "nameConstraints=critical,permitted;DNS:corp.dvpdev.me,permitted;IP:10.10.10.0/255.255.255.0,permitted;IP:192.168.0.0/255.255.255.0"
jq -Rs . < key | mise exec -- sops set --value-stdin secrets.sops.yaml '["CA_ROOT_KEY"]' && shred -u key
```
