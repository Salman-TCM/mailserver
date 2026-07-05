#!/usr/bin/env bash
# Clone (or update), configure, and start mailcow-dockerized. Idempotent:
# reruns detect an existing checkout/config and skip regenerating it unless
# RECONFIGURE=1 is set.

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

set_conf_value() {
    # set_conf_value KEY VALUE — updates or appends KEY=VALUE in mailcow.conf
    local key="$1" value="$2" file="${MAILCOW_DIR}/mailcow.conf"
    if grep -q "^${key}=" "${file}" 2>/dev/null; then
        sed -i "s|^${key}=.*|${key}=${value}|" "${file}"
    else
        echo "${key}=${value}" >>"${file}"
    fi
}

clone_or_update_mailcow() {
    if [[ -d "${MAILCOW_DIR}/.git" ]]; then
        log_success "Mailcow checkout already present at ${MAILCOW_DIR}"
    else
        log_step "Cloning mailcow-dockerized into ${MAILCOW_DIR}"
        ensure_dir "$(dirname "${MAILCOW_DIR}")"
        git clone --branch "${MAILCOW_BRANCH}" --depth 1 "${MAILCOW_REPO_URL}" "${MAILCOW_DIR}"
    fi
}

generate_mailcow_config() {
    cd "${MAILCOW_DIR}"
    if [[ -f mailcow.conf && -z "${RECONFIGURE:-}" ]]; then
        log_success "mailcow.conf already exists — skipping generation (set RECONFIGURE=1 to force)."
        return 0
    fi

    log_step "Generating mailcow.conf for ${MAIL_HOSTNAME}"
    [[ -f mailcow.conf ]] && cp mailcow.conf "mailcow.conf.bak.$(timestamp)"

    # generate_config.sh honors these env vars for a fully unattended run.
    export MAILCOW_HOSTNAME="${MAIL_HOSTNAME}"
    export MAILCOW_TZ="${TIMEZONE}"
    ./generate_config.sh
    unset MAILCOW_HOSTNAME MAILCOW_TZ

    [[ -f mailcow.conf ]] || die "generate_config.sh did not produce mailcow.conf"
    log_success "mailcow.conf generated."
}

apply_overrides() {
    log_step "Applying mailcow-deploy overrides to mailcow.conf"
    cd "${MAILCOW_DIR}"

    set_conf_value "HTTP_PORT" "${HTTP_PORT}"
    set_conf_value "HTTP_BIND" "0.0.0.0"
    set_conf_value "HTTPS_PORT" "${HTTPS_PORT}"
    set_conf_value "HTTPS_BIND" "0.0.0.0"
    set_conf_value "SKIP_LETS_ENCRYPT" "n"
    set_conf_value "SKIP_CLAMD" "n"
    set_conf_value "SKIP_SOLR" "y"
    set_conf_value "USE_WATCHDOG" "y"
    set_conf_value "WATCHDOG_NOTIFY_EMAIL" "${ADMIN_EMAIL}"
    set_conf_value "MAILCOW_PASS_SCHEME" "BLF-CRYPT"
    set_conf_value "TZ" "${TIMEZONE}"

    local domains=("${MAIL_DOMAIN}")
    if [[ -n "${ADDITIONAL_DOMAINS}" ]]; then
        IFS=',' read -ra extra <<<"${ADDITIONAL_DOMAINS}"
        domains+=("${extra[@]}")
    fi
    local san_list=""
    for d in "${domains[@]}"; do
        d="$(echo "${d}" | xargs)"
        [[ -z "${d}" ]] && continue
        san_list+="autodiscover.${d},autoconfig.${d},"
    done
    san_list="${san_list%,}"
    set_conf_value "ADDITIONAL_SAN" "${san_list}"

    log_success "Overrides applied (HTTP=${HTTP_PORT}, HTTPS=${HTTPS_PORT}, SAN=${san_list})"
}

pull_and_start() {
    log_step "Pulling Mailcow container images (this can take a few minutes)"
    cd "${MAILCOW_DIR}"
    docker compose pull --quiet

    log_step "Starting Mailcow stack"
    docker compose up -d

    log_info "Waiting for containers to become healthy..."
    local timeout=300 elapsed=0
    while (( elapsed < timeout )); do
        local unhealthy
        unhealthy="$(docker compose ps --format '{{.Name}} {{.Status}}' 2>/dev/null | grep -Ec 'starting|unhealthy' || true)"
        local total
        total="$(docker compose ps --format '{{.Name}}' 2>/dev/null | wc -l)"
        if [[ "${unhealthy}" -eq 0 && "${total}" -gt 0 ]]; then
            log_success "All ${total} Mailcow containers are up."
            return 0
        fi
        sleep 5
        elapsed=$((elapsed + 5))
    done
    log_warn "Containers are still settling after ${timeout}s. Check 'docker compose ps' in ${MAILCOW_DIR}."
}

main() {
    ensure_dir "${STATE_DIR}"
    log_step "Installing Mailcow"
    clone_or_update_mailcow
    generate_mailcow_config
    apply_overrides
    pull_and_start
    echo "${MAILCOW_DIR}" >"${STATE_DIR}/mailcow_dir"
}

main "$@"
