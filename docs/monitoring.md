# Monitoring

Metrics, logs and alerts for everything in the homelab. One VM, `mon` (10.10.10.20, VM 120),
built by `tofu/stacks/monitoring` and configured by `ansible/roles/monitoring`. Every Debian VM
runs the agent from `ansible/roles/alloy`. Security findings and fixes:
[security](security.md#monitoring).

Open it at **https://grafana.corp.dvpdev.me** (through the reverse proxy).

## How it fits together

```
every Debian VM ── Alloy ──push──> mon:9091 metrics ─> Prometheus ─> Alertmanager ─> mail
  (node metrics,               └─> mon:3100 logs ────> Loki          (127.0.0.1)
   journal, local /metrics)        (write-only Alloy receivers)          │
OPNsense ── syslog (RFC 5424, TCP) ──> mon:1514 ────────> Loki           │
                                                                         ▼
Prometheus on mon pulls: Proxmox API (pve-exporter), iLO Redfish (idrac_exporter),
                         OPNsense node_exporter (10.10.10.1:9100)     Grafana :3000 <── proxy
```

| Piece | Where | Notes |
| --- | --- | --- |
| Prometheus 3.13 LTS | mon `:9090` | 7 days or 15 GB, whichever comes first. UI from the admin VPN. |
| Alertmanager | mon `:9093` | UI from the admin VPN. Mails through the mail server once `GRAFANA_SMTP_PASSWORD` exists. |
| Loki | mon `127.0.0.1:3101` | 7 days, local disk. Only Grafana and Alloy talk to it. |
| Grafana | mon `:3000` | Only the proxy may connect. Local `admin`, single sign-on once Keycloak runs. |
| Alloy (receivers) | mon `:9091`, `:3100`, `:1514` | Accept pushes from the servers net and syslog from OPNsense. They can't be read. |
| Alloy (agent) | every Debian VM | Node metrics (built-in node_exporter, plus systemd units), the journal. Listens on localhost only. |
| pve-exporter | mon `127.0.0.1:9221` | Proxmox API as `prometheus@pve` (PVEAuditor), certificate checked against the cluster CA. |
| idrac_exporter | mon `127.0.0.1:9348` | iLO 5 over Redfish, read-only account, iLO's certificate pinned. |
| node_exporter plugin | OPNsense `10.10.10.1:9100` | Only mon may connect (rule 207). |

Proxmox and iLO live on the home LAN, which the servers net may never reach. Rules 208 and 209
on OPNsense let only mon through, only to 192.168.0.3:8006 and 192.168.0.2:443.

For a live list of machines that needs no configuration, see [Pulse](pulse.md).

## Adding your service (convention)

**Metrics.** Serve `/metrics` on localhost (or any port, bound to 127.0.0.1) and list it on your
host in `ansible/group_vars/all/hosts.yml`. Your host's Alloy scrapes it and pushes it to mon,
so no port opens and no firewall rule is needed:

```yaml
homelab_hosts:
  git:
    ...
    metrics:
      - job: gitlab          # the Prometheus job label
        port: 9168
        path: /metrics       # optional, default /metrics
        scheme: http         # optional
        interval: 30s        # optional
```

Then run the baseline play for your host (`make deploy`, or `--limit <host>`). Things that
can't run Alloy (appliances, Windows without Alloy) get a scrape job in
`roles/monitoring/templates/prometheus.yml.j2` instead, plus a VM firewall rule allowing
10.10.10.20.

**Logs.** Nothing to do: Alloy ships the whole journal, labelled `host` and `unit`. Log to the
journal (stdout of a systemd service) or add a `loki.source.file` block if you must log to files.
Never log secrets.

**Dashboards.** Export the dashboard JSON from Grafana ("Export for sharing externally" off),
save it as `ansible/roles/monitoring/files/dashboards/<service>.json`, use the data source uid
`prometheus` or `loki`. A dashboard from grafana.com goes into `grafana_gnet_dashboards` in
`roles/monitoring/defaults/main.yml` with its revision and sha256. Dashboards are code:
changes in the UI can't be saved over them, so edit, export and commit.

**Alerts.** Add `ansible/roles/monitoring/files/alerts/<service>.yml` (Prometheus rule format,
checked with `promtool` on deploy). Use `severity: warning` or `critical`. Base alerts already
cover: unreachable targets, hosts that stop reporting, disks over 90 %, memory, failed systemd
units, Proxmox storage over 70 %, stopped guests that should run, iLO hardware health and SSD
wear.

## Secrets

| Secret | Where | Used for |
| --- | --- | --- |
| `GRAFANA_ADMIN_PASSWORD` | `secrets.sops.yaml` | Grafana's local `admin` (break-glass once SSO runs). |
| `GRAFANA_SECRET_KEY` | `secrets.sops.yaml` | Encrypts secrets in Grafana's database. Never change it. |
| `SSO_CLIENT_GRAFANA_SECRET` | `secrets.sops.yaml` | Keycloak client `grafana` ([sso](sso.md)). Grafana shows "Single sign-on" once it is set. |
| `GRAFANA_SMTP_PASSWORD` | `secrets.sops.yaml` (DC01 PR) | `svc-grafana` on the mail server, for alert mails from Alertmanager and Grafana. |
| `ILO_EXPORTER_USER`, `ILO_EXPORTER_PASSWORD` | `~/homelab/.secrets/ilo.env`, not in the repo | Dedicated iLO account for the exporter (Login privilege only). Loaded by `scripts/with-secrets`, moved by the USB sync. |
| Proxmox token `prometheus@pve!mon` | created by Ansible on the host, stored only on mon | pve-exporter. Delete `/etc/pve-exporter/pve.yml` on mon and re-run to rotate it. |

`ilo.env` looks like this (mode 600):

```bash
ILO_EXPORTER_USER='<exporter account>'
ILO_EXPORTER_PASSWORD='...'
```

## Operations

- Deploy: `make apply STACK=monitoring`, then `make deploy` (baseline + firewall + mon).
- Alert mails go to `monitoring_alert_to` (`roles/monitoring/defaults/main.yml`).
- Updates: Grafana, Loki and Alloy come from Grafana's signed apt repo and update with the
  automatic security updates. Prometheus, Alertmanager, the iLO and Proxmox exporters are
  pinned in `roles/monitoring/defaults/main.yml`: bump version + sha256 and re-deploy.
- iLO certificate changes (new hostname or a step-ca certificate): replace
  `roles/monitoring/files/ilo.pem` and `ilo_name`, re-deploy. Until then the `idrac` target is
  down and `TargetDown` fires.
- Disk: 40 GB. Prometheus stops at 15 GB, Loki keeps 7 days with ingestion limits.
