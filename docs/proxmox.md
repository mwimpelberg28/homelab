# Proxmox

Three Proxmox VE 9 nodes form one cluster, `mattcluster`. They host the
Kubernetes nodes and the infrastructure VMs. VM disks live either on each
node's local ZFS mirror or on NFS shares on the Synology NAS.

## Cluster

| Setting | Value |
|---|---|
| Name | `mattcluster` |
| Nodes | 3 (pve0, pve1, pve2), quorate |
| Cluster network | the lab network, 10.4.20.0/24 (each node's own address) |
| Web UI | `https://<node>:8006`, published as `proxmox.rp.mwimpelberg.com` (pve0) |

```mermaid
flowchart TB
  subgraph cluster["Proxmox VE cluster 'mattcluster'"]
    direction LR
    subgraph pve0["pve0 · 10.4.20.157 · i7-4790 · 32 GB"]
      z0[("local-zfs<br/>ZFS mirror 2 × 6 TB HDD")]
      grafana["grafana VM"]
      nexus["nexus VM"]
    end
    subgraph pve1["pve1 · 10.4.20.217 · i7-9700T · 64 GB"]
      z1[("local-zfs<br/>ZFS mirror 2 × 1 TB SSD")]
      k1["k8s-c01-n01"]
      k2["k8s-c01-n02"]
      k3["k8s-c01-n03"]
    end
    subgraph pve2["pve2 · 10.4.20.25 · i5-2520M · 8 GB"]
      l2[("local<br/>512 GB SSD")]
    end
  end

  subgraph nas["Synology DS220j · 10.4.20.42 · NFS"]
    vms[("proxmox_disk")]
    bkp[("vm_backup")]
    iso[("isos")]
  end

  grafana --- z0
  k1 --- z1
  k2 --- z1
  k3 --- z1
  nexus -. "disk" .- vms
  cluster -. "backups" .-> bkp
  cluster -. "install media" .-> iso
```

Source: [diagrams/proxmox.mmd](../diagrams/proxmox.mmd)

## Nodes

| Node | Address | CPU | RAM | Boot / system disks | Proxmox VE | Kernel |
|---|---|---|---|---|---|---|
| pve0 | 10.4.20.157 | Intel Core i7-4790, 4 cores / 8 threads | 32 GB | 2 × 6 TB Seagate IronWolf HDD, ZFS mirror `rpool` | 9.2.30 | 7.0.12-1-pve |
| pve1 | 10.4.20.217 | Intel Core i7-9700T, 8 cores | 64 GB | Samsung 970 EVO 1 TB NVMe + Crucial BX500 1 TB SATA SSD, ZFS mirror `rpool` | 9.3.1 | 7.0.14-30-pve |
| pve2 | 10.4.20.25 | Intel Core i5-2520M, 2 cores / 4 threads | 8 GB | 512 GB SATA SSD | 9.2.28 | 7.0.12-1-pve |

All three boot in UEFI mode.

### Node networking

Each node has one Linux bridge, `vmbr0`, on its first NIC (`nic0`), with a
static address on the lab network and 10.4.20.1 as gateway. Every VM attaches
its virtio NIC to `vmbr0`, so VMs sit directly on the lab network next to the
hosts. The bridges are not VLAN-aware.

| Node | Bridge | Port | Address |
|---|---|---|---|
| pve0 | vmbr0 | nic0 | 10.4.20.157/24 |
| pve1 | vmbr0 | nic0 | 10.4.20.217/24 |
| pve2 | vmbr0 | nic0 | 10.4.20.25/24 |

## Storage

| Storage ID | Type | Backed by | Content | Nodes | Shared |
|---|---|---|---|---|---|
| `local` | Directory | `/var/lib/vz` on the system disk | ISO images, container templates, backups, imports | all | no |
| `local-zfs` | ZFS pool | `rpool/data` | VM disks, container volumes | pve0, pve1 | no |
| `proxmox_vms` | NFS | `10.4.20.42:/volume1/proxmox_disk` | VM disks | all | yes |
| `vm_backup` | NFS | `10.4.20.42:/volume1/vm_backup` | backups (vzdump), VM disks | all | yes |
| `isos` | NFS | `10.4.20.42:/volume1/isos` | ISO images | all | yes |

Sizes at the time of writing:

| Pool | Raw size | Used |
|---|---|---|
| pve0 `rpool` (2 × 6 TB mirror) | 5.4 TiB | 3.6 TiB |
| pve1 `rpool` (2 × 1 TB mirror) | 0.9 TiB | 0.05 TiB |
| NAS `/volume1` (all three NFS shares) | 14.4 TiB | 11.2 TiB |

The Kubernetes nodes and the grafana VM keep their disks on `local-zfs`;
nexus keeps its disk on the `proxmox_vms` NFS share.

## Virtual machines

| VMID | Name | Node | vCPU | RAM | Disk | Storage | Guest OS |
|---|---|---|---|---|---|---|---|
| 102 | k8s-c01-n01 | pve1 | 4 | 8 GB | 128 GB | local-zfs | Talos Linux v1.14.6 (control plane) |
| 105 | k8s-c01-n02 | pve1 | 4 | 16 GB | 128 GB | local-zfs | Talos Linux v1.14.6 (worker) |
| 104 | k8s-c01-n03 | pve1 | 4 | 16 GB | 128 GB | local-zfs | Talos Linux v1.14.6 (worker) |
| 108 | grafana | pve0 | 4 | 8 GB | 256 GB | local-zfs | Ubuntu 26.04.1 LTS |
| 100 | nexus | pve0 | 4 | 8 GB | 60 GB | proxmox_vms (NFS) | Linux (utility VM) |

Common settings: SeaBIOS, default machine type, one SCSI disk (`scsi0`), one
virtio NIC on `vmbr0`. The Kubernetes nodes boot from the Talos ISO
(`isos:iso/talos.iso`) and keep it attached as `ide2`.

Details on what runs inside these VMs:
[Kubernetes](kubernetes.md) for the k8s-c01 nodes,
[Observability](observability.md) for grafana and nexus.

## Backups

Backups use Proxmox's built-in `vzdump` and are written to the `vm_backup`
NFS storage on the NAS (`/volume1/vm_backup/dump`). The NFS storages are set
to `keep-all`, so Proxmox does not prune old backups on its own.
