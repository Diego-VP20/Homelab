# Bastion

The only way to SSH into the servers net. VM 113 `bastion` at 10.10.10.13 (Debian 13, 1 vCPU,
1 GB), built by `tofu/stacks/bastion` and configured by `ansible/roles/bastion`. Security
findings and fixes: [security](security.md#bastion).

```
D.'s device ── WireGuard 10.99.0.0/24 ── OPNsense ── SSH :22 ── bastion 10.10.10.13
                                                                  │ jump only
                                                                  └── SSH :22 ── git, mon, ca, ... (10.10.10.0/24)
```

- OPNsense lets the admin VPN reach SSH on the bastion only; SSH from the VPN to any other
  server is blocked and logged (rules 398/399). Other ports (HTTPS, RDP, WinRM) are unchanged.
- The home LAN can't reach the bastion at all: connect the WireGuard tunnel first.
- Login is user `admin` with the admin SSH key **and** a TOTP code. No passwords.
- The bastion only forwards to port 22 on the servers net (any host, also ones not merged yet;
  the firewall's own SSH excluded). Agent
  forwarding, X11, tunnels and other ports are off. Your key never leaves your machine:
  ProxyJump authenticates to the target end to end through the bastion.

## One-time setup on your machine

1. Add the TOTP seed to your authenticator app (and a copy to KeePassXC):
   ```bash
   cd ~/Coding/Homelab
   echo "otpauth://totp/homelab:admin@bastion?secret=$(mise exec -- sops -d --extract '["BASTION_ADMIN_TOTP_SECRET"]' secrets.sops.yaml)&issuer=homelab"
   ```
   Turn it into a QR code with `qrencode -t ansiutf8 '<that line>'`, or type the secret in.
2. Add this to `~/.ssh/config` (WSL and the Debian desktop):
   ```
   Host bastion
     HostName 10.10.10.13
     User admin
     IdentityFile ~/.ssh/id_ed25519
     IdentitiesOnly yes
     ControlMaster auto
     ControlPath ~/.ssh/homelab-bastion.sock
     ControlPersist 1h
     ServerAliveInterval 15

   Host 10.10.10.13 bastion.corp.dvpdev.me
     ProxyJump none

   # Every server by short name, FQDN or IP, through the bastion.
   Host git mon ca sso cloud wiki mail runner bao watch k3s01 k3s02 *.corp.dvpdev.me 10.10.10.*
     User admin
     ProxyJump bastion
   ```
   Add new short names to the last `Host` line as services appear. `IdentitiesOnly` matters:
   sshd allows 3 attempts, and other keys in `~/.ssh` would use them up.

## Daily use

- `ssh bastion` asks for the TOTP code once; the connection stays open for an hour and every
  `ssh <server>`, `scp` or Ansible run in that hour reuses it without asking again.
- `make deploy` / `make check` open the same connection first (`make bastion`) and ask for the
  code if it isn't open. Ansible reaches the Debian VMs through it (`group_vars/debian.yml`).
- Close it early: `ssh -O exit bastion`.
- After a firewall deploy (it reloads, dropping open connections) the shared connection is
  dead: `ssh -O exit bastion`, then `ssh bastion` again. With `ServerAliveInterval` a dead
  connection closes by itself within about 45 seconds instead of hanging.
- Locked out after failed logins: sshd refuses your address for up to 2 minutes
  (`PerSourcePenalties`, shows as `Connection reset by peer`). Wait, then try again.
- Lost the TOTP app: the seed is in `secrets.sops.yaml`; add it again. A new seed:
  `mise exec -- sops set secrets.sops.yaml '["BASTION_ADMIN_TOTP_SECRET"]' "\"$(openssl rand 20 | base32)\""`,
  then `make deploy`.

## Logs

On the bastion (the journal is kept across reboots, max 500 MB):

- Logins: `journalctl -u ssh` shows the key fingerprint and the TOTP step of each login.
- Jumps: `journalctl -k -g bastion-jump` shows every connection to a server (target IP);
  refused targets show as `bastion-deny`.
- Dropped traffic: `journalctl -k -g bastion-drop`.

The SSH sessions on the targets are end-to-end encrypted, so the bastion logs who connected
where and when, not what was typed (that would need a recording proxy, see B9 in
[security](security.md#bastion)).

## Adding a service

Nothing to do here: every address on the servers net is a jump target. If a service needs
the bastion to accept another port (e.g. a metrics exporter for monitoring), add it to
`roles/bastion/templates/nftables.conf.j2`.
