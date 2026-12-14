# Runbook: rebuild the Pi

Use this when the Raspberry Pi stops working: a dead SD card, a corrupt
filesystem, or failed hardware. While the Pi is down, every
`*.rp.mwimpelberg.com` address, internal DNS (`home.mwimpelberg.com`) and
Vaultwarden are unavailable.

Background: [Edge services](../docs/edge-services.md).

There are two paths:

| Path | Use when | Time |
|---|---|---|
| **A. Boot the clone card** | the boot SD card failed, the Pi is fine | minutes |
| **B. Rebuild from scratch** | the clone is unusable too, or the Pi hardware is replaced | an hour or two |

## Before you start

- The clone card is refreshed every day at 08:50 by `/root/clonepi.sh`
  (`rpi-clone`). Vaultwarden changes made after that time are not on it;
  after either path, compare against the latest Vaultwarden backup
  ([Restore Vaultwarden](restore-vaultwarden.md), step 1).
- The Pi has a DHCP reservation for 10.4.20.146 on the UDM Pro, tied to its
  network card's MAC address. Same Pi, same address. New Pi hardware means a
  new MAC: update the reservation in UniFi (**Client Devices** → the new
  Pi → **Settings** → **Fixed IP Address** 10.4.20.146).

## Path A: boot the clone card

1. Shut the Pi down if it still responds (`sudo poweroff`), then unplug it.
2. Take the boot card out of the Pi's microSD slot. Keep it for now.
3. Take the clone card out of the USB reader and put it in the microSD
   slot. `rpi-clone` already set its partition IDs in `/etc/fstab` and
   `cmdline.txt`, so it boots as is.
4. Power on, wait two minutes, then check from another machine:

   ```sh
   ssh <user>@10.4.20.146 'hostname; sudo docker ps --format "{{.Names}} {{.Status}}"'
   ```

   Expect `nginxproxymanager`, `bind9-dns`, `vaultwarden` (healthy) and
   `portainer`, all `Up`.
5. Run the checks in [Verify](#verify).
6. Restore the daily clone: put a new card (128 GB or larger) in the USB
   reader. The next 08:50 run initialises it (`rpi-clone -U` is allowed to
   partition a blank card). To run it now: `sudo /root/clonepi.sh`.

## Path B: rebuild from scratch

### 1. Install the OS

1. Flash **Raspberry Pi OS (64-bit)**, based on Debian 12 (bookworm), with
   Raspberry Pi Imager. In the Imager settings set the hostname
   `raspberrypi`, create the admin user, add your SSH public key and enable
   SSH.
2. Boot the Pi on the wired network and check that it got 10.4.20.146
   (see the DHCP note above).
3. Update it: `sudo apt update && sudo apt full-upgrade -y`.

### 2. Get the old files

Everything the Pi needs is on the clone card, if it survived. Put it in the
USB reader and mount it read-only:

```sh
sudo mkdir -p /mnt/clone
sudo mount -o ro /dev/sda2 /mnt/clone
```

| Copy from the clone | To | What it is |
|---|---|---|
| `/mnt/clone/home/<user>/docker/` | `~/docker/` | Compose files and data for NPM and BIND 9, Vaultwarden's run script |
| `/mnt/clone/vw-data/` | `/vw-data/` | Vaultwarden data |
| `/mnt/clone/var/lib/docker/volumes/portainer_data/` | recreate in step 4 | Portainer settings |
| `/mnt/clone/root/backup-vaultwarden.sh`, `/mnt/clone/root/clonepi.sh` | `/root/` | scheduled jobs |
| `/mnt/clone/etc/alloy/config.alloy` | `/etc/alloy/` | Alloy config |
| `/mnt/clone/etc/otelcol-contrib/config.yaml` | `/etc/otelcol-contrib/` | OpenTelemetry Collector config |

```sh
cp -a /mnt/clone/home/<user>/docker ~/
sudo cp -a /mnt/clone/vw-data /
sudo cp -a /mnt/clone/root/backup-vaultwarden.sh /mnt/clone/root/clonepi.sh /root/
```

If the clone card is gone too:

- Vaultwarden: restore the database from S3 with
  [Restore Vaultwarden](restore-vaultwarden.md); a new RSA key is created
  (all clients sign in again).
- NPM: start it empty and recreate the eight proxy hosts and the wildcard
  certificate from the tables in [Edge services](../docs/edge-services.md).
- BIND 9: recreate `named.conf` from the settings in
  [Edge services](../docs/edge-services.md#bind-9) and rebuild the zone file.

### 3. Install Docker

Install Docker Engine and the Docker Compose v2 plugin from Docker's apt
repository (docs.docker.com → Engine → Install → Debian), then:

```sh
sudo apt install -y sqlite3
sudo systemctl enable --now docker
docker compose version
```

### 4. Start the containers

```sh
# Nginx Proxy Manager and BIND 9 (Compose projects)
cd ~/docker/nginxrp && sudo docker compose up -d
cd ~/docker/bind9   && sudo docker compose up -d

# Vaultwarden (saved docker run command)
sudo sh ~/docker/vaultwarden/script.sh

# Portainer
sudo docker volume create portainer_data
sudo cp -a /mnt/clone/var/lib/docker/volumes/portainer_data/_data/. \
  /var/lib/docker/volumes/portainer_data/_data/
sudo docker run -d --name portainer --restart always \
  -p 9000:9000 \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v portainer_data:/data \
  portainer/portainer-ce:latest
```

Port 53 can clash with a local DNS stub. If BIND 9 fails to start with
`address already in use`, find the listener with `sudo ss -lntup 'sport = :53'`
and disable it.

### 5. Scheduled jobs

```sh
sudo crontab -e
```

```cron
17 22 * * * /root/backup-vaultwarden.sh > /root/allout.txt 2>&1
50 08 * * * /root/clonepi.sh
```

The backup job also needs, as root:

- the AWS CLI at `/usr/local/bin/aws`
  (docs.aws.amazon.com → AWS CLI → Install → Linux ARM);
- the owner's GPG **public** key, imported with `sudo gpg --import` and
  trusted (`sudo gpg --edit-key <key-id>` → `trust`), so `gpg --encrypt`
  can run unattended.

The clone job needs `rpi-clone` at `/usr/local/sbin/rpi-clone`
(github.com/geerlingguy/rpi-clone).

### 6. Monitoring agents

Install Grafana Alloy and the OpenTelemetry Collector (contrib) from their
official Debian packages, put back the two config files from step 2, and
enable them:

```sh
sudo systemctl enable --now alloy otelcol-contrib
```

### 7. Finish

```sh
sudo umount /mnt/clone
```

Leave a card in the USB reader so the 08:50 clone job has a target again.

## Verify

From another machine on the lab network:

```sh
# Reverse proxy and certificate
curl -sI https://grafana.rp.mwimpelberg.com | head -1
curl -sI https://vaultwarden.rp.mwimpelberg.com | head -1

# Internal DNS
dig +short @10.4.20.146 nas.home.mwimpelberg.com      # 10.4.20.42
```

Then:

- open `https://vaultwarden.rp.mwimpelberg.com`, log in, and check recent
  items;
- open `https://portainer.rp.mwimpelberg.com` and check that the four
  containers show as running;
- in Grafana, check that the Pi's node metrics are arriving again.
