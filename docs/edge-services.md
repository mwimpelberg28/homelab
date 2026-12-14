# Edge services

A Raspberry Pi 4 runs the services every other part of the lab leans on: the
reverse proxy that puts HTTPS in front of every web UI, the internal DNS
zone, the password manager and the Docker UI. Everything runs in Docker.

## The Pi

| Setting | Value |
|---|---|
| Hardware | Raspberry Pi 4 Model B, 4 GB RAM |
| OS | Debian 12 (bookworm), kernel 6.6 (`rpt-rpi-v8`), arm64 |
| Address | 10.4.20.146, DHCP reservation, UDM Pro port 1 |
| Boot disk | 128 GB microSD: `/boot/firmware` (vfat) and `/` (ext4) |
| Clone disk | second 128 GB SD card in a USB reader, refreshed daily (see below) |
| Container runtime | Docker 20.10, Docker Compose v2.40 |

```mermaid
flowchart LR
  browser(["Browser"])

  subgraph pi["Raspberry Pi 4 · 10.4.20.146"]
    npm["Nginx Proxy Manager<br/>:443 HTTPS · :81 admin"]
    vw["Vaultwarden<br/>:80"]
    portainer["Portainer<br/>:9000"]
    bind["BIND 9<br/>:53 TCP/UDP"]
    sock[["/var/run/docker.sock"]]
    vwdata[("/vw-data")]
    npmdata[("~/docker/nginxrp/nginx<br/>data · letsencrypt")]
  end

  lan["Other lab services<br/>Proxmox · DSM · UniFi · Grafana · Argo CD · OTel Demo"]
  cf["Cloudflare API<br/>DNS-01 challenge"]
  le["Let's Encrypt"]

  browser -- "HTTPS *.rp.mwimpelberg.com" --> npm
  npm --> vw
  npm --> portainer
  npm --> lan
  npm -. "renewal" .-> le
  npm -. "TXT record" .-> cf
  vw --- vwdata
  npm --- npmdata
  portainer --- sock
```

Source: [diagrams/edge-services.mmd](../diagrams/edge-services.mmd)

## Containers

| Container | Image | Started by | Host ports | Data | Restart |
|---|---|---|---|---|---|
| `nginxproxymanager` | `jc21/nginx-proxy-manager:latest` | Compose project `nginxrp` in `~/docker/nginxrp` | 443, 81 | `./nginx/data` → `/data`, `./nginx/letsencrypt` → `/etc/letsencrypt` | unless-stopped |
| `bind9-dns` | `ubuntu/bind9:latest` | Compose project `bind9` in `~/docker/bind9` | 53/tcp, 53/udp | `./config` → `/etc/bind`, `./cache` → `/var/cache/bind`, `./records` → `/var/lib/bind` | unless-stopped |
| `vaultwarden` | `vaultwarden/server:latest` | `docker run`, saved in `~/docker/vaultwarden/script.sh` | 80 | `/vw-data` → `/data` | unless-stopped |
| `portainer` | `portainer/portainer-ce:latest` | `docker run` | 9000 | volume `portainer_data`, Docker socket | always |

`~` is the home directory of the Pi's admin user.

## Nginx Proxy Manager

Nginx Proxy Manager (NPM) is the single HTTPS entry point. Cloudflare DNS
points `*.rp.mwimpelberg.com` at the Pi (see [Network](network.md)), NPM
picks the backend from the host name, and every host uses the same wildcard
certificate with HTTPS forced.

| Host name | Forwards to | Backend | WebSockets |
|---|---|---|---|
| `proxmox.rp.mwimpelberg.com` | `https://10.4.20.157:8006` | Proxmox VE (pve0) | yes |
| `nas.rp.mwimpelberg.com` | `http://10.4.20.42:5000` | Synology DSM | no |
| `unifi.rp.mwimpelberg.com` | `https://10.4.20.1:443` | UniFi Network (UDM Pro) | no |
| `grafana.rp.mwimpelberg.com` | `http://10.4.20.147:3000` | Grafana | no |
| `argocd.rp.mwimpelberg.com` | `https://10.4.20.2:443` | Argo CD (MetalLB) | yes |
| `otel-demo-app.rp.mwimpelberg.com` | `http://10.4.20.3:80` | OpenTelemetry Demo (MetalLB) | yes |
| `vaultwarden.rp.mwimpelberg.com` | `http://10.4.20.146:80` | Vaultwarden, same Pi | yes |
| `portainer.rp.mwimpelberg.com` | `http://10.4.20.146:9000` | Portainer, same Pi | no |

NPM keeps its configuration in a SQLite database
(`~/docker/nginxrp/nginx/data/database.sqlite`) and the generated nginx
config under `~/docker/nginxrp/nginx/data/nginx/`. The admin UI is on port 81.

## TLS certificate

| Setting | Value |
|---|---|
| Names | `*.rp.mwimpelberg.com`, `rp.mwimpelberg.com` |
| Issuer | Let's Encrypt |
| Key | ECDSA P-384 (`secp384r1`) |
| Challenge | DNS-01 through Cloudflare (certbot `dns-cloudflare` plugin) |
| Cloudflare API token | `/etc/letsencrypt/credentials/credentials-1` in the container, which is `~/docker/nginxrp/nginx/letsencrypt/credentials/credentials-1` on the Pi |
| Certificate files | `/etc/letsencrypt/live/npm-1/` in the container |
| Renewal config | `/etc/letsencrypt/renewal/npm-1.conf` |
| Certificate in use in December 2026 | issued 2026-10-31, expires 2027-01-29 (renewed automatically; see the runbook to check the current one) |

NPM renews the certificate on its own with certbot, before it expires. A
DNS-01 challenge proves control of the domain by publishing a TXT record
through the Cloudflare API, so it works for a name that points at a private
address and needs no inbound port. How to check and renew it by hand:
[Renew the TLS certificate](../runbooks/renew-tls-certificate.md).

## BIND 9

BIND 9 is authoritative for the internal zone `home.mwimpelberg.com` and
forwards every other query to Google DNS.

| Setting | Value |
|---|---|
| Zone | `home.mwimpelberg.com`, type master |
| Zone file | `~/docker/bind9/config/home.mwimpelberg.zone` (mounted at `/etc/bind/`) |
| Main config | `~/docker/bind9/config/named.conf` |
| Forwarders | 8.8.8.8, 8.8.4.4 |
| Who may query | ACL `internal`: 10.4.20.0/24 |

## Vaultwarden

Vaultwarden is a lightweight server that speaks the Bitwarden API, so the
official Bitwarden apps and browser extensions work against it. It is
reached at `vaultwarden.rp.mwimpelberg.com`, with NPM providing HTTPS.

| Setting | Value |
|---|---|
| Data directory | `/vw-data` on the Pi, mounted at `/data` |
| Database | SQLite: `db.sqlite3` with its `-wal` and `-shm` files |
| Other data | `rsa_key.pem` / `rsa_key.pub.pem`, `attachments/`, `sends/`, `icon_cache/` |
| Health check | built-in `/healthcheck.sh` |

### Backups

A root cron job runs `/root/backup-vaultwarden.sh` every night at 22:17:

1. Stop the `vaultwarden` container, so the database is consistent.
2. Copy `db.sqlite3` and `db.sqlite3-wal` to `/vw-backup/` with the date in
   the file name.
3. Encrypt both copies with GPG to the owner's public key.
4. Upload the encrypted files to an S3 bucket in `us-west-2`.
5. Start the container again.

How to restore: [Restore Vaultwarden](../runbooks/restore-vaultwarden.md).

## Portainer

Portainer CE gives a web UI for the Pi's Docker engine, through the Docker
socket. It is reached at `portainer.rp.mwimpelberg.com`.

## Scheduled jobs on the Pi

| When | Job | What it does |
|---|---|---|
| daily 08:50 | `/root/clonepi.sh` | `rpi-clone` copies the running system to the SD card in the USB reader (`/dev/sda`), so a failed card can be swapped for an up-to-date copy |
| daily 22:17 | `/root/backup-vaultwarden.sh` | Vaultwarden backup, above |

## Monitoring agents

Two agents on the Pi feed the lab's Grafana stack:

- **Grafana Alloy** sends the Pi's own metrics (node exporter) and its
  journal and log files to Mimir and Loki.
- **OpenTelemetry Collector (contrib)** polls the Synology NAS over SNMP and
  sends the metrics to Mimir.

Details: [Observability](observability.md).
