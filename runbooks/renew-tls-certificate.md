# Runbook: renew the TLS certificate

Use this when the wildcard certificate `*.rp.mwimpelberg.com` is close to
expiry, has expired, or failed to renew.

Background: [Edge services → TLS certificate](../docs/edge-services.md#tls-certificate).

## How renewal normally works

Nginx Proxy Manager (NPM) renews the certificate by itself with certbot.
Let's Encrypt certificates last 90 days, and certbot renews when fewer than
30 days remain. The challenge is DNS-01: certbot creates a TXT record
`_acme-challenge.rp.mwimpelberg.com` through the Cloudflare API, Let's
Encrypt checks it, and the record is removed again. Nothing needs to be
reachable from the internet.

| Item | Where |
|---|---|
| Certificate | `/etc/letsencrypt/live/npm-1/` in the `nginxproxymanager` container |
| Renewal settings | `/etc/letsencrypt/renewal/npm-1.conf` |
| Cloudflare API token | `/etc/letsencrypt/credentials/credentials-1`, which is `~/docker/nginxrp/nginx/letsencrypt/credentials/credentials-1` on the Pi |
| certbot logs | `/tmp/letsencrypt-log/` in the container |

## 1. Check the current certificate

From any machine on the lab network:

```sh
echo | openssl s_client -connect 10.4.20.146:443 \
    -servername grafana.rp.mwimpelberg.com 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```

`notAfter` is the expiry. In the NPM admin UI (`http://10.4.20.146:81`),
**SSL Certificates** shows the same date.

If more than 30 days remain, nothing needs doing.

## 2. Renew

**From the UI** (preferred): NPM admin UI → **SSL Certificates** → the
`*.rp.mwimpelberg.com` row → **⋮** → **Renew Now**.

**From the command line**, on the Pi:

```sh
sudo docker exec nginxproxymanager certbot renew \
  --config-dir /etc/letsencrypt \
  --work-dir /tmp/letsencrypt-lib \
  --logs-dir /tmp/letsencrypt-log \
  --cert-name npm-1 --force-renewal
sudo docker exec nginxproxymanager nginx -s reload
```

Repeat step 1: `notAfter` should now be about 90 days out.

## 3. If renewal fails

Look at what certbot said:

```sh
sudo docker exec nginxproxymanager tail -n 50 /tmp/letsencrypt-log/letsencrypt.log
sudo docker logs --tail 50 nginxproxymanager
```

| Symptom in the log | Cause | Fix |
|---|---|---|
| `Invalid request headers`, `Authentication error`, HTTP 403 from Cloudflare | the Cloudflare API token was revoked, expired or lacks permission | create a new token (below) |
| `Incorrect TXT record` / `DNS problem: NXDOMAIN` | the TXT record had not propagated when Let's Encrypt checked | renew again; if it keeps failing, check the zone in Cloudflare for stray `_acme-challenge` records |
| `too many certificates already issued` | Let's Encrypt rate limit | wait; the limit is per week for the same set of names |

### Replace the Cloudflare API token

1. In the Cloudflare dashboard: **My Profile → API Tokens → Create Token**,
   template **Edit zone DNS**, restricted to the zone `mwimpelberg.com`.
2. On the Pi, put it in the credentials file, replacing the old one:

   ```sh
   F=~/docker/nginxrp/nginx/letsencrypt/credentials/credentials-1
   read -rs TOKEN      # paste the token; it is not echoed or saved in history
   printf 'dns_cloudflare_api_token = %s\n' "$TOKEN" | sudo tee "$F" >/dev/null
   unset TOKEN
   sudo chmod 600 "$F"
   ```

3. Renew again (step 2), then delete the old token in Cloudflare.

Never commit the token anywhere; it can change any DNS record in the zone.

## 4. Verify

- Step 1 shows the new `notAfter` date.
- Open two or three proxied sites (for example `grafana.rp.mwimpelberg.com`
  and `vaultwarden.rp.mwimpelberg.com`); the browser shows no certificate
  warning.
