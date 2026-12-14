# kubernetes/

GitOps for the Talos cluster. Argo CD syncs this directory; how the cluster
itself is put together is described on the [Kubernetes](../docs/kubernetes.md)
page.

```text
kubernetes/
├── bootstrap/
│   ├── bootstrap.sh             a fresh cluster to all apps running, in phases
│   ├── install-argocd.sh        Argo CD at a pinned version (v3.6.6)
│   ├── add-repo-credential.sh   read-only deploy key for this repo, from Vaultwarden
│   └── root.yaml                the app of apps
├── apps/                        one Argo CD Application per file, synced by root
│   ├── argocd-ingress.yaml
│   ├── csi-driver-nfs.yaml
│   ├── metallb.yaml
│   ├── otel-demo.yaml
│   ├── otelcol-agent.yaml
│   └── otelcol-cluster.yaml
└── configs/                     what the Applications deploy, besides upstream charts
    ├── argocd-ingress/          LoadBalancer Service for the Argo CD UI
    ├── csi-driver-nfs/          StorageClass `nfs` on the NAS
    ├── metallb/                 address pool and L2 advertisement
    ├── otel-demo/               Helm values for the OpenTelemetry Demo
    ├── otel-demo-lb/            LoadBalancer Service for the demo's frontend proxy
    └── otelcol/                 Helm values for the agent and cluster collectors
```

## How it fits together

`root` is an Application whose source is `kubernetes/apps/`. Every file there
is itself an Application, usually with two sources: an upstream Helm chart at
a pinned version, and a path or values file from `kubernetes/configs/`.
All of them track `main` with automated sync and self-heal, so a merged pull
request is a deployment.

| Application | Namespace | Upstream chart | From `configs/` |
|---|---|---|---|
| `metallb` | metallb-system | `metallb` 0.16.1 | `metallb/` |
| `csi-driver-nfs` | csi-driver-nfs | `csi-driver-nfs` 4.13.4 | `csi-driver-nfs/` |
| `argocd-ingress` | argocd | none | `argocd-ingress/` |
| `otelcol-agent` | otelcol | `opentelemetry-collector` 0.159.1 | `otelcol/agent-values.yaml` |
| `otelcol-cluster` | otelcol | `opentelemetry-collector` 0.159.1 | `otelcol/cluster-values.yaml` |
| `otel-demo` | otel-demo | `opentelemetry-demo` 0.41.0 | `otel-demo/values.yaml`, `otel-demo-lb/` |

Namespaces that run host-level agents or drivers (MetalLB, the NFS driver,
the collectors) are created by Argo CD with the label
`pod-security.kubernetes.io/enforce: privileged`, because Talos enforces the
`baseline` Pod Security Standard by default.

## Change something

1. Edit the values or manifests under `configs/` (or bump a chart's
   `targetRevision` in `apps/`) on a branch.
2. Preview against the live cluster, read-only:
   `kubectl diff -f kubernetes/apps/` for Application changes.
3. Open a pull request. Merging it deploys it.

Add an app by adding a file to `apps/` (and its config to `configs/`).
Remove one by deleting its file **and** running `argocd app delete <name>`:
`root` does not prune, so a deleted file alone changes nothing.

## Bootstrap a new cluster

On a fresh Talos cluster, with `kubectl` pointed at it:

```bash
export BW_SESSION="$(bw unlock --raw)"   # for the repository credential
bash kubernetes/bootstrap/bootstrap.sh
```

[`bootstrap.sh`](bootstrap/bootstrap.sh) installs Argo CD, adds the
repository credential, then applies the Applications in three phases and
waits for each to be Synced and Healthy: infrastructure (MetalLB, the NFS
driver, the Argo CD Service), the collectors, then the demo. The cluster has
a single etcd member, which falls behind when every chart syncs at once, and
the later phases need MetalLB and the `nfs` StorageClass anyway. Last, it
applies `root.yaml`, which adopts the Applications from then on.

## Repository credential

Argo CD reads this repository over SSH with a read-only GitHub deploy key.
The private key lives in Vaultwarden, as a secure note, and reaches the
cluster only as the Secret `repo-homelab-architecture` in the `argocd`
namespace. Argo CD ships with GitHub's host keys, so nothing else is needed.

To create or rotate the key:

```bash
d="$(mktemp -d)"
ssh-keygen -t ed25519 -N '' -C argocd-homelab-architecture -f "$d/key"
cat "$d/key.pub"   # add as a deploy key in the repository settings, read-only
# save the contents of "$d/key" in Vaultwarden as the secure note
# "argocd homelab-architecture deploy key", then:
shred -u "$d/key" && rm -r "$d"
bash kubernetes/bootstrap/add-repo-credential.sh
```
