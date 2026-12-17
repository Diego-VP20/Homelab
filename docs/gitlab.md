# GitLab, runner and OpenBao

An internal GitLab CE for homelab projects, its CI runner and OpenBao as the secrets manager.
The IaC repo itself stays on GitHub. Security findings and fixes: [security](security.md#gitlab-runner-and-openbao).

| Host | IP / VMID | Size | Built by | Configured by |
| --- | --- | --- | --- | --- |
| `git` | 10.10.10.30 / 130 | 4 vCPU, 8 GB, 60 GB | `tofu/stacks/gitlab` | `roles/gitlab` |
| `runner` | 10.10.10.31 / 131 | 4 vCPU, 4 GB, 35 GB | `tofu/stacks/gitlab` | `roles/gitlab_runner` |
| `bao` | 10.10.10.32 / 132 | 1 vCPU, 1 GB, 8 GB | `tofu/stacks/openbao` | `roles/openbao` |

All three are VMs from `modules/debian-vms`. Each has a Proxmox firewall (policy DROP, IP and MAC
filter) defined in its stack, so a compromised guest can't change it.

```bash
make apply STACK=gitlab && make apply STACK=openbao
cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit gitlab,gitlab_runner,openbao
```

## GitLab

- Web: <https://gitlab.corp.dvpdev.me>, registry: `registry.corp.dvpdev.me`, both through the
  reverse proxy (routes in `group_vars/all/proxy.yml`). The VM only accepts 80/5050 from the proxy.
- Git over SSH: `git@git.corp.dvpdev.me:<group>/<project>.git`, straight to the VM over the admin
  VPN (or through the bastion). Git over HTTPS needs a personal access token; the account
  password is refused for Git.
- First login: `root`, password `GITLAB_ROOT_PASSWORD` (`mise exec -- sops -d secrets.sops.yaml`).
  GitLab then asks for 2FA (required for admins). Admin actions ask for the password again
  (admin mode).
- Instance settings enforced on every deploy (`roles/gitlab/files/settings.rb`): no sign-ups,
  everything private by default and public visibility disabled, webhooks can't reach internal
  addresses, no usage ping, no Gravatar, no Auto DevOps.
- Version: pinned to one minor (`gitlab_version`, now 19.6). Patch releases come in
  automatically with unattended-upgrades. For a new minor, check the
  [upgrade path](https://gitlab-com.gitlab.io/support/toolbox/upgrade-path/), change
  `gitlab_version` and the runner's `gitlab_runner_version`, and deploy.
- Sized small: 2 Puma workers, Sidekiq concurrency 10, no bundled Prometheus.

### SSO (Keycloak) and mail

Both are on (`gitlab_sso`, `gitlab_smtp_host` in `roles/gitlab/defaults/main.yml`):

- SSO: "Keycloak" button on the sign-in page (client in `group_vars/all/sso.yml`, secret
  `SSO_CLIENT_GITLAB_SECRET`). Keycloak decides who may sign in and already asks for TOTP, so SSO
  users aren't asked for a second GitLab 2FA. The first SSO login creates the GitLab user;
  GitLab CE can't turn Keycloak groups into admin rights, so promote admins by hand
  (Admin → Users). The local `root` login (password + GitLab 2FA) stays as the fallback.
- Mail: GitLab sends through mail.corp.dvpdev.me:587 (STARTTLS) as the AD account `svc-gitlab`
  (password `GITLAB_SMTP_PASSWORD`). Only corp.dvpdev.me mailboxes receive mail.

## Runner

- One instance runner, tags `podman`, `linux`, also runs untagged jobs. Default image
  `debian:trixie-slim`. Two jobs at a time, each limited to 3 GB and 3 CPUs.
- Docker executor on **rootless Podman**: the runner service and every job run as the
  `gitlab-runner` user. No Docker daemon, no root socket, `privileged = false`,
  `no-new-privileges`. Docker-in-Docker doesn't work; build images with Buildah or Kaniko.
- The VM's firewall lets it reach DNS, the proxy (GitLab, registry), the monitoring VM and the
  internet, and nothing else on private networks: no other servers, no Proxmox, no home LAN.
- Registered once by Ansible: a one-day root token limited to `create_runner` and `admin_mode`
  creates the runner over the API and is revoked right after. The runner token stays in
  `/etc/gitlab-runner/config.toml` (0600). To re-register, delete the runner in
  GitLab (Admin → CI/CD → Runners) and the config file, then deploy.
- Old images and volumes are pruned weekly (`podman-prune.timer`).
- The proxy serves a public Let's Encrypt certificate, so the runner and its jobs need no extra CA.

## OpenBao

- API and UI: <https://bao.corp.dvpdev.me:8200>, from the servers net and the admin VPN only (not
  behind the proxy). The certificate is self-signed for now:
  `ssh admin@bao.corp.dvpdev.me sudo cat /opt/openbao/tls/bao.crt > bao.crt`, then
  `export BAO_ADDR=https://bao.corp.dvpdev.me:8200 BAO_CACERT=bao.crt`. It moves to step-ca (ACME)
  once that is live.
- Version pinned in `roles/openbao/defaults/main.yml`, the `.deb` checked against a checksum
  taken from the GPG-signed release checksum list. Upgrade: change version + sha256, deploy.
- Storage: integrated raft on the VM. Snapshot for a copy of all secrets:
  `bao operator raft snapshot save bao.snap`.
- KV v2 store at `secret/`. Every request is written to `/var/log/openbao/audit.log` (secrets
  HMAC'd), rotated daily, kept 14 days. Audit devices are declared in the config file; creating
  them over the API stays disabled.

### Unsealing

OpenBao starts **sealed** after every restart or reboot and serves nothing until unsealed.

- Shamir seal: 3 key shares, any 2 unseal. The first deploy initialised OpenBao and wrote the
  shares and the root token into `secrets.sops.yaml` (`BAO_UNSEAL_KEY_1..3`, `BAO_ROOT_TOKEN`),
  encrypted with the same age key as every other secret.
- **After a reboot:** `cd ansible && bash ../scripts/with-secrets ansible-playbook site.yml --limit openbao`
  unseals it. By hand: `bao operator unseal` twice, with two different keys.
- Copy the keys and the root token into KeePassXC, then delete the safety copy
  `~/homelab/.secrets/openbao-init.json` that the first deploy left.
- Why not auto-unseal: the static-key seal would keep the key on the same VM disk as the data,
  and the cloud/HSM seals need a KMS we don't have. Manual unsealing after the rare reboot keeps
  a stolen disk or VM image useless.
- The root token is kept for Ansible and setup. Once Keycloak is live, add an OIDC login with an
  admin policy and revoke the root token (`bao token revoke`); generate a new one only when
  needed (`bao operator generate-root`).
- Next step for CI: JWT auth with GitLab's ID tokens (`id_tokens` in `.gitlab-ci.yml`), which
  needs a runner firewall rule to 10.10.10.32:8200.
