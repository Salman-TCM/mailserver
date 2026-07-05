#!/usr/bin/env bash
# Mailcow manages Let's Encrypt itself via the acme-mailcow sidecar
# container. This script waits for the first certificate to be issued,
# verifies it, and exposes a standalone `ssl-check` mode for the CLI.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/config.sh"

trap_errors
load_config || die "No configuration found. Run install.sh first."

CERT_PATH="${MAILCOW_DIR}/data/assets/ssl/cert.pem"

wait_for_certificate() {
    log_step "Waiting for Let's Encrypt certificate issuance for ${MAIL_HOSTNAME}"
    log_info "Make sure DNS for ${MAIL_HOSTNAME} already points at this server's public IP, or issuance will fail/retry."

    local timeout=420 elapsed=0
    while (( elapsed < timeout )); do
        if [[ -f "${CERT_PATH}" ]]; then
            local issuer
            issuer="$(openssl x509 -in "${CERT_PATH}" -noout -issuer 2>/dev/null || true)"
            if [[ "${issuer}" != *"mailcow"* ]]; then
                log_success "Certificate found and does not look self-signed."
                return 0
            fi
        fi
        sleep 10
        elapsed=$((elapsed + 10))
        log_debug "Still waiting for certificate... (${elapsed}s/${timeout}s)"
    done

    log_warn "Certificate not confirmed within ${timeout}s. Mailcow's acme container retries automatically."
    log_warn "Check progress with: docker compose -f ${MAILCOW_DIR}/docker-compose.yml logs acme-mailcow"
    return 1
}

check_cert_expiry() {
    [[ -f "${CERT_PATH}" ]] || { log_warn "No certificate present at ${CERT_PATH} yet."; return 1; }

    local end_date epoch_end epoch_now days_left
    end_date="$(openssl x509 -in "${CERT_PATH}" -noout -enddate | cut -d= -f2)"
    epoch_end="$(date -d "${end_date}" +%s 2>/dev/null || echo 0)"
    epoch_now="$(date +%s)"
    days_left=$(( (epoch_end - epoch_now) / 86400 ))

    local subject issuer
    subject="$(openssl x509 -in "${CERT_PATH}" -noout -subject | sed 's/subject=//')"
    issuer="$(openssl x509 -in "${CERT_PATH}" -noout -issuer | sed 's/issuer=//')"

    printf '  %-18s %s\n' "Subject:" "${subject}"
    printf '  %-18s %s\n' "Issuer:" "${issuer}"
    printf '  %-18s %s days\n' "Expires in:" "${days_left}"

    if (( days_left < 0 )); then
        log_error "Certificate has EXPIRED."
        return 1
    elif (( days_left < 14 )); then
        log_warn "Certificate expires soon (${days_left} days)."
    else
        log_success "Certificate valid for ${days_left} more days."
    fi
    return 0
}

check_live_endpoint() {
    log_info "Probing https://${MAIL_HOSTNAME} ..."
    local http_code
    http_code="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 "https://${MAIL_HOSTNAME}" 2>/dev/null)"
    http_code="${http_code:-000}"
    if [[ "${http_code}" =~ ^(200|301|302)$ ]]; then
        log_success "HTTPS endpoint responded with ${http_code}."
    else
        log_warn "HTTPS endpoint returned ${http_code}. It may still be starting up."
    fi
}

main() {
    case "${1:-setup}" in
        setup)
            wait_for_certificate || true
            check_cert_expiry || true
            check_live_endpoint
            ;;
        check)
            hr
            check_cert_expiry || true
            check_live_endpoint
            hr
            ;;
        *)
            die "Usage: $0 [setup|check]"
            ;;
    esac
}

main "$@"
