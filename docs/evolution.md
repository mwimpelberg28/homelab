# Evolution

How the lab got to where it is, reconstructed from the history of the
previous repository,
[mwimpelberg28/homelab-legacy](https://github.com/mwimpelberg28/homelab-legacy), and from
the systems themselves. The reasons for each decision are on the
[Design decisions](design-decisions.md) page.

```mermaid
timeline
  title Kubernetes in the lab
  Dec 2025 : kubeadm on Ubuntu VMs : Terraform and Ansible : Canal, Longhorn, MetalLB, Argo CD
  Jun 2026 : OpenTelemetry Collectors as Argo CD apps : Helm charts instead of vendored manifests : OpenTelemetry Demo
  Sep 2026 : Longhorn replaced by NFS : OpenTelemetry Demo 3.0
  Nov 2026 : Talos Linux : phased bootstrap script
  Dec 2026 : Cluster rebuilt on new VMs : This repository
```

Source: [diagrams/evolution.mmd](../diagrams/evolution.mmd)

## December 2025: kubeadm, built with Terraform and Ansible

The first version of the cluster was three Ubuntu 24.04 VMs, one on each
Proxmox node, each with 1 vCPU, 4 GB of RAM and an 80 GB disk on the NAS
(the `proxmox_vms` NFS storage). They were defined in Terraform with the
`bpg/proxmox` provider. Ansible then prepared the nodes (swap off, kernel
modules, sysctls, containerd, kubeadm from `pkgs.k8s.io`) and ran
`kubeadm` to build the cluster.

On top of that:

- **Canal** (Calico plus Flannel) for pod networking, from a vendored
  5,000-line manifest.
- **MetalLB** in L2 mode, also from a vendored manifest, with a pool of
  10.4.20.15 – 10.4.20.20 (today's pool is 10.4.20.2 – 10.4.20.6).
- **Longhorn** for replicated block storage.
- **Argo CD**, exposed through a MetalLB LoadBalancer Service.

The Pi's Nginx Proxy Manager and BIND 9 were already there, as Docker
Compose projects.

## June 2026: observability, and charts instead of vendored manifests

- OpenTelemetry Collectors came into the cluster as two Argo CD apps: an
  agent DaemonSet (host and kubelet metrics, pod logs, OTLP from apps) and a
  cluster Deployment (cluster metrics and Kubernetes events). Both send to
  Mimir, Loki and Tempo on the grafana VM.
- MetalLB and Longhorn moved to Argo CD apps with **two sources**: the
  upstream Helm chart at a pinned version, plus the lab's own configuration
  from Git. This deleted a 2,042-line vendored MetalLB manifest and made
  upgrades a one-line version bump: MetalLB went from 0.13.11 to 0.16.1 the
  same day.
- The [OpenTelemetry Demo](https://opentelemetry.io/docs/demo/) became the
  cluster's test workload: a microservice shop with a built-in load
  generator, whose telemetry goes through the lab's collectors. Its load
  generator was switched to k6 with a headless browser, and its metrics and
  traces were dual-written to the demo's own Prometheus and Jaeger as well
  as to the lab stack.

## September 2026: NFS replaces Longhorn

Longhorn kept three replicas of every volume, but the nodes' disks were
themselves on the NAS. Every write went to the NAS three times, with no real
redundancy gained, and the NAS was overloaded: SNMP timeouts, a high load
average, little free memory. Longhorn was replaced by
[csi-driver-nfs](https://github.com/kubernetes-csi/csi-driver-nfs) and a
single `nfs` StorageClass pointing straight at the NAS. The first version
forced NFS 4.1, which the NAS refused, so the StorageClass now lets the
client negotiate the version.

The same month, the OpenTelemetry Demo moved to release 3.0 (chart 0.41.0),
after running the new release side by side with the old one. Its ad service
and Prometheus got larger memory limits and a startup probe after
crash loops under load.

## November 2026: Talos Linux

The Ubuntu, Ansible and kubeadm layer was replaced by
[Talos Linux](https://www.talos.dev/): an immutable OS with no SSH or shell,
configured entirely through its API. A single script builds the cluster from
VMs booted off the Talos ISO (`talosctl gen secrets`, `gen config`,
`apply-config`, `bootstrap`). Flannel, the Talos default, replaced Canal.

A bootstrap script then installs Argo CD and applies the apps in phases
(infrastructure, collectors, demo), because the single etcd member fell
behind when every chart synced at once.

## December 2026: rebuilt, and this repository

The cluster was rebuilt on three new Talos VMs: today all three run on pve1,
with 4 vCPU and 8 to 16 GB each, and their disks on local ZFS rather than
the NAS. Talos enforces the `baseline` Pod Security Standard, which blocked
MetalLB, the NFS driver and the collectors on the fresh cluster, so their
namespaces are now created with the `privileged` label.

The previous repository still described the kubeadm, Terraform, Ansible and
Canal setup. This repository was started from scratch, with every value
collected from the running systems, and the Argo CD apps moved here with it.
What comes next is on the roadmap: Talos, the Pi and Proxmox as code, and
Traefik in place of Nginx Proxy Manager.
