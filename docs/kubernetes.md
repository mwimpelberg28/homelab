# Kubernetes

A three-node Talos Linux cluster runs on Proxmox VMs on pve1. Argo CD keeps
the cluster in step with the [`kubernetes/`](../kubernetes/) directory of
this repository, MetalLB gives Services addresses on the lab network, and
csi-driver-nfs provides persistent volumes on the Synology NAS.

## Cluster

| Setting | Value |
|---|---|
| Distribution | Talos Linux v1.14.6 |
| Kubernetes | v1.37.1 |
| Cluster name | `mwimpelberg-cluster` |
| API endpoint | `https://10.4.20.241:6443` |
| Container runtime | containerd 2.3.7 |
| CNI | Flannel (Talos default), with kube-proxy |
| Pod network | 10.244.0.0/16, one /24 per node |
| Service network | `kubernetes` Service at 10.96.0.1 |
| etcd | single member, on the control plane node |

| Node | Role | Address | Pod CIDR | VM (see [Proxmox](proxmox.md)) |
|---|---|---|---|---|
| k8s-c01-n01 | control plane | 10.4.20.241 | 10.244.0.0/24 | 102 on pve1, 4 vCPU, 8 GB |
| k8s-c01-n02 | worker | 10.4.20.82 | 10.244.2.0/24 | 105 on pve1, 4 vCPU, 16 GB |
| k8s-c01-n03 | worker | 10.4.20.211 | 10.244.1.0/24 | 104 on pve1, 4 vCPU, 16 GB |

Talos has no SSH or shell. Nodes are managed through the Talos API with
`talosctl`, and the cluster through `kubectl`. The node addresses come from
DHCP on the lab network.

## GitOps with Argo CD

Argo CD v3.6.6 runs in the `argocd` namespace, installed from the upstream
manifest pinned to that version by
[`kubernetes/bootstrap/install-argocd.sh`](../kubernetes/bootstrap/install-argocd.sh).
Everything beyond the Talos system components is an Argo CD Application with
automated sync and self-heal.

[`root.yaml`](../kubernetes/bootstrap/root.yaml) is an "app of apps": it syncs
the Application definitions in [`kubernetes/apps/`](../kubernetes/apps/), so
those come from Git too.
Most of those use two sources: an upstream Helm chart, pinned to a version,
plus a path or values file from [`kubernetes/configs/`](../kubernetes/configs/)
on `main`. The [`kubernetes/` README](../kubernetes/README.md) covers changing,
adding and bootstrapping apps.

| Application | Namespace | Upstream chart | From `kubernetes/configs/` |
|---|---|---|---|
| `metallb` | metallb-system | `metallb` 0.16.1 | `configs/metallb/`: address pool and L2 advertisement |
| `csi-driver-nfs` | csi-driver-nfs | `csi-driver-nfs` 4.13.4 | `configs/csi-driver-nfs/`: StorageClass `nfs` |
| `argocd-ingress` | argocd | — | `configs/argocd-ingress/`: LoadBalancer Service for the Argo CD UI |
| `otelcol-agent` | otelcol | `opentelemetry-collector` 0.159.1 | `configs/otelcol/agent-values.yaml` |
| `otelcol-cluster` | otelcol | `opentelemetry-collector` 0.159.1 | `configs/otelcol/cluster-values.yaml` |
| `otel-demo` | otel-demo | `opentelemetry-demo` 0.41.0 | `configs/otel-demo/values.yaml`, `configs/otel-demo-lb/` |

All six were Synced and Healthy when this page was written.

```mermaid
flowchart LR
  subgraph git["GitHub · this repository · main"]
    root["kubernetes/bootstrap/root.yaml<br/>app of apps"]
    apps["kubernetes/apps/<br/>Application definitions"]
    cfg["kubernetes/configs/<br/>values, Services, MetalLB pool, StorageClass"]
  end

  subgraph charts["Upstream Helm charts"]
    h1["metallb 0.16.1"]
    h2["csi-driver-nfs 4.13.4"]
    h3["opentelemetry-collector 0.159.1"]
    h4["opentelemetry-demo 0.41.0"]
  end

  subgraph cluster["Talos cluster"]
    argo["Argo CD v3.6.6"]
    subgraph ns["Synced namespaces"]
      ns1["metallb-system"]
      ns2["csi-driver-nfs"]
      ns3["otelcol"]
      ns4["otel-demo"]
      ns5["argocd<br/>argocd-server-lb"]
    end
  end

  root -. "syncs" .-> apps
  apps --> argo
  cfg --> argo
  charts --> argo
  argo -- "automated sync" --> ns
```

Source: [diagrams/kubernetes-gitops.mmd](../diagrams/kubernetes-gitops.mmd)

## Load balancing: MetalLB

MetalLB runs in L2 mode: the speaker on one node answers ARP for each
LoadBalancer address, so the addresses behave like ordinary hosts on the lab
network.

| Setting | Value |
|---|---|
| Address pool | `homelab-pool`: 10.4.20.2 – 10.4.20.6, auto-assign |
| Advertisement | `homelab-l2` (L2) |

| Service | Namespace | Address | Ports | Published as |
|---|---|---|---|---|
| `argocd-server-lb` | argocd | 10.4.20.2 | 80, 443 → argocd-server 8080 | `argocd.rp.mwimpelberg.com` |
| `otel-demo-frontend-proxy-lb` | otel-demo | 10.4.20.3 | 80 → frontend-proxy 8080 | `otel-demo-app.rp.mwimpelberg.com` |

The cluster has no Ingress resources. TLS for both is handled by
Nginx Proxy Manager on the Pi (see [Edge services](edge-services.md)).

## Storage: csi-driver-nfs

| Setting | Value |
|---|---|
| Driver | csi-driver-nfs v4.13.4 (`nfs.csi.k8s.io`) |
| StorageClass | `nfs`, the cluster default |
| Server and share | `10.4.20.42:/volume1/kubernetes` |
| Reclaim policy | `Delete` |

Each PersistentVolume becomes its own `pvc-<uid>` directory in the share.
See [Storage](storage.md) for the NAS side.

## Workloads

| Namespace | What runs there |
|---|---|
| `kube-system` | CoreDNS (2 replicas), Flannel and kube-proxy (DaemonSets) |
| `argocd` | Argo CD: server, repo server, application controller, ApplicationSet controller, notifications, Dex, Redis |
| `metallb-system` | MetalLB controller, speaker and FRR-K8s (DaemonSets) |
| `csi-driver-nfs` | NFS CSI controller, plus a node plugin on every node |
| `otelcol` | OpenTelemetry Collector: `agent` DaemonSet on every node, `cluster` Deployment |
| `otel-demo` | The [OpenTelemetry Demo](https://opentelemetry.io/docs/demo/) shop: 28 Deployments, including its own Jaeger, Prometheus and Grafana |

The two collectors send the cluster's metrics, logs and traces to the
lab's Grafana stack; see [Observability](observability.md).
