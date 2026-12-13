# Storage

A Synology DS220j is the lab's shared storage. It serves NFS to the Proxmox
cluster (VM disks, backups, install media) and to Kubernetes (persistent
volumes).

## The NAS

| Setting | Value |
|---|---|
| Model | Synology DS220j |
| CPU / RAM | Realtek RTD1296 (ARM64) / 512 MB |
| DSM | 7.4.1 (build 90080) |
| Address | 10.4.20.42, DHCP reservation, UDM Pro port 6 |
| Web UI | DSM on port 5000, published as `nas.rp.mwimpelberg.com` |
| Disks | 2 × Seagate IronWolf Pro 16 TB (ST16000NE000) |
| Data volume | `/volume1`, ext4, 15 TB usable |
| File services | NFS, SMB |
| Monitoring | SNMP, polled by the OpenTelemetry Collector on the Pi (see [Observability](observability.md)) |

## Disk layout

Both disks are split into matching partitions, and every partition pair is a
Linux software RAID 1 mirror. The two data mirrors are joined with LVM into
one volume group, `vg1000`, which holds `/volume1`. Either disk can fail
without losing data.

```mermaid
flowchart LR
  sda["sda · 16 TB<br/>IronWolf Pro"]
  sdb["sdb · 16 TB<br/>IronWolf Pro"]

  subgraph raid["RAID 1 mirrors, one partition from each disk"]
    md0["md0 · 2.4 GB · DSM system<br/>sda1 + sdb1"]
    md1["md1 · 2 GB · swap<br/>sda2 + sdb2"]
    md2["md2 · 5.5 TiB · data<br/>sda5 + sdb5"]
    md3["md3 · 9.1 TiB · data<br/>sda6 + sdb6"]
  end

  sda --> raid
  sdb --> raid

  md2 --> vg["LVM vg1000"]
  md3 --> vg
  vg --> vol[("/volume1 · ext4 · 15 TB")]
```

Source: [diagrams/nas-disk-layout.mmd](../diagrams/nas-disk-layout.mmd)

| Array | Members | Size | Holds | State |
|---|---|---|---|---|
| md0 | sda1, sdb1 | 2.4 GB | DSM operating system | both members active |
| md1 | sda2, sdb2 | 2 GB | swap | both members active |
| md2 | sda5, sdb5 | 5.5 TiB | data (part of vg1000) | both members active |
| md3 | sda6, sdb6 | 9.1 TiB | data (part of vg1000) | both members active |

`/volume1` was 78% full (12 TB used, 3.3 TB free) when this page was written.

## Shares used by the lab

| Share | Path | Used by | Mounted as | Encrypted |
|---|---|---|---|---|
| `kubernetes` | `/volume1/kubernetes` | Kubernetes, through csi-driver-nfs | StorageClass `nfs` (one directory per volume, `pvc-<uid>`) | no |
| `proxmox_disk` | `/volume1/proxmox_disk` | Proxmox, all nodes | storage `proxmox_vms` (VM disks) | yes |
| `vm_backup` | `/volume1/vm_backup` | Proxmox, all nodes | storage `vm_backup` (vzdump backups) | no |
| `isos` | `/volume1/isos` | Proxmox, all nodes | storage `isos` (ISO images) | no |

Encrypted shares use Synology's shared-folder encryption. An encrypted share
is only available to NFS clients while it is unlocked (mounted) in DSM, by
hand or through DSM's key manager at boot.

All clients mount with default NFS options; no version is forced.

```mermaid
flowchart LR
  subgraph nas["Synology DS220j · 10.4.20.42"]
    k8sshare[("kubernetes")]
    disk[("proxmox_disk")]
    bkp[("vm_backup")]
    iso[("isos")]
  end

  subgraph pve["Proxmox cluster · pve0 · pve1 · pve2"]
    s1["storage proxmox_vms"]
    s2["storage vm_backup"]
    s3["storage isos"]
  end

  subgraph k8s["Talos Kubernetes"]
    sc["StorageClass nfs<br/>csi-driver-nfs"]
  end

  s1 -- NFS --> disk
  s2 -- NFS --> bkp
  s3 -- NFS --> iso
  sc -- NFS --> k8sshare
```

Source: [diagrams/nas-shares.mmd](../diagrams/nas-shares.mmd)
