# Roadmap: the whole lab as code

Today this repository describes the lab. The goal is for it to also *build*
the lab: every piece that can be expressed as code lives here, is changed
through pull requests, and can be rebuilt from this repository plus a small
set of secrets kept outside Git.

It also replaces [mwimpelberg28/homelab](https://github.com/mwimpelberg28/homelab),
which today holds the Argo CD Applications for the Kubernetes cluster. That
repository will be archived once everything has moved here.

## Tools

| Layer | Tool |
|---|---|
| Proxmox VMs | [OpenTofu](https://opentofu.org/) with the `bpg/proxmox` provider |
| Kubernetes nodes | [Talos Linux](https://www.talos.dev/) machine configs and `talosctl` |
| Kubernetes workloads | [Argo CD](https://argo-cd.readthedocs.io/), GitOps from this repository |
| Hosts outside Kubernetes (the Pi, the grafana VM) | [Ansible](https://docs.ansible.com/) |
| Reverse proxy | [Traefik](https://doc.traefik.io/traefik/), configured from files |

## Principles

- **No secrets in Git**, not even encrypted. Code refers to secrets by name;
  values come from Vaultwarden through the Bitwarden CLI when a playbook or
  plan runs. What the Pi needs to rebuild itself (Vaultwarden runs on the Pi)
  has a break-glass copy stored elsewhere.
- **Every change is a pull request.** The docs change in the same pull
  request as the code they describe.
- **Import before change.** Existing systems are brought under code as they
  are: an OpenTofu plan or Ansible check run against the live lab must show
  no changes before anything new is added.
- **Pinned versions.** Charts, images and tools are pinned, and upgraded on
  purpose.

## Milestones

### 1. GitOps moves here

- [x] Argo CD Applications and their configuration under `kubernetes/`
- [x] A root "app of apps", so the Applications themselves are synced from Git
- [x] Argo CD installed at a pinned version from `kubernetes/bootstrap/`
- [x] This repository is public, so Argo CD reads it with no credential
- [ ] Cutover: every Application points here; the [Kubernetes](docs/kubernetes.md) page is updated

### 2. Talos as code

- [ ] Machine config patches for the control plane and workers in `talos/`
- [ ] A script to generate and apply configs; cluster secrets stay outside Git
- [ ] Runbook: rebuild a Kubernetes node

### 3. Edge services as code

- [ ] Compose files for all four containers on the Pi, including Vaultwarden and Portainer
- [ ] BIND 9 configuration and zone file
- [ ] Backup and clone scripts
- [ ] Ansible playbook that builds the Pi from a fresh OS install
- [ ] [Rebuild the Pi](runbooks/rebuild-pi.md) runbook updated to use the playbook

### 4. Traefik replaces Nginx Proxy Manager

- [ ] Traefik configuration in Git: one route per service, wildcard certificate
      for `*.rp.mwimpelberg.com` through Cloudflare DNS-01
- [ ] Run next to Nginx Proxy Manager on other ports and test every route
- [ ] Cut port 443 over to Traefik, then retire Nginx Proxy Manager
- [ ] [Edge services](docs/edge-services.md) page and the
      [TLS runbook](runbooks/renew-tls-certificate.md) updated

### 5. Observability as code

- [ ] Ansible role for the grafana VM: Grafana, Loki, Mimir, Tempo and their configuration
- [ ] Grafana data sources and dashboards as files
- [ ] OpenTelemetry Collector and Alloy configurations for the Pi and nexus

### 6. Proxmox VMs in OpenTofu

- [ ] The cluster's VMs described in `tofu/proxmox/`
- [ ] Existing VMs imported; `tofu plan` shows no changes

### 7. Retire the old repository

- [ ] Nothing in the lab reads from mwimpelberg28/homelab
- [ ] Its README points here; it is renamed `homelab-legacy` and archived,
      keeping its history (the [Evolution](docs/evolution.md) page links to it)
- [ ] This repository takes the name `homelab`; Argo CD's repository URLs
      and the links to the old repository follow

## Out of scope

Cloudflare DNS records, the UniFi network and the Synology NAS stay managed
in their own web interfaces and are documented in [docs/](docs/).
