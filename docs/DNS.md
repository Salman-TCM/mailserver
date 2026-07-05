# DNS Guide

Mail delivery and deliverability depend entirely on correct DNS. This
document explains every record mailcow-deploy generates, why it exists, and
how to publish it manually or via Cloudflare.

Run `mailcow-manager dns-check` at any time to regenerate the expected
records and verify what's actually published with live `dig` lookups.

## Record reference

For mail domain `example.com` and mail hostname `mail.example.com`:

| Name | Type | Value | Purpose |
|---|---|---|---|
| `mail.example.com` | A | `<server public IP>` | The mail server itself |
| `example.com` | MX | `10 mail.example.com` | Where mail for this domain is delivered |
| `example.com` | TXT | `v=spf1 mx a:mail.example.com ~all` | SPF: authorizes `mail.example.com` to send for this domain |
| `dkim._domainkey.example.com` | TXT | `v=DKIM1; k=rsa; p=...` | DKIM: cryptographically signs outgoing mail |
| `_dmarc.example.com` | TXT | `v=DMARC1; p=quarantine; rua=mailto:admin@example.com; ...` | DMARC: policy for mail that fails SPF/DKIM |
| `autodiscover.example.com` | CNAME | `mail.example.com` | Outlook/Exchange-style client autoconfiguration |
| `autoconfig.example.com` | CNAME | `mail.example.com` | Thunderbird-style client autoconfiguration |
| `mta-sts.example.com` | CNAME | `mail.example.com` | Serves the MTA-STS policy file over HTTPS |
| `_mta-sts.example.com` | TXT | `v=STSv1; id=<timestamp>` | Announces MTA-STS is in use; bump `id` on policy change |
| `_smtp._tls.example.com` | TXT | `v=TLSRPTv1; rua=mailto:admin@example.com` | Requests TLS delivery failure reports from other mail servers |

Every additional domain configured in `ADDITIONAL_DOMAINS` gets its own MX,
SPF, DKIM, DMARC, autodiscover/autoconfig, MTA-STS and TLS-RPT records — but
**not** its own A record; they all point at the single `mail.example.com`
hostname.

### About DKIM

DKIM keys are generated per-domain **inside Mailcow**, not by this repo.
Two ways to get them into the DNS report:

1. **Manual (default):** log in to `https://mail.example.com` → Configuration
   → ARC/DKIM keys → generate a key for the domain. Then rerun
   `mailcow-manager dns-check` to pick it up.
2. **Automated:** set `MAILCOW_API_KEY` in your config (Configuration →
   Access → API in the admin UI, after first login). With a key set,
   `mailcow-manager dns-check`/`dns-sync` will register the domain and
   generate its DKIM key automatically via the Mailcow API.

### About MTA-STS

Since recent versions, Mailcow can serve the MTA-STS policy file itself —
enable it under Configuration → Mail Setup → MTA-STS in the admin UI. This
repo only manages the DNS side (`mta-sts` CNAME + `_mta-sts` TXT); once
enabled in Mailcow, `https://mta-sts.example.com/.well-known/mta-sts.txt`
should return a valid policy — verify with:

```bash
curl https://mta-sts.example.com/.well-known/mta-sts.txt
```

### SPF / DMARC policy tuning

- `SPF_POLICY` in your config: `~all` (soft fail — recommended while you
  verify mail flow) or `-all` (hard fail — recommended once confirmed
  working, for stronger spoofing protection).
- `DMARC_POLICY`: `none` (monitor only), `quarantine` (recommended default),
  or `reject` (once you're confident all legitimate mail passes SPF/DKIM).

Change these in `/etc/mailcow-deploy/mailcow-deploy.conf` and rerun
`mailcow-manager dns-check` (manual) or `dns-sync` (Cloudflare) to update.

## Manual DNS setup

Run:

```bash
mailcow-manager dns-check
```

This prints a full report and also saves it to
`/var/lib/mailcow-deploy/dns/dns-records-latest.txt`. Copy each record into
your DNS provider's zone editor. Propagation is usually minutes but can take
up to 24-48 hours depending on your registrar/TTLs.

## Cloudflare automated setup

Set in your config (or via the interactive wizard):

```ini
DNS_PROVIDER=cloudflare
CF_API_TOKEN=<scoped API token>
CF_ZONE_NAME=example.com
```

### Creating the API token

Cloudflare dashboard → My Profile → API Tokens → Create Token → "Edit zone
DNS" template, scoped to the specific zone (`example.com`). Do **not** use
your Global API Key.

### Running the sync

```bash
mailcow-manager dns-sync
```

This is also run automatically at the end of `install.sh` when
`DNS_PROVIDER=cloudflare`. It's idempotent: existing records are updated in
place (matched by name + type), not duplicated.

### Why the mail record must be DNS Only

Cloudflare's proxy ("orange cloud") only understands HTTP(S). If
`mail.example.com`'s A record is proxied:

- **SMTP/IMAP/POP3 break entirely** — those protocols don't speak HTTP, so
  connections to ports 25/143/993/etc. never reach your server.
- **Let's Encrypt issuance fails or issues the wrong certificate** — the
  ACME client validates against the real origin IP; the Cloudflare edge
  intercepts the request instead.
- **SPF/reverse-DNS alignment breaks** — receiving servers connect directly
  to the IP in your MX/A record, not through Cloudflare's edge.

`mailcow-manager dns-sync` actively checks the `proxied` flag on the mail
hostname's A record and **forces it back to DNS-only (grey cloud)** if it
finds it proxied, logging a warning when it has to fix this. The other
records it manages (MX, TXT, CNAMEs) are also created as DNS-only, since
none of them benefit from proxying and CNAME targets pointing at a
non-proxied mail host must not be proxied either.

## Verifying deliverability

After DNS propagates:

```bash
mailcow-manager dns-check                      # this repo's live verification
dig +short MX example.com
dig +short TXT example.com
dig +short TXT _dmarc.example.com
```

Then send a real test message to [mail-tester.com](https://www.mail-tester.com)
and aim for a 9-10/10 score before going live with real traffic.
