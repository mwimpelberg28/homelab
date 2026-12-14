# Design decisions

The main choices behind the lab, what each one costs, and what would change
it. How the lab got here is on the [Evolution](evolution.md) page.

| # | Decision | In short |
|---|---|---|
| 1 | [Talos Linux for Kubernetes](#1-talos-linux-for-kubernetes) | No node OS to maintain |
| 2 | [GitOps with Argo CD, charts plus local values](#2-gitops-with-argo-cd-charts-plus-local-values) | A merged pull request is a deployment |
| 3 | [MetalLB addresses, TLS at the edge](#3-metallb-addresses-tls-at-the-edge) | No Ingress controller in the cluster |
| 4 | [NFS for persistent volumes](#4-nfs-for-persistent-volumes) | One copy, on the NAS |
| 5 | [Edge services on a Raspberry Pi](#5-edge-services-on-a-raspberry-pi) | DNS, TLS and passwords outside the cluster |
| 6 | [Private addresses in public DNS, DNS-01 certificates](#6-private-addresses-in-public-dns-dns-01-certificates) | Trusted HTTPS with no open ports |
| 7 | [Observability outside the cluster, OpenTelemetry everywhere](#7-observability-outside-the-cluster-opentelemetry-everywhere) | Telemetry survives a cluster rebuild |
| 8 | [No secrets in Git](#8-no-secrets-in-git) | Not even encrypted |

## 1. Talos Linux for Kubernetes

**Decision.** The cluster runs on [Talos Linux](https://www.talos.dev/), an
immutable OS managed only through its API, instead of kubeadm on Ubuntu.

**Why.** The kubeadm version needed Terraform for the VMs, a 100-line
Ansible playbook to prepare each node (swap, kernel modules, sysctls,
containerd, Kubernetes packages) and then kubeadm itself, and every node was
a general-purpose Ubuntu server to patch. With Talos the node OS is a single
image, its whole configuration is a machine config file, and a rebuild is
`apply-config` and `bootstrap`. Nothing drifts, because there is no shell to
change things from.

**Trade-offs.**
- No SSH: debugging goes through `talosctl` (logs, dmesg, service status)
  and `kubectl debug`.
- Talos enforces the `baseline` Pod Security Standard. MetalLB, the NFS
  driver and the collectors need host access, so their namespaces carry the
  `privileged` label.
- One control plane node and one etcd member: no control plane
  redundancy, and etcd falls behind if every chart syncs at once, which is
  why the bootstrap applies apps in phases.

## 2. GitOps with Argo CD, charts plus local values

**Decision.** Everything in the cluster beyond Talos's own components is an
Argo CD Application synced from this repository. Most Applications have two
sources: an upstream Helm chart pinned to a version, and the lab's own
values or manifests from `kubernetes/configs/`. A root "app of apps" syncs
the Application definitions themselves.

**Why.** Git is the record of what runs, and a change is reviewed as a pull
request before it is applied. Pinned upstream charts replaced vendored
manifests (one of them was 2,042 lines): an upgrade is a one-line version
change, and the repository holds only what is specific to the lab.
Automated sync with self-heal undoes changes made by hand.

**Trade-offs.**
- Every merge to `main` deploys at once; there is no staging cluster.
- The cluster depends on GitHub and on the chart repositories being
  reachable to change anything (running workloads are not affected).
- `root` does not prune, so retiring an app takes a deliberate extra step.

## 3. MetalLB addresses, TLS at the edge

**Decision.** Services that need to be reached from the lab get their own
address from MetalLB in L2 mode (pool 10.4.20.2 – 10.4.20.6). The cluster
has no Ingress controller: Nginx Proxy Manager on the Pi terminates TLS for
every service in the lab, inside and outside the cluster.

**Why.** One proxy and one wildcard certificate serve everything: the
Proxmox UI, the NAS, Grafana and the cluster's services all follow the same
pattern. L2 mode needs nothing from the router: the addresses behave like
ordinary hosts on the lab network.

**Trade-offs.**
- One address per exposed service, from a pool of five.
- In L2 mode a single node answers for each address, so its traffic is not
  load balanced across nodes, and failover waits for MetalLB to notice the
  node is gone.
- Behind the proxy, most backends (Grafana, the NAS, the OpenTelemetry
  Demo) are reached over plain HTTP on the lab network.

## 4. NFS for persistent volumes

**Decision.** Persistent volumes are directories on the Synology NAS,
provisioned by [csi-driver-nfs](https://github.com/kubernetes-csi/csi-driver-nfs)
through the default StorageClass `nfs`.

**Why.** The cluster used Longhorn at first, with three replicas of every
volume. The nodes' own disks were on the same NAS at the time, so each write
reached the NAS three times with no real gain in redundancy, and the NAS was
overloaded. A single NFS copy is simpler, puts far less load on the NAS, and
makes the data visible as plain files in the share.

**Trade-offs.**
- The NAS is a single point of failure for every stateful workload.
- NFS is slower than local disk, and not suited to databases with heavy
  random writes.
- No volume snapshots from Kubernetes.

## 5. Edge services on a Raspberry Pi

**Decision.** The reverse proxy, the lab's DNS zone, Vaultwarden and
Portainer run in Docker on a Raspberry Pi 4, not on Proxmox or in
Kubernetes.

**Why.** These are the services needed to fix everything else: reaching the
web UIs, resolving lab names, and the passwords themselves. On a separate,
low-power box they keep running while a Proxmox node, the NAS or the cluster
is down or being rebuilt.

**Trade-offs.**
- A single small host with an SD card as its disk. A second SD card is
  refreshed with a full clone every day, so a failed card can be swapped;
  the [Rebuild the Pi](../runbooks/rebuild-pi.md) runbook covers the rest.
- Docker on the Pi is configured by hand today; the roadmap moves it to
  Ansible.

## 6. Private addresses in public DNS, DNS-01 certificates

**Decision.** Cloudflare holds `rp.mwimpelberg.com` and the wildcard
`*.rp.mwimpelberg.com`, both pointing at the Pi's private address. A Let's
Encrypt wildcard certificate is issued through the DNS-01 challenge with the
Cloudflare API.

**Why.** Every device in the lab gets working names and a publicly trusted
certificate with no local DNS overrides, no private certificate authority to
install, and no port open to the internet. The names resolve anywhere, but
the address only works inside the lab.

**Trade-offs.**
- The service names are visible in public DNS.
- Renewal depends on Cloudflare's API and on a Cloudflare token stored on
  the Pi.
- The services can't be reached from outside the lab without a VPN.

## 7. Observability outside the cluster, OpenTelemetry everywhere

**Decision.** Grafana, Loki, Mimir and Tempo run on their own VM, not in the
cluster. Telemetry reaches them through OpenTelemetry Collectors (in the
cluster and on the utility VM nexus), Grafana Alloy on the Pi, and Promtail
on the grafana VM itself.

**Why.** Monitoring that runs inside the thing it monitors goes dark exactly
when it is needed, and loses its history when the cluster is rebuilt, which
has happened more than once. OpenTelemetry keeps the collection side vendor-neutral: the
same OTLP pipelines feed Mimir, Loki and Tempo here, and could feed any
other backend.

**Trade-offs.**
- One VM, no replication: if it is lost, so is the history. Retention is
  30 days.
- Several agents (OpenTelemetry Collector, Alloy, Promtail) to know
  instead of one.

## 8. No secrets in Git

**Decision.** No secret is committed to this repository, not even in
encrypted form. Code refers to secrets by name, and the values come from
Vaultwarden through the Bitwarden CLI when a script runs. For example,
Argo CD's read-only repository token is read from Vaultwarden by
[`add-repo-credential.sh`](../kubernetes/bootstrap/add-repo-credential.sh)
and piped straight into the cluster.

**Why.** The repository is meant to be public. Encrypted secrets in a public
repository stay safe only as long as the encryption key does, and they can't
be removed from Git history later.

**Trade-offs.**
- Rebuilding needs Vaultwarden, which itself runs on the Pi, so the secrets
  the Pi needs to rebuild itself need a break-glass copy outside the lab.
- Secrets are not versioned with the code that uses them.
