# Home lab architecture

A three-node Proxmox cluster running a Talos Kubernetes cluster managed by
Argo CD, a self-hosted Grafana LGTM observability stack fed by OpenTelemetry,
and a Raspberry Pi edge node that serves every web UI over HTTPS with a single
Let's Encrypt wildcard certificate.

Every value in this repository was collected from the running systems in
December 2026, not written from memory.

## At a glance

| Area | What runs |
|---|---|
| Virtualization | Proxmox VE 9, 3-node cluster `mattcluster` |
| Kubernetes | Talos Linux v1.14.6, Kubernetes v1.37.1, 1 control plane + 2 workers, Flannel CNI |
| GitOps | Argo CD v3.6.6, syncing [`kubernetes/`](kubernetes/) in this repository (app of apps) |
| Load balancing | MetalLB v0.16.1 in L2 mode, pool 10.4.20.2–10.4.20.6 |
| Storage | Synology DS220j, 2 × 16 TB RAID 1, NFS for Proxmox and Kubernetes (csi-driver-nfs v4.13.4) |
| Observability | Grafana 13, Loki 3.7, Mimir, Tempo 3.1, fed by OpenTelemetry Collector and Grafana Alloy |
| Edge services | Raspberry Pi 4: Nginx Proxy Manager, BIND 9, Vaultwarden, Portainer (Docker) |
| TLS | Let's Encrypt wildcard `*.rp.mwimpelberg.com`, DNS-01 challenge through Cloudflare |
| Network | UniFi Dream Machine Pro, one lab network 10.4.20.0/24 |

## Architecture

```mermaid
flowchart LR
  user(["Browser"])
  cf["Cloudflare DNS<br/>*.rp.mwimpelberg.com → 10.4.20.146"]
  github["GitHub<br/>this repository"]

  subgraph lan["Lab network 10.4.20.0/24 · gateway UniFi Dream Machine Pro 10.4.20.1"]
    subgraph pi["Raspberry Pi 4 · 10.4.20.146 · Docker"]
      npm["Nginx Proxy Manager<br/>TLS for *.rp.mwimpelberg.com"]
      apps["Vaultwarden<br/>Portainer"]
      bind["BIND 9<br/>home.mwimpelberg.com"]
    end

    subgraph pve["Proxmox VE cluster · pve0 · pve1 · pve2"]
      subgraph k8s["Talos Kubernetes · 3 VMs on pve1"]
        nodes["k8s-c01-n01 control plane<br/>k8s-c01-n02, n03 workers<br/>Argo CD · OTel Collectors"]
        lb["MetalLB L2<br/>Argo CD 10.4.20.2<br/>OTel Demo 10.4.20.3"]
      end
      grafana["grafana VM · pve0 · 10.4.20.147<br/>Grafana · Loki · Mimir · Tempo"]
      nexus["nexus VM · pve0 · 10.4.20.138<br/>OTel Collector hub"]
    end

    nas[("Synology DS220j · 10.4.20.42<br/>2 × 16 TB RAID 1")]
  end

  user -- "1 · DNS lookup" --> cf
  user -- "2 · HTTPS" --> npm
  npm --> apps
  npm --> lb
  npm --> grafana
  npm --> nas

  nodes -- "GitOps pull" --> github
  pve -. "NFS: VM disks, volumes" .-> nas

  nodes -. "OTLP" .-> grafana
  nexus -. "metrics, logs" .-> grafana
  pi -. "metrics, logs" .-> grafana
```

Source: [diagrams/architecture.mmd](diagrams/architecture.mmd)

### How a request reaches a service

1. A browser looks up `grafana.rp.mwimpelberg.com`. Cloudflare holds a
   wildcard CNAME `*.rp` → `rp.mwimpelberg.com`, and an A record
   `rp` → `10.4.20.146`. The name resolves from anywhere, but the address is
   private, so the services can only be reached from inside the lab.
2. Nginx Proxy Manager on the Pi terminates TLS with the wildcard certificate
   and forwards the request to the service on the lab network.
3. The certificate renews through a DNS-01 challenge against Cloudflare, so no
   port needs to be open to the internet for it.

## Hardware

| Host | Role | CPU | RAM | Disks |
|---|---|---|---|---|
| UniFi Dream Machine Pro | Gateway, firewall, DHCP | — | — | — |
| UniFi USW Flex Mini | Switch | — | — | — |
| UniFi U6 LR | Wi-Fi access point | — | — | — |
| pve0 | Proxmox node | Intel Core i7-4790 (4C/8T) | 32 GB | 2 × 6 TB Seagate IronWolf, ZFS mirror |
| pve1 | Proxmox node | Intel Core i7-9700T (8C/8T) | 64 GB | 1 TB NVMe + 1 TB SATA SSD, ZFS mirror |
| pve2 | Proxmox node | Intel Core i5-2520M (2C/4T) | 8 GB | 512 GB SSD |
| Synology DS220j | NAS | Realtek RTD1296 | 512 MB | 2 × 16 TB Seagate IronWolf Pro, RAID 1 |
| Raspberry Pi 4 Model B | Edge services | Broadcom BCM2711 | 4 GB | 128 GB microSD, plus a daily clone to a second card |

## Virtual machines

| VM | Node | vCPU | RAM | Disk | Purpose |
|---|---|---|---|---|---|
| k8s-c01-n01 | pve1 | 4 | 8 GB | 128 GB, local ZFS | Kubernetes control plane |
| k8s-c01-n02 | pve1 | 4 | 16 GB | 128 GB, local ZFS | Kubernetes worker |
| k8s-c01-n03 | pve1 | 4 | 16 GB | 128 GB, local ZFS | Kubernetes worker |
| grafana | pve0 | 4 | 8 GB | 256 GB, local ZFS | Grafana, Loki, Mimir, Tempo |
| nexus | pve0 | 4 | 8 GB | 60 GB, NFS | Utility VM: OpenTelemetry Collector hub, speedtest exporter |

## Services

| Service | Runs on | Deployed as | Address |
|---|---|---|---|
| Proxmox VE web UI | pve0 | Proxmox | `proxmox.rp.mwimpelberg.com` |
| Synology DSM | NAS | DSM | `nas.rp.mwimpelberg.com` |
| UniFi Network | UDM Pro | UniFi OS | `unifi.rp.mwimpelberg.com` |
| Argo CD | Kubernetes | Argo CD, MetalLB VIP 10.4.20.2 | `argocd.rp.mwimpelberg.com` |
| Grafana | grafana VM | systemd | `grafana.rp.mwimpelberg.com` |
| Vaultwarden | Pi | Docker | `vaultwarden.rp.mwimpelberg.com` |
| Portainer | Pi | Docker | `portainer.rp.mwimpelberg.com` |
| Nginx Proxy Manager | Pi | Docker Compose | admin UI on port 81 |
| BIND 9 | Pi | Docker Compose | `home.mwimpelberg.com` zone, port 53 |
| OpenTelemetry Demo | Kubernetes | Argo CD, Helm chart 0.41.0, MetalLB VIP 10.4.20.3 | `otel-demo-app.rp.mwimpelberg.com` |

## Documentation

| Page | Covers |
|---|---|
| [Network](docs/network.md) | UniFi gear, IP plan, DNS and name resolution |
| [Proxmox](docs/proxmox.md) | Cluster, nodes, ZFS and NFS storage, VMs |
| [Storage](docs/storage.md) | Synology NAS, RAID, NFS shares |
| [Kubernetes](docs/kubernetes.md) | Talos, Argo CD, MetalLB, NFS CSI, workloads |
| [Edge services](docs/edge-services.md) | The Pi: Nginx Proxy Manager, TLS, BIND 9, Vaultwarden, Portainer |
| [Observability](docs/observability.md) | The LGTM stack and every collector that feeds it |
| [Design decisions](docs/design-decisions.md) | Why the lab is built this way, and what each choice costs |
| [Evolution](docs/evolution.md) | How the lab got here, from kubeadm to Talos |

### Runbooks

| Runbook | When to use it |
|---|---|
| [Rebuild the Pi](runbooks/rebuild-pi.md) | The Pi or its SD card has failed |
| [Renew the TLS certificate](runbooks/renew-tls-certificate.md) | The wildcard certificate is close to expiry or failed to renew |
| [Restore Vaultwarden](runbooks/restore-vaultwarden.md) | The vault data is lost or damaged |

### Code

| Directory | What it does |
|---|---|
| [kubernetes/](kubernetes/) | Argo CD Applications, their configuration, and the cluster bootstrap |

## Roadmap

The next step is to make this repository build the lab, not just describe
it: OpenTofu for the Proxmox VMs, Talos configs, Argo CD for Kubernetes,
Ansible for the other hosts, and Traefik as a reverse proxy configured from
files. See [ROADMAP.md](ROADMAP.md).

## Conventions

- IP addresses are the real private addresses on the lab network.
- No secrets are stored here. Where a step needs one, the runbook names the
  file or setting that holds it.
- Diagrams are [Mermaid](https://mermaid.js.org/), so GitHub renders them in
  place. Each one also lives in [diagrams/](diagrams/).
