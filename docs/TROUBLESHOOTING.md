# Troubleshooting

## Quick diagnostics

```bash
mailcow-manager status         # overview: containers, resources, security, backups
mailcow-manager health         # pass/fail checks with reasons
mailcow-manager health --json  # for feeding into monitoring
mailcow-manager logs           # tail all container logs
mailcow-manager logs postfix-mailcow
mailcow-manager logs --deploy  # this tool's own installer/action log
```

Raw logs:

- Installer/action log: `/var/log/mailcow-deploy/mailcow-deploy.log`
- Container logs: `cd /opt/mailcow-dockerized && docker compose logs -f <service>`
- Fail2Ban: `journalctl -u fail2ban` / `fail2ban-client status sshd`
- UFW: `ufw status verbose`

## Installation issues

**"Preflight failed: CPU/RAM/disk"** — Mailcow's stack (Postfix, Dovecot,
MySQL, Rspamd, ClamAV, SOGo, Nginx, Redis...) is heavy. 4GB RAM is a hard
floor; 6-8GB avoids swapping under load. Resize the VM or disable ClamAV
(`SKIP_CLAMD=y` in `mailcow.conf`, at the cost of no antivirus scanning).

**"Ports already in use"** — Another web server, mail server, or previous
Mailcow install is bound to a required port. Find it: `sudo ss -tlnp | grep :<port>`.
Common culprits: Apache/Nginx on 80/443, an existing Postfix/Exim on 25.

**Docker install fails / `apt-get` errors** — Usually a stale/broken apt
state. Try `sudo apt-get update && sudo apt-get -f install`, then rerun
`sudo ./install.sh`.

**`generate_config.sh` didn't produce `mailcow.conf`** — Check
`/opt/mailcow-dockerized` is writable and the clone succeeded
(`git -C /opt/mailcow-dockerized status`). Rerun with `RECONFIGURE=1
sudo ./scripts/20-mailcow-install.sh`.

## Containers unhealthy / won't start

```bash
cd /opt/mailcow-dockerized
docker compose ps
docker compose logs <unhealthy-service> --tail 100
```

- **`mysql-mailcow` unhealthy right after install** — first-boot schema
  initialization can take a few minutes on slow disks; wait and recheck.
- **`unbound-mailcow` restarting** — usually a conflicting local DNS
  resolver (systemd-resolved) bound to port 53. Mailcow's unbound runs
  inside its own container network namespace so this is rare, but if you
  see it, check `docker compose logs unbound-mailcow` for the specific bind
  error.
- **`acme-mailcow` failing to issue a certificate** — see below.
- **General fix for one stuck container**: `docker compose up -d --force-recreate <service>`.

## SSL / Let's Encrypt problems

```bash
mailcow-manager ssl-check
docker compose -f /opt/mailcow-dockerized/docker-compose.yml logs acme-mailcow
```

Common causes:

- **DNS for the mail hostname doesn't resolve to this server yet** — the
  most common cause by far. Fix DNS, wait for propagation, then:
  `docker compose restart acme-mailcow`.
- **Port 80 blocked** — Let's Encrypt's HTTP-01 challenge needs port 80
  reachable from the internet. Check `ufw status` and any upstream cloud
  firewall/security group.
- **Cloudflare proxy enabled on the mail A record** — breaks validation
  entirely. See [DNS.md](DNS.md#why-the-mail-record-must-be-dns-only); fix
  with `mailcow-manager dns-sync`.
- **Rate limited by Let's Encrypt** — you get a limited number of
  certificates per exact hostname per week. Wait it out, or use Let's
  Encrypt's staging environment while testing (see Mailcow's docs for
  `LE_STAGING`).

## Mail not being delivered / stuck in queue

```bash
docker compose exec postfix-mailcow mailq
docker compose logs postfix-mailcow --tail 200
```

- **Outbound to port 25 blocked by your provider** — many cloud providers
  block outbound 25 by default for anti-spam reasons; you often need to
  file a support ticket to unblock it, or use a smart host / relay.
- **Missing/incorrect SPF, DKIM, or DMARC** — recipients silently reject or
  spam-folder your mail. Verify with `mailcow-manager dns-check` and
  [mail-tester.com](https://www.mail-tester.com).
- **Reverse DNS (PTR) not set** — ask your hosting provider to set the PTR
  record for your server's IP to `mail.example.com`.
- **New/unestablished sending IP reputation** — warm up gradually; don't
  blast a large volume from a brand-new IP.

## Web UI / webmail unreachable

- Confirm containers are up: `mailcow-manager status`.
- Confirm the certificate is valid: `mailcow-manager ssl-check`.
- Check nginx-mailcow logs: `docker compose logs nginx-mailcow`.
- If you fronted Mailcow with another reverse proxy, make sure it forwards
  `Host` and `X-Forwarded-*` headers correctly (not covered by this repo's
  default setup, which serves Mailcow directly).

## Firewall / Fail2Ban

- **Locked out over SSH** — if you changed `SSH_PORT` after install without
  rerunning `mailcow-manager install`, UFW may still only allow the old
  port. Fix via your provider's console/VNC:
  `ufw allow <new-port>/tcp && ufw delete allow <old-port>/tcp`.
- **Legitimate IP banned by Fail2Ban**: `fail2ban-client set sshd unbanip <ip>`.
- **Mail client repeatedly locked out** — that's Mailcow's own
  `netfilter-mailcow` container, not host Fail2Ban. Check
  `docker compose logs netfilter-mailcow` and unban via its watchdog
  interface in the admin UI (Configuration → Fail2ban).

## Update / rollback issues

- **`mailcow-manager update` hangs waiting for input** — Mailcow's
  `update.sh` occasionally prompts (e.g. about config merges). Run it
  interactively (not via cron/unattended) the first time after a major
  version bump, or pre-set `UNATTENDED=1` to auto-accept defaults (review
  the log afterward).
- **Something broke after an update**: `mailcow-manager rollback` (code +
  config only) or `mailcow-manager rollback --with-data` (also restores the
  pre-update data backup). List snapshots: `ls /var/lib/mailcow-deploy/updates/`.

## Getting more help

- Mailcow's own docs: <https://docs.mailcow.email>
- Mailcow community forum/Discord (linked from the docs site above)
- `docker compose logs <service>` is almost always the fastest path to the
  real error — this repo's scripts orchestrate Mailcow, they don't replace
  its own diagnostics.
