#!/usr/bin/env bash
# Idempotent UFW hardening: default-deny inbound, rate-limited SSH, and the
# exact set of ports Mailcow needs (SMTP, submission, IMAP/POP3(S), Sieve,
# HTTP/HTTPS).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/config.sh"

trap_errors
require_root
load_config || die "No configuration found. Run install.sh first."

MAIL_TCP_PORTS=(25 465 587 110 995 143 993 4190)
WEB_TCP_PORTS=("${HTTP_PORT:-80}" "${HTTPS_PORT:-443}")

main() {
    if [[ "${ENABLE_UFW}" != "yes" ]]; then
        log_info "UFW hardening disabled in configuration — skipping."
        return 0
    fi

    log_step "Configuring UFW firewall"

    command_exists ufw || { apt-get update -qq; apt-get install -y -qq ufw >/dev/null; }

    ufw --force default deny incoming >/dev/null
    ufw --force default allow outgoing >/dev/null

    if ! ufw status | grep -q "${SSH_PORT}/tcp"; then
        ufw limit "${SSH_PORT}/tcp" comment 'SSH (rate-limited)' >/dev/null
        log_success "Allowed SSH on port ${SSH_PORT} (rate-limited)."
    fi

    for port in "${MAIL_TCP_PORTS[@]}"; do
        ufw allow "${port}/tcp" comment 'Mailcow mail service' >/dev/null
    done
    log_success "Allowed mail ports: ${MAIL_TCP_PORTS[*]}"

    for port in "${WEB_TCP_PORTS[@]}"; do
        ufw allow "${port}/tcp" comment 'Mailcow web UI / ACME' >/dev/null
    done
    log_success "Allowed web ports: ${WEB_TCP_PORTS[*]}"

    ufw --force enable >/dev/null
    log_success "UFW is enabled."

    hr
    ufw status verbose
    hr
}

main "$@"
