# Network

Everything in the lab sits on one flat network, `10.4.20.0/24`, behind a
UniFi Dream Machine Pro. This page covers the network gear, how hosts are
cabled, the IP plan and how names resolve.

## Network gear

| Device | Model | Address | Role |
|---|---|---|---|
| Dream Machine Pro | UniFi UDM Pro | 10.4.20.1 | Gateway, firewall, DHCP, UniFi Network controller |
| Office switch | UniFi USW Flex Mini | 10.4.20.52 | 5-port switch in the office |
| Access point | UniFi U6 LR | 10.4.20.243 | Wi-Fi 6 |

The UDM Pro runs intrusion prevention (IPS mode) and serves the UniFi
Network UI, which is published as `unifi.rp.mwimpelberg.com` through the
reverse proxy (see [Edge services](edge-services.md)).

## Physical layout

The switch and access point uplinks run at 1 GbE. Each Proxmox node has a single bridge `vmbr0`
on one NIC, so its VMs share that switch port.

```mermaid
flowchart LR
  wan(("Internet")) -- "port 9 · WAN" --- udm

  subgraph udm["UniFi Dream Machine Pro · 10.4.20.1"]
    direction TB
    p1["port 1"]
    p3["port 3"]
    p5["port 5"]
    p6["port 6"]
    p7["port 7"]
    p8["port 8"]
  end

  p1 --- pi["Raspberry Pi 4<br/>10.4.20.146"]
  p3 --- pve1["pve1 · 10.4.20.217<br/>VMs: k8s-c01-n01, n02, n03"]
  p5 --- pve0["pve0 · 10.4.20.157<br/>VMs: grafana, nexus"]
  p6 --- nas[("Synology DS220j<br/>10.4.20.42")]
  p7 --- sw["USW Flex Mini<br/>10.4.20.52"]
  p8 --- ap["U6 LR access point<br/>10.4.20.243"]
  sw -- "port 2" --- pve2["pve2 · 10.4.20.25"]
```

Source: [diagrams/network-physical.mmd](../diagrams/network-physical.mmd)

## Lab network settings

| Setting | Value |
|---|---|
| Subnet | 10.4.20.0/24 |
| Gateway | 10.4.20.1 (UDM Pro) |
| VLAN | none (untagged default network) |
| DHCP server | UDM Pro |
| DHCP range | 10.4.20.6 – 10.4.20.254 |
| DNS servers handed out by DHCP | 8.8.8.8, 8.8.4.4 |
| Domain handed out by DHCP | `home.mwimpelberg.com` |
| Wi-Fi | one SSID on the U6 LR bridges wireless clients onto this network |

## IP plan

| Address | Host | How it gets the address |
|---|---|---|
| 10.4.20.1 | UDM Pro | gateway |
| 10.4.20.2 | Argo CD server (Kubernetes LoadBalancer) | MetalLB |
| 10.4.20.3 | OpenTelemetry Demo frontend (Kubernetes LoadBalancer) | MetalLB |
| 10.4.20.2 – 10.4.20.6 | MetalLB address pool | MetalLB, L2 mode |
| 10.4.20.25 | pve2 | static, on the host |
| 10.4.20.42 | Synology DS220j | DHCP reservation |
| 10.4.20.52 | USW Flex Mini | — |
| 10.4.20.82 | k8s-c01-n02 (worker) | DHCP |
| 10.4.20.138 | nexus (utility VM) | — |
| 10.4.20.146 | Raspberry Pi | DHCP reservation |
| 10.4.20.147 | grafana (VM) | — |
| 10.4.20.157 | pve0 | static, on the host |
| 10.4.20.211 | k8s-c01-n03 (worker) | DHCP |
| 10.4.20.217 | pve1 | static, on the host |
| 10.4.20.241 | k8s-c01-n01 (control plane) | DHCP |
| 10.4.20.243 | U6 LR access point | — |

## DNS and name resolution

Three pieces work together:

| Zone | Served by | Holds |
|---|---|---|
| `rp.mwimpelberg.com` and `*.rp.mwimpelberg.com` | Cloudflare (public DNS) | `rp` → A `10.4.20.146`; `*.rp` → CNAME `rp.mwimpelberg.com` |
| `home.mwimpelberg.com` | BIND 9 on the Pi, port 53 | internal host names; queries allowed from 10.4.20.0/24 only |
| everything else | Google DNS 8.8.8.8 / 8.8.4.4 | handed out by DHCP; BIND 9 also forwards to them |

The `*.rp` records are what make the reverse proxy work. Because the
wildcard lives in public DNS, every device resolves
`grafana.rp.mwimpelberg.com` the same way, whatever resolver it uses, and
always gets the Pi's private address. Nothing needs a local DNS override, and
the names only work from inside the lab because the address is private.

```mermaid
sequenceDiagram
  participant B as Browser (lab network)
  participant R as Any DNS resolver
  participant CF as Cloudflare DNS
  participant NPM as Nginx Proxy Manager<br/>10.4.20.146:443
  participant S as Service

  B->>R: grafana.rp.mwimpelberg.com?
  R->>CF: grafana.rp.mwimpelberg.com?
  CF-->>R: CNAME rp.mwimpelberg.com → A 10.4.20.146
  R-->>B: 10.4.20.146
  B->>NPM: HTTPS, SNI grafana.rp.mwimpelberg.com
  NPM->>S: HTTP to 10.4.20.147:3000
  S-->>NPM: response
  NPM-->>B: response over HTTPS
```

Source: [diagrams/name-resolution.mmd](../diagrams/name-resolution.mmd)

The full list of proxied services is on the [Edge services](edge-services.md)
page.
