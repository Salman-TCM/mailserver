#!/usr/bin/env bash
# Comprehensive health check suitable for interactive use, cron, or
# external monitoring (--json). Exits non-zero if any critical check
# fails.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/config.sh"

load_config || die "No configuration found. Run install.sh first."

JSON_MODE=0
[[ "${1:-}" == "--json" ]] && JSON_MODE=1

declare -a RESULTS=()
CRITICAL_FAIL=0

record() {
    # record NAME STATUS(ok|warn|fail) MESSAGE
    RESULTS+=("$1|$2|$3")
    [[ "$2" == "fail" ]] && CRITICAL_FAIL=1
    if [[ "${JSON_MODE}" -eq 0 ]]; then
        case "$2" in
            ok)   log_success "$1: $3" ;;
            warn) log_warn "$1: $3" ;;
            fail) log_error "$1: $3" ;;
        esac
    fi
}

check_docker_daemon() {
    if systemctl is-active --quiet docker; then
        record "docker-daemon" ok "running"
    else
        record "docker-daemon" fail "not running"
    fi
}

check_containers() {
    [[ -f "${MAILCOW_DIR}/docker-compose.yml" ]] || { record "containers" fail "mailcow-dockerized not found at ${MAILCOW_DIR}"; return; }
    local ps_out total unhealthy
    ps_out="$(cd "${MAILCOW_DIR}" && docker compose ps --format '{{.Name}}\t{{.Status}}' 2>/dev/null)"
    total="$(echo "${ps_out}" | grep -c . || true)"
    unhealthy="$(echo "${ps_out}" | grep -Ec 'unhealthy|Exit|exited|restarting' || true)"
    if [[ "${total}" -eq 0 ]]; then
        record "containers" fail "no containers found — is the stack started?"
    elif [[ "${unhealthy}" -gt 0 ]]; then
        record "containers" fail "${unhealthy}/${total} containers unhealthy or restarting"
    else
        record "containers" ok "${total} containers running"
    fi
}

check_disk_space() {
    local avail_pct
    avail_pct="$(df --output=pcent "${MAILCOW_DIR}" 2>/dev/null | tail -n1 | tr -dc '0-9')"
    avail_pct="${avail_pct:-0}"
    if (( avail_pct >= 95 )); then
        record "disk-space" fail "${avail_pct}% used on $(dirname "${MAILCOW_DIR}")"
    elif (( avail_pct >= 85 )); then
        record "disk-space" warn "${avail_pct}% used on $(dirname "${MAILCOW_DIR}")"
    else
        record "disk-space" ok "${avail_pct}% used"
    fi
}

check_cert_expiry() {
    local cert="${MAILCOW_DIR}/data/assets/ssl/cert.pem"
    [[ -f "${cert}" ]] || { record "tls-cert" warn "no certificate present yet"; return; }
    local end_date epoch_end epoch_now days_left
    end_date="$(openssl x509 -in "${cert}" -noout -enddate | cut -d= -f2)"
    epoch_end="$(date -d "${end_date}" +%s 2>/dev/null || echo 0)"
    epoch_now="$(date +%s)"
    days_left=$(( (epoch_end - epoch_now) / 86400 ))
    if (( days_left < 0 )); then
        record "tls-cert" fail "certificate expired ${days_left#-} days ago"
    elif (( days_left < 14 )); then
        record "tls-cert" warn "expires in ${days_left} days"
    else
        record "tls-cert" ok "expires in ${days_left} days"
    fi
}

check_web_ui() {
    local code
    # Test via localhost to avoid hairpin NAT issues on cloud instances.
    # Pass the hostname in SNI/Host so the TLS cert and vhost routing work correctly.
    code="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 \
        --resolve "${MAIL_HOSTNAME}:443:127.0.0.1" \
        "https://${MAIL_HOSTNAME}" 2>/dev/null)"
    code="${code:-000}"
    if [[ "${code}" =~ ^(200|301|302)$ ]]; then
        record "web-ui" ok "https://${MAIL_HOSTNAME} responded ${code}"
    else
        record "web-ui" fail "https://${MAIL_HOSTNAME} responded ${code}"
    fi
}

check_smtp_port() {
    if timeout 5 bash -c "echo > /dev/tcp/127.0.0.1/25" 2>/dev/null; then
        record "smtp-port" ok "port 25 accepting connections"
    else
        record "smtp-port" fail "port 25 not reachable locally"
    fi
}

check_mysql() {
    local out
    out="$(cd "${MAILCOW_DIR}" && docker compose exec -T mysql-mailcow mysqladmin ping -uroot -p"$(grep -oP '(?<=^DBROOT=).*' mailcow.conf)" 2>&1 || true)"
    if [[ "${out}" == *"mysqld is alive"* ]]; then
        record "mysql" ok "database responding"
    else
        record "mysql" fail "database not responding"
    fi
}

check_mail_queue() {
    local qsize
    qsize="$(cd "${MAILCOW_DIR}" && docker compose exec -T postfix-mailcow mailq 2>/dev/null | grep -c '^[A-F0-9]' || true)"
    qsize="${qsize:-0}"
    if (( qsize > 500 )); then
        record "mail-queue" warn "${qsize} messages queued (unusually high)"
    else
        record "mail-queue" ok "${qsize} messages queued"
    fi
}

check_last_backup() {
    local manifest="${STATE_DIR}/backups.log"
    [[ -f "${manifest}" ]] || { record "last-backup" warn "no backup has been taken yet"; return; }
    local last_ts now age_hours
    last_ts="$(tail -n1 "${manifest}" | cut -f1)"
    now="$(date +%s)"
    age_hours=$(( (now - $(date -d "${last_ts}" +%s 2>/dev/null || echo "${now}")) / 3600 ))
    if (( age_hours > 48 )); then
        record "last-backup" warn "last backup was ${age_hours}h ago"
    else
        record "last-backup" ok "last backup ${age_hours}h ago"
    fi
}

print_json() {
    printf '{"host":"%s","checks":[' "${MAIL_HOSTNAME}"
    local first=1
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r name status msg <<<"${r}"
        [[ "${first}" -eq 0 ]] && printf ','
        printf '{"name":"%s","status":"%s","message":"%s"}' "${name}" "${status}" "${msg}"
        first=0
    done
    printf ']}\n'
}

main() {
    [[ "${JSON_MODE}" -eq 0 ]] && { log_step "Mailcow health check"; }
    check_docker_daemon
    check_containers
    check_disk_space
    check_cert_expiry
    check_web_ui
    check_smtp_port
    check_mysql
    check_mail_queue
    check_last_backup

    if [[ "${JSON_MODE}" -eq 1 ]]; then
        print_json
    else
        hr
        [[ "${CRITICAL_FAIL}" -eq 0 ]] && log_success "Overall status: HEALTHY" || log_error "Overall status: DEGRADED"
    fi

    exit "${CRITICAL_FAIL}"
}

main "$@"
