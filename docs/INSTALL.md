# Installation Guide

## 1. Before you start

You need:

- A fresh Ubuntu 22.04 or 24.04 server (a dedicated VM/VPS — Mailcow expects
  full control of ports 25/80/443/110/143/465/587/993/995/4190).
- Root or sudo access.
- A domain name you control, and either:
  - manual access to its DNS zone editor, or
  - a Cloudflare account managing that zone (for automated DNS).
- Your provider's port 25 outbound **not** blocked (many cloud providers
  block it by default for new accounts — check this first, or outbound mail
  will silently queue forever).
- Reverse DNS (PTR) for your server's IP set to your mail hostname, if your
  provider supports it — this significantly improves deliverability.

Run the system requirement check on its own at any time:

```bash
sudo ./scripts/00-preflight.sh
```

## 2. Get the repository

```bash
sudo git clone https://github.com/<you>/mailcow-deploy.git /opt/mailcow-deploy
cd /opt/mailcow-deploy
```

You can clone it anywhere — `install.sh` copies itself to
`/opt/mailcow-deploy` on first run so the `mailcow-manager` CLI keeps working
even if you delete the original clone.

## 3. Run the installer

```bash
sudo ./install.sh
```

You'll be asked for:

| Prompt | Example | Notes |
|---|---|---|
| Mail server hostname | `mail.example.com` | Must be a subdomain of your mail domain |
| Primary mail domain | `example.com` | The domain(s) you'll send/receive mail for |
| Additional domains | `example.org, example.net` | Optional, comma separated |
| Timezone | `Europe/Berlin` | Any tz database name |
| Administrator email | `admin@example.com` | Used for Let's Encrypt + Fail2Ban alerts + DMARC reports |
| SSH port | `22` | Auto-detected from `sshd_config`; kept open in the firewall |
| Enable UFW? | yes | Recommended |
| Enable Fail2Ban? | yes | Recommended |
| Manage DNS via Cloudflare? | yes/no | See [DNS.md](DNS.md) |
| Mailcow install directory | `/opt/mailcow-dockerized` | |
| Backup directory | `/var/backups/mailcow` | |
| Backup retention (days) | `7` | |

The installer then runs, in order:

1. **System requirement checks** — OS, CPU, RAM, disk, ports, base packages
2. **Docker installation** — Docker CE + Compose plugin (skipped if already
   present and current)
3. **Mailcow installation** — clone `mailcow-dockerized`, generate
   `mailcow.conf` non-interactively, pull images, start containers
4. **Firewall hardening** — UFW default-deny + exact required ports
5. **Fail2Ban** — SSH jail + recidive jail
6. **TLS** — waits for Mailcow's ACME container to issue a Let's Encrypt cert
7. **DNS** — generates every required record; pushes to Cloudflare if
   configured
8. **Management tooling** — installs `mailcow-manager` to
   `/usr/local/bin` and a daily backup systemd timer

Total runtime is typically 10-20 minutes, dominated by image pulls.

## 4. After install

1. Log in at `https://mail.example.com` with `admin` / `moohoo` and
   **change the password immediately** (Configuration → Access → Admin
   Details).
2. If you didn't set `MAILCOW_API_KEY`, add your domain(s) manually:
   Configuration → Domains → Add domain. Then generate a DKIM key:
   Configuration → ARC/DKIM keys.
3. Create mailboxes: Configuration → Mailboxes → Add mailbox.
4. Publish the DNS records from
   `/var/lib/mailcow-deploy/dns/dns-records-latest.txt` (or confirm
   Cloudflare sync succeeded) — see [DNS.md](DNS.md).
5. Verify:
   ```bash
   mailcow-manager health
   mailcow-manager dns-check
   mailcow-manager ssl-check
   ```
6. Send yourself a test email and check
   [mail-tester.com](https://www.mail-tester.com) for a deliverability score.

## Unattended / scripted installs

For automation (Ansible, cloud-init, CI), pre-create the config file and run
with `--unattended`:

```bash
sudo mkdir -p /etc/mailcow-deploy
sudo cp config/mailcow-deploy.conf.example /etc/mailcow-deploy/mailcow-deploy.conf
sudo nano /etc/mailcow-deploy/mailcow-deploy.conf   # fill in your values
sudo ./install.sh --unattended
```

`--unattended` also makes every downstream `confirm()` prompt auto-accept
its default (safe) answer, so warnings won't block a scripted run — check
the log at `/var/log/mailcow-deploy/mailcow-deploy.log` afterward.

Other flags:

```
--reconfigure       re-run the interactive wizard even if a config exists
--skip-firewall     don't touch UFW (e.g. you manage it elsewhere)
--skip-fail2ban     don't touch Fail2Ban
--skip-dns          don't generate/push DNS records
```

## Re-running the installer

`install.sh` and every script under `scripts/` are idempotent: rerunning
`sudo ./install.sh` (or `mailcow-manager install`) on an already-installed
server:

- skips Docker installation if already current,
- skips `mailcow.conf` generation unless `--reconfigure` is passed,
- re-applies firewall/Fail2Ban rules (fixing drift),
- re-checks/waits for the TLS certificate,
- regenerates DNS records (values may change, e.g. a rotated DKIM key).

This makes it safe to use as a periodic "reconciliation" run, or to recover
from a partially-failed install.

## Configuration reference

All settings live in `/etc/mailcow-deploy/mailcow-deploy.conf`
(mode `0640`, root-owned). See
[config/mailcow-deploy.conf.example](../config/mailcow-deploy.conf.example)
for every key with inline documentation. Edit it directly and rerun
`sudo ./install.sh` to apply changes, or use `mailcow-manager configure` to
redo the interactive wizard.

## Uninstalling

```bash
sudo ./uninstall.sh
# or
mailcow-manager uninstall
```

This walks through a series of confirmations (take a final backup? delete
data volumes? remove firewall rules? remove the tooling itself?) — nothing
is deleted without an explicit yes. See the script comments in
[scripts/uninstall-mailcow.sh](../scripts/uninstall-mailcow.sh) for exact
behavior.
