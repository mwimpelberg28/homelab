# Runbook: restore Vaultwarden

Use this when Vaultwarden's data on the Pi is lost or damaged: the vault
won't load, the database is corrupt, or `/vw-data` is gone.

Background: [Edge services → Vaultwarden](../docs/edge-services.md#vaultwarden).

## What a backup contains

The nightly job (`/root/backup-vaultwarden.sh`, 22:17) produces, per day:

| File | Where | Encrypted |
|---|---|---|
| `db-YYYYMMDD.sqlite3`, `db-YYYYMMDD.sqlite3-wal` | `/vw-backup/` on the Pi | no |
| `db-YYYYMMDD.sqlite3.gpg`, `db-YYYYMMDD.sqlite3-wal.gpg` | `/vw-backup/` on the Pi, and the S3 bucket named in the script | yes, GPG, to the owner's key |

The database holds every vault item, already encrypted with each user's
master password. The backup does **not** include `rsa_key.pem`,
`attachments/` or `sends/`; step 4 covers those.

There is also a third copy of everything on the Pi, including all of
`/vw-data`: the clone SD card in the USB reader, refreshed daily at 08:50
(see [Rebuild the Pi](rebuild-pi.md)).

## 1. Find the newest backup, and check its date

Do this first. Pick the newest copy that is complete, and note how old it
is: anything changed in the vault after that date will need to be re-entered.

On the Pi:

```sh
# Local copies, newest first
sudo ls -lt /vw-backup | head

# Encrypted copies in S3 (bucket name is in the script)
sudo grep 's3://' /root/backup-vaultwarden.sh
aws s3 ls s3://<bucket>/ | sort | tail
```

If the Pi itself is gone, the S3 copies are the ones to use; any machine
with the AWS CLI and the bucket's credentials can download them.

## 2. Stop Vaultwarden and keep the current data

```sh
sudo docker stop vaultwarden
sudo mv /vw-data /vw-data.broken-$(date +%Y%m%d-%H%M)
sudo mkdir /vw-data
```

Never delete the old directory until the restore is confirmed: it may still
hold the RSA key, attachments and sends.

## 3. Put the database back

The `.sqlite3` and `-wal` files from the same date belong together. Restore
both, under the names Vaultwarden expects.

**From a local copy** (`/vw-backup`):

```sh
D=YYYYMMDD   # the date chosen in step 1
sudo cp /vw-backup/db-$D.sqlite3     /vw-data/db.sqlite3
sudo cp /vw-backup/db-$D.sqlite3-wal /vw-data/db.sqlite3-wal
```

**From S3** (encrypted): download and decrypt on a machine that holds the
GPG private key, then copy the two files to the Pi.

```sh
D=YYYYMMDD
aws s3 cp s3://<bucket>/db-$D.sqlite3.gpg .
aws s3 cp s3://<bucket>/db-$D.sqlite3-wal.gpg .
gpg --output db.sqlite3     --decrypt db-$D.sqlite3.gpg
gpg --output db.sqlite3-wal --decrypt db-$D.sqlite3-wal.gpg
scp db.sqlite3 db.sqlite3-wal <user>@10.4.20.146:/tmp/
# then on the Pi:
sudo mv /tmp/db.sqlite3 /tmp/db.sqlite3-wal /vw-data/
```

Check the database before starting the server:

```sh
sudo sqlite3 /vw-data/db.sqlite3 'PRAGMA integrity_check;'   # expect: ok
```

## 4. Put back the RSA key, attachments and sends

Take them, in this order of preference, from:

1. the old directory: `/vw-data.broken-*/`
2. the clone SD card (mount it read-only first, see below)

```sh
SRC=/vw-data.broken-YYYYMMDD-HHMM      # or /mnt/clone/vw-data
sudo cp -a $SRC/rsa_key.pem $SRC/rsa_key.pub.pem /vw-data/
sudo cp -a $SRC/attachments $SRC/sends /vw-data/
```

To read the clone card:

```sh
sudo mkdir -p /mnt/clone
sudo mount -o ro /dev/sda2 /mnt/clone
# ... copy what you need ...
sudo umount /mnt/clone
```

If the RSA key cannot be recovered, Vaultwarden creates a new one on start.
The vault data is unaffected, but every client is signed out and has to log
in again.

## 5. Start Vaultwarden

```sh
sudo docker start vaultwarden
```

If the container itself is gone, recreate it with the saved command:

```sh
sudo sh /home/<user>/docker/vaultwarden/script.sh
```

## 6. Verify

```sh
sudo docker ps --filter name=vaultwarden   # STATUS shows (healthy)
sudo docker logs --tail 20 vaultwarden     # no database errors
```

Then open `https://vaultwarden.rp.mwimpelberg.com`, log in, and check that
recent items are there and that a browser extension can sync.

When everything checks out, remove the old directory:

```sh
sudo rm -rf /vw-data.broken-*
```

## Practise a restore without touching the live vault

Restoring into a throwaway container proves a backup works:

```sh
mkdir -p /tmp/vw-test
# put db.sqlite3 and db.sqlite3-wal from a backup into /tmp/vw-test
sudo docker run -d --name vw-restore-test \
  -v /tmp/vw-test:/data -p 127.0.0.1:8089:80 vaultwarden/server:latest
```

The web vault needs a secure context, so open it through an SSH tunnel
instead of over plain HTTP on the LAN:

```sh
ssh -L 8089:localhost:8089 <user>@10.4.20.146
# then browse to http://localhost:8089
```

Log in and check a few items, then clean up:

```sh
sudo docker rm -f vw-restore-test && sudo rm -rf /tmp/vw-test
```
