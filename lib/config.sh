#!/usr/bin/env bash
# Load, validate, and interactively build the mailcow-deploy configuration
# file. The config is a plain KEY=VALUE shell-sourceable file so every
# script in this repo can consume it identically.

CONFIG_KEYS=(
    MAIL_HOSTNAME MAIL_DOMAIN ADDITIONAL_DOMAINS TIMEZONE ADMIN_EMAIL
    SSH_PORT ENABLE_UFW ENABLE_FAIL2BAN DNS_PROVIDER CF_API_TOKEN
    CF_ZONE_NAME MAILCOW_API_KEY HTTP_PORT HTTPS_PORT
    BACKUP_RETENTION_DAYS BACKUP_DIR MAILCOW_DIR SPF_POLICY DMARC_POLICY
    REMOTE_BACKUP_CMD
)

config_exists() { [[ -f "${CONFIG_FILE}" ]]; }

load_config() {
    if config_exists; then
        # shellcheck disable=SC1090
        source "${CONFIG_FILE}"
        # Backfills any keys missing from a hand-edited or older config file
        # so scripts running under `set -u` never hit an unbound variable.
        set_config_defaults
        log_debug "Loaded configuration from ${CONFIG_FILE}"
        return 0
    fi
    return 1
}

save_config() {
    ensure_dir "${CONFIG_DIR}" root 0750
    local tmp
    tmp="$(mktemp)"
    {
        echo "# mailcow-deploy configuration — generated $(date -Iseconds)"
        echo "# Edit with 'mailcow-manager configure' or by hand, then rerun install/update."
        for key in "${CONFIG_KEYS[@]}"; do
            printf '%s=%q\n' "${key}" "${!key:-}"
        done
    } >"${tmp}"
    install -m 0640 -o root -g root "${tmp}" "${CONFIG_FILE}"
    rm -f "${tmp}"
    log_success "Configuration saved to ${CONFIG_FILE}"
}

set_config_defaults() {
    : "${TIMEZONE:=UTC}"
    : "${SSH_PORT:=$(detect_ssh_port)}"
    : "${ENABLE_UFW:=yes}"
    : "${ENABLE_FAIL2BAN:=yes}"
    : "${DNS_PROVIDER:=manual}"
    : "${HTTP_PORT:=80}"
    : "${HTTPS_PORT:=443}"
    : "${BACKUP_RETENTION_DAYS:=7}"
    : "${BACKUP_DIR:=/var/backups/mailcow}"
    : "${MAILCOW_DIR:=/opt/mailcow-dockerized}"
    : "${SPF_POLICY:=~all}"
    : "${DMARC_POLICY:=quarantine}"
    : "${ADDITIONAL_DOMAINS:=}"
    : "${CF_API_TOKEN:=}"
    : "${CF_ZONE_NAME:=}"
    : "${MAILCOW_API_KEY:=}"
    # Advanced/optional — not prompted by the interactive wizard, edit
    # ${CONFIG_FILE} by hand. E.g. REMOTE_BACKUP_CMD='rclone sync "$BACKUP_PATH" remote:mailcow-backups'
    : "${REMOTE_BACKUP_CMD:=}"
}

validate_config() {
    local ok=1
    is_valid_domain "${MAIL_HOSTNAME}" || { log_error "Invalid mail hostname: ${MAIL_HOSTNAME}"; ok=0; }
    is_valid_domain "${MAIL_DOMAIN}" || { log_error "Invalid mail domain: ${MAIL_DOMAIN}"; ok=0; }
    is_valid_email "${ADMIN_EMAIL}" || { log_error "Invalid admin email: ${ADMIN_EMAIL}"; ok=0; }
    if [[ "${MAIL_HOSTNAME}" == "${MAIL_DOMAIN}" ]]; then
        log_error "MAIL_HOSTNAME must be a subdomain of MAIL_DOMAIN (e.g. mail.${MAIL_DOMAIN}), not the bare domain."
        ok=0
    fi
    case "${DNS_PROVIDER}" in
        manual|cloudflare) ;;
        *) log_error "DNS_PROVIDER must be 'manual' or 'cloudflare'"; ok=0 ;;
    esac
    if [[ "${DNS_PROVIDER}" == "cloudflare" ]]; then
        [[ -n "${CF_API_TOKEN}" ]] || { log_error "CF_API_TOKEN is required when DNS_PROVIDER=cloudflare"; ok=0; }
        [[ -n "${CF_ZONE_NAME}" ]] || { log_error "CF_ZONE_NAME is required when DNS_PROVIDER=cloudflare"; ok=0; }
    fi
    [[ "${ok}" -eq 1 ]]
}

print_config_summary() {
    hr
    printf '%b%s%b\n' "${C_BOLD}" "Configuration Summary" "${C_RESET}"
    hr
    printf '  %-22s %s\n' "Mail hostname:"   "${MAIL_HOSTNAME}"
    printf '  %-22s %s\n' "Mail domain:"     "${MAIL_DOMAIN}"
    [[ -n "${ADDITIONAL_DOMAINS}" ]] && printf '  %-22s %s\n' "Additional domains:" "${ADDITIONAL_DOMAINS}"
    printf '  %-22s %s\n' "Timezone:"        "${TIMEZONE}"
    printf '  %-22s %s\n' "Admin email:"     "${ADMIN_EMAIL}"
    printf '  %-22s %s\n' "SSH port:"        "${SSH_PORT}"
    printf '  %-22s %s\n' "UFW firewall:"    "${ENABLE_UFW}"
    printf '  %-22s %s\n' "Fail2Ban:"        "${ENABLE_FAIL2BAN}"
    printf '  %-22s %s\n' "DNS provider:"    "${DNS_PROVIDER}"
    printf '  %-22s %s\n' "Mailcow directory:" "${MAILCOW_DIR}"
    printf '  %-22s %s\n' "Backup directory:" "${BACKUP_DIR}"
    hr
}

prompt_config() {
    print_banner
    log_info "Interactive setup — press Enter to accept defaults shown in [brackets]."
    hr

    load_config || true
    set_config_defaults

    MAIL_HOSTNAME="$(ask "Mail server hostname (FQDN, e.g. mail.example.com)" "${MAIL_HOSTNAME:-}")"
    while ! is_valid_domain "${MAIL_HOSTNAME}"; do
        log_warn "That doesn't look like a valid FQDN."
        MAIL_HOSTNAME="$(ask "Mail server hostname (FQDN, e.g. mail.example.com)" "")"
    done

    local guessed_domain="${MAIL_DOMAIN:-${MAIL_HOSTNAME#*.}}"
    MAIL_DOMAIN="$(ask "Primary mail domain (e.g. example.com)" "${guessed_domain}")"
    while ! is_valid_domain "${MAIL_DOMAIN}"; do
        log_warn "That doesn't look like a valid domain."
        MAIL_DOMAIN="$(ask "Primary mail domain" "")"
    done

    ADDITIONAL_DOMAINS="$(ask "Additional domains to host (comma separated, optional)" "${ADDITIONAL_DOMAINS}")"

    TIMEZONE="$(ask "Timezone (tz database name)" "${TIMEZONE}")"

    ADMIN_EMAIL="$(ask "Administrator email (Let's Encrypt + alerts)" "${ADMIN_EMAIL:-}")"
    while ! is_valid_email "${ADMIN_EMAIL}"; do
        log_warn "That doesn't look like a valid email address."
        ADMIN_EMAIL="$(ask "Administrator email" "")"
    done

    SSH_PORT="$(ask "SSH port (kept open in the firewall)" "${SSH_PORT}")"

    confirm "Enable UFW firewall hardening?" "$( [[ "${ENABLE_UFW}" == yes ]] && echo y || echo n )" && ENABLE_UFW=yes || ENABLE_UFW=no
    confirm "Enable Fail2Ban intrusion prevention?" "$( [[ "${ENABLE_FAIL2BAN}" == yes ]] && echo y || echo n )" && ENABLE_FAIL2BAN=yes || ENABLE_FAIL2BAN=no

    if confirm "Manage DNS automatically via Cloudflare?" "$( [[ "${DNS_PROVIDER}" == cloudflare ]] && echo y || echo n )"; then
        DNS_PROVIDER="cloudflare"
        CF_API_TOKEN="$(ask_secret "Cloudflare API token (Zone.DNS edit permission)")"
        CF_ZONE_NAME="$(ask "Cloudflare zone name (e.g. example.com)" "${MAIL_DOMAIN}")"
    else
        DNS_PROVIDER="manual"
    fi

    MAILCOW_DIR="$(ask "Directory to install Mailcow into" "${MAILCOW_DIR}")"
    BACKUP_DIR="$(ask "Backup storage directory" "${BACKUP_DIR}")"
    BACKUP_RETENTION_DAYS="$(ask "Backup retention (days)" "${BACKUP_RETENTION_DAYS}")"

    echo
    print_config_summary
    if ! confirm "Proceed with this configuration?" y; then
        die "Aborted by user."
    fi

    save_config
}
