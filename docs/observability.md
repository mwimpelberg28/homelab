# Observability

One VM, `grafana`, runs a self-hosted Grafana LGTM stack: Loki for logs,
Grafana for dashboards, Tempo for traces and Mimir for metrics. OpenTelemetry
Collectors and Grafana Alloy agents across the lab send everything to it, so
metrics, logs and traces from Kubernetes, the Pi, the NAS and the Proxmox
nodes end up in one place.

## Data flow

```mermaid
flowchart LR
  subgraph k8s["Talos Kubernetes"]
    demo["OpenTelemetry Demo<br/>services"]
    agent["otelcol-agent<br/>DaemonSet"]
    cluster["otelcol-cluster<br/>Deployment"]
  end

  subgraph pi["Raspberry Pi"]
    alloy["Grafana Alloy"]
    pico["OpenTelemetry Collector"]
  end

  subgraph nexus["nexus VM"]
    nco["OpenTelemetry Collector hub"]
    speed["speedtest exporter"]
  end

  nas["Synology NAS<br/>SNMP"]
  smart["SMART exporters<br/>pve0 · pve1 :9633"]

  subgraph grafana["grafana VM · 10.4.20.147"]
    mimir["Mimir<br/>metrics :9009"]
    loki["Loki<br/>logs :3100"]
    tempo["Tempo<br/>traces :4317"]
    graf["Grafana :3000"]
  end

  demo -- "OTLP" --> agent
  agent -- "remote write" --> mimir
  agent -- "OTLP logs" --> loki
  agent -- "OTLP traces" --> tempo
  cluster -- "remote write" --> mimir
  cluster -- "OTLP logs" --> loki

  alloy -- "remote write" --> mimir
  alloy -- "logs" --> loki
  nas -. "SNMP poll" .- pico
  pico -- "remote write" --> mimir

  speed -. "scrape" .- nco
  smart -. "scrape" .- nco
  nco -- "remote write" --> mimir
  nco -- "OTLP logs" --> loki

  mimir --> graf
  loki --> graf
  tempo --> graf
```

Source: [diagrams/observability.mmd](../diagrams/observability.mmd)

## The grafana VM

| Setting | Value |
|---|---|
| VM | 108 on pve0, 4 vCPU, 8 GB RAM, 256 GB disk on local ZFS |
| OS | Ubuntu 26.04.1 LTS |
| Address | 10.4.20.147 |
| How it runs | packages and binaries run as systemd services, no containers |
| Web UI | `grafana.rp.mwimpelberg.com`, through Nginx Proxy Manager |

| Component | Version | Listens on | Storage | Retention |
|---|---|---|---|---|
| Grafana | 13.3.2 | 3000 | settings in a local PostgreSQL 18 database | — |
| Mimir | — | 9009 HTTP, 9095 gRPC | filesystem, `/var/lib/mimir` (blocks, TSDB, rules, alertmanager) | 30 days |
| Loki | 3.7.11 | 3100 HTTP, 9096 gRPC | filesystem, `/var/lib/loki` | 30 days |
| Tempo | 3.1.1 | 3200 HTTP, 4317 OTLP gRPC, 4318 OTLP HTTP | local, `/var/lib/tempo` | 30 days |

Each backend runs as a single instance. Loki and Mimir use replication
factor 1, and Mimir runs with multi-tenancy off.

### Grafana data sources

Data sources are provisioned from
`/etc/grafana/provisioning/datasources/datasources.yaml`, so they are
defined in a file rather than clicked together in the UI.

| Name | Type | URL | Notes |
|---|---|---|---|
| prometheus | Prometheus | `http://localhost:9009/prometheus` (Mimir) | default data source |
| loki | Loki | `http://localhost:3100` | |
| tempo | Tempo | `http://localhost:3200` | traces link to logs in `loki`; service map from `prometheus` |

SMTP is configured, so Grafana can send e-mail.

### Agents on the VM itself

- **Promtail** tails `/var/log/*.log` into the local Loki.
- **Grafana Alloy** ships the VM's own node metrics and journal to a Grafana
  Cloud stack.

## Sources

### Kubernetes

Two OpenTelemetry Collectors are deployed by Argo CD (see
[Kubernetes](kubernetes.md)), both on the `opentelemetry-collector` Helm
chart 0.159.1, image `otel/opentelemetry-collector-contrib` 0.154.0.

| Collector | Runs as | Receives | Sends |
|---|---|---|---|
| `otelcol-agent` | DaemonSet, one per node | OTLP from applications; container logs (`filelog`); node metrics (`hostmetrics`); pod and container metrics (`kubeletstats`) | metrics → Mimir; logs → Loki (OTLP); traces → Tempo (OTLP) |
| `otelcol-cluster` | Deployment, one replica | cluster-level metrics (`k8s_cluster`); Kubernetes events and objects (`k8sobjects`) | metrics → Mimir; logs → Loki (OTLP) |

The agent enriches every signal with Kubernetes metadata (`k8sattributes`)
and the node name before sending it.

The OpenTelemetry Demo's services send OTLP to the agent's Service
(`otelcol-agent-opentelemetry-collector.otelcol.svc.cluster.local`); the
demo's own collector is turned off. The agent sends the demo's traces and
metrics to the lab stack and also to the demo's bundled Jaeger and
Prometheus, which the demo's bundled Grafana reads.

### Raspberry Pi

| Agent | Collects | Sends |
|---|---|---|
| Grafana Alloy | Pi node metrics (built-in node exporter), systemd journal, log files | metrics → Mimir (`/api/v1/push`); logs → Loki (`/loki/api/v1/push`) |
| OpenTelemetry Collector (contrib) | the Synology NAS over SNMP (`udp://10.4.20.42:161`) | metrics → Mimir (`/api/v1/push`) |

### nexus (utility VM)

`nexus` (10.4.20.138) runs an OpenTelemetry Collector (contrib) as a systemd
service. It acts as a small hub for sources that have no agent of their own.

| Receiver | Collects | Interval |
|---|---|---|
| `hostmetrics` | nexus's own CPU, memory, disk, filesystem, network, load, paging and processes | 15 s |
| `journald` | nexus's systemd journal (priority info and above) | — |
| `otlp` | anything sent to 10.4.20.138:4317 (gRPC) or :4318 (HTTP) | — |
| `prometheus/speedtest` | internet speed test exporter on nexus (`localhost:9798`) | 5 min |
| `prometheus/smart` | disk SMART health from the exporters on pve0 and pve1 (`:9633`) | 1 min |

Metrics go to Mimir by remote write; logs go to Loki over OTLP HTTP
(`http://10.4.20.147:3100/otlp`).
