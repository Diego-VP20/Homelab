# k3s

D.'s Kubernetes playground for their own apps. Core services (login, DNS, Git, mail) stay
outside it on purpose, so tinkering here can't break them. Built by `tofu/stacks/k3s` and
configured by `ansible/roles/k3s`. Security findings and fixes: [security](security.md#k3s).

| Host | IP | VMID | Role | Size |
| --- | --- | --- | --- | --- |
| k3s01 | 10.10.10.50 | 150 | server (control plane, also runs pods) | 2 cores, 4 GB, 30 GB |
| k3s02 | 10.10.10.51 | 151 | agent | 4 cores, 8 GB, 30 GB |

k3s `v1.37.3+k3s1` with its defaults: SQLite datastore, Traefik ingress, ServiceLB,
local-path storage (on the node's disk), metrics-server, CoreDNS. Pod network 10.42.0.0/16,
services 10.43.0.0/16, flannel over WireGuard between the nodes.

## Access (kubectl)

`make deploy` writes D.'s kubeconfig to `~/homelab/.secrets/k3s/kubeconfig` on the machine
that ran it (user `d`, cluster-admin, client key made locally and never copied anywhere). The
USB sync carries it to the other machine.

Over the admin VPN (WireGuard up):

```bash
mise install            # kubectl is pinned in mise.toml
export KUBECONFIG=~/homelab/.secrets/k3s/kubeconfig
kubectl get nodes
```

Through the bastion instead (no VPN on that device, only SSH to the bastion):

```bash
ssh -N -L 6443:10.10.10.50:6443 <you>@bastion.corp.dvpdev.me &
kubectl --server https://127.0.0.1:6443 get nodes   # 127.0.0.1 is in the API certificate
```

- The API (6443) only answers the VPN, the bastion and the nodes (Proxmox firewall on the VMs).
- The certificate is valid for one year; `make deploy` renews it when under 30 days remain.
- Lost laptop / leaked kubeconfig: `kubectl delete clusterrolebinding homelab-admin-d` (as
  root on k3s01: `sudo kubectl ...`) revokes it at once. Then delete the files in
  `~/homelab/.secrets/k3s/` on your machines and deploy again; the new certificate gets
  the binding back.
- The root kubeconfig `/etc/rancher/k3s/k3s.yaml` (system:masters, can't be revoked) stays on
  k3s01, root only. Use it only when your own is broken: `ssh admin@10.10.10.50 sudo kubectl ...`.

## Namespaces

Every namespace in `k3s_namespaces` (`ansible/roles/k3s/defaults/main.yml`: `default`, `apps` and the empty system ones
`kube-public`, `kube-node-lease`) gets a baseline:

- **Pod Security "restricted"** (cluster default, only `kube-system` is exempt): pods run as
  non-root, drop all capabilities, no host paths/network, seccomp `RuntimeDefault`.
- **Network policy `baseline`**: traffic in only from the same namespace and Traefik; traffic
  out only to DNS, the same namespace, the internet and the reverse proxy (192.168.0.4, so
  `*.corp.dvpdev.me` services work). The home LAN and the servers net (DC, GitLab, ...) are
  not reachable from pods.
- The `default` service account mounts no API token; give a workload its own service
  account with the RBAC it needs if it talks to the API.

New namespace: add it to `k3s_namespaces` and deploy (a namespace made with `kubectl create`
has none of this). An image that can't run as non-root: relax only that namespace,
`kubectl label ns <ns> pod-security.kubernetes.io/enforce=baseline`.

## Exposing an app

The reverse proxy on OPNsense does TLS and forwards plain HTTP to Traefik on k3s01:80
(the only source allowed to reach port 80).

1. Add the route to `ansible/group_vars/all/proxy.yml` (never name it like a host in
   `hosts.yml`, the DNS records would clash):
   ```yaml
   - name: myapp                    # → myapp.corp.dvpdev.me
     backend: http://10.10.10.50
   ```
   and run the firewall play (`make deploy` or `--limit firewall`).
2. In the cluster, an Ingress for that name (no TLS section, the proxy does TLS):
   ```yaml
   apiVersion: networking.k8s.io/v1
   kind: Ingress
   metadata: {name: myapp, namespace: apps}
   spec:
     rules:
       - host: myapp.corp.dvpdev.me
         http:
           paths:
             - {path: /, pathType: Prefix, backend: {service: {name: myapp, port: {number: 80}}}}
   ```

Anything that isn't HTTP(S) stays inside the cluster or goes over the VPN
(`kubectl port-forward`).

## Operations

- Config: `/etc/rancher/k3s/config.yaml` from `templates/config.yaml.j2`. Admission and audit
  policies in `/var/lib/rancher/k3s/server/{psa,audit}.yaml`; cluster objects managed by the
  repo in `server/manifests/homelab-policies.yaml` (k3s re-applies it when it changes).
- Audit log: `/var/lib/rancher/k3s/server/logs/audit.log` on k3s01 (metadata only, 30 days,
  at most 6 × 50 MB, about three weeks at idle).
- Upgrade: set `k3s_version` and `k3s_sha256` (from the release's `sha256sum-amd64.txt`) in
  the role defaults, then `make deploy`. Read the release notes first; one minor version at
  a time.
- Rebuild: the cluster holds nothing that isn't in Git or in an app's own repo (no backups,
  by decision). `tofu destroy`/`apply` on the stack, then `make deploy`. The new cluster has a
  new CA, so delete `~/homelab/.secrets/k3s/` first to get a fresh kubeconfig.
- Monitoring: Alloy from the Debian baseline pushes node metrics and the journal (k3s logs
  included) to mon; outbound only, nothing to open. Cluster metrics (kubelet, API) need a
  scrape token and aren't listed under `metrics:` in `hosts.yml` yet.
