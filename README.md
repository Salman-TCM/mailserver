# mailcow-deploy

Production-ready, one-command [Mailcow](https://mailcow.email) deployment for
Ubuntu 22.04 / 24.04 using Docker Compose. Point it at a fresh VPS and a
domain name, and it hands you back a fully hardened, TLS-secured mail server
with monitoring, backups, and DNS records ready to publish.

```
sudo git clone https://github.com/<you>/mailcow-deploy.git /opt/mailcow-deploy
cd /opt/mailcow-deploy
sudo ./install.sh
```

## Features

- **One-command install** — `install.sh` drives the entire setup end to end
- **Automatic Docker installation** — installs Docker CE + Compose plugin from
  Docker's official apt repo if not already present
- **Interactive setup wizard** — hostname, domain, timezone, admin email,
  DNS provider, all with sane defaults
- **Automated Mailcow install** — clones `mailcow-dockerized`, generates
  config non-interactively, starts the full stack
- **Let's Encrypt SSL** — via Mailcow's built-in ACME client, with expiry
  monitoring
- **UFW firewall hardening** — default-deny inbound, rate-limited SSH, only
  the exact ports Mailcow needs
- **Fail2Ban** — SSH brute-force protection on the host (Mailcow's own
  `netfilter-mailcow` container already protects the mail protocols)
- **Automatic backups** — wraps Mailcow's official backup/restore tooling,
  with retention pruning, a daily systemd timer, and an optional off-site
  copy hook
- **Update & rollback** — snapshots config + git state before every update so
  you can revert in one command
- **Health checks** — containers, disk, TLS expiry, mail queue, MySQL, and
  more, with a `--json` mode for external monitoring
- **DNS record generator** — A, MX, SPF, DKIM, DMARC, autodiscover,
  autoconfig, MTA-STS, TLS-RPT — for every hosted domain
- **Cloudflare DNS integration** — pushes records via the API and enforces
  that the mail A record is **DNS only** (never proxied)
- **System requirement checks** — CPU, RAM, disk, ports, OS/arch
- **Idempotent** — every script is safe to rerun; reruns skip what's already
  done and fix drift
- **Management CLI** — `mailcow-manager` for install, update, backup,
  restore, logs, status, dns-check, ssl-check, health, uninstall

## Requirements

| Resource | Minimum | Recommended |
|---|---|---|
| OS | Ubuntu 22.04 or 24.04 (x86_64/aarch64) | Ubuntu 24.04 |
| CPU | 1 core | 2+ cores |
| RAM | 4 GB | 6-8 GB |
| Disk | 20 GB free | 40+ GB free (mailbox storage grows) |
| Network | A public IPv4, port 25 outbound not blocked by your host/ISP | |

You also need a domain name and access to its DNS (manually, or a Cloudflare
account for automated DNS).

## Quick start

```bash
sudo git clone https://github.com/<you>/mailcow-deploy.git /opt/mailcow-deploy
cd /opt/mailcow-deploy
sudo ./install.sh
```

The wizard asks for your mail hostname (e.g. `mail.example.com`), domain,
timezone, admin email, and whether to manage DNS via Cloudflare. Everything
else — Docker, Mailcow, TLS, firewall, Fail2Ban, backups, DNS records — is
handled automatically. See [docs/INSTALL.md](docs/INSTALL.md) for the full
walkthrough, including unattended installs.

## Project structure

```
mailcow-deploy/
├── install.sh                 One-command installer (entrypoint)
├── uninstall.sh                Uninstall entrypoint
├── bin/mailcow-manager         Management CLI (installed to /usr/local/bin)
├── lib/                        Shared bash libraries (logging, config, utils)
├── scripts/                    Individual, idempotent installer steps
│   ├── 00-preflight.sh           System requirement checks
│   ├── 10-docker-install.sh      Docker Engine + Compose plugin
│   ├── 20-mailcow-install.sh     Clone/configure/start Mailcow
│   ├── 30-ssl-setup.sh           Let's Encrypt wait/verify
│   ├── 40-firewall-setup.sh      UFW rules
│   ├── 50-fail2ban-setup.sh      Fail2Ban jails
│   ├── 60-dns-generator.sh       DNS record generation + verification
│   ├── 61-cloudflare-dns.sh      Cloudflare API sync
│   ├── backup.sh / restore.sh    Backup & restore
│   ├── update.sh / rollback.sh   Safe updates with rollback points
│   ├── health-check.sh           Health checks (human + --json)
│   ├── status.sh / logs.sh       Day-to-day operations
│   └── uninstall-mailcow.sh      Teardown
├── config/                     Config example + systemd timer templates
└── docs/                       INSTALL, DNS, BACKUP, TROUBLESHOOTING guides
```

Mailcow itself is installed **outside** this repo (default
`/opt/mailcow-dockerized`) — this repo is deployment tooling, not a vendored
copy of Mailcow.

## Management CLI

Once installed, use `mailcow-manager` for everything:

```bash
mailcow-manager status        # at-a-glance overview
mailcow-manager health        # full health check
mailcow-manager health --json # machine-readable, for monitoring
mailcow-manager logs postfix-mailcow
mailcow-manager backup
mailcow-manager restore
mailcow-manager update
mailcow-manager rollback
mailcow-manager dns-check     # verify live DNS records
mailcow-manager dns-sync      # push to Cloudflare (if configured)
mailcow-manager ssl-check
mailcow-manager uninstall
mailcow-manager --help
```

## Documentation

- [docs/INSTALL.md](docs/INSTALL.md) — detailed installation guide, config reference, unattended installs
- [docs/DNS.md](docs/DNS.md) — every DNS record explained, manual & Cloudflare setup
- [docs/BACKUP.md](docs/BACKUP.md) — backup/restore internals, disaster recovery
- [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) — common issues and fixes

## Security notes

- Change the default Mailcow admin password (`admin` / `moohoo`) immediately
  after first login.
- UFW defaults to deny-all-inbound except SSH (rate-limited) and Mailcow's
  required ports.
- Fail2Ban protects SSH on the host; Mailcow's bundled `netfilter-mailcow`
  container protects SMTP/IMAP/POP3/webmail auth independently.
- Secrets (Cloudflare token, Mailcow API key) live only in
  `/etc/mailcow-deploy/mailcow-deploy.conf`, mode `0640`, root-owned — never
  committed to git (see `.gitignore`).
- Cloudflare-proxied (orange-cloud) records break SMTP/IMAP and Let's
  Encrypt validation — this tool actively detects and fixes that for the
  mail hostname's A record.

## License

MIT — see [LICENSE](LICENSE). Mailcow itself is licensed separately under
GPLv3; see the [mailcow-dockerized](https://github.com/mailcow/mailcow-dockerized) repository.
