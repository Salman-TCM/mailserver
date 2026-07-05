#!/usr/bin/env bash
# mailcow-deploy — one-command production Mailcow installer for
# Ubuntu 22.04/24.04. See README.md and docs/INSTALL.md for details.
#
# Usage:
#   sudo ./install.sh                    interactive install
#   sudo ./install.sh --unattended       fully unattended (requires an
#                                         existing config file, or env vars)
#   sudo ./install.sh --reconfigure      re-run the config wizard first
#   sudo ./install.sh --skip-firewall    do not touch UFW
#   sudo ./install.sh --skip-fail2ban    do not touch Fail2Ban
#   sudo ./install.sh --skip-dns         do not generate/push DNS records

set -Eeuo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

for _arg in "$@"; do
    if [[ "${_arg}" == "-h" || "${_arg}" == "--help" ]]; then
        awk '/^#!/{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "${BASH_SOURCE[0]}"
        exit 0
    fi
done

# --- Vendor this repo to a stable location so mailcow-manager keeps
#     working after the original clone/tmp dir is deleted. -----------------
: "${DEPLOY_ROOT:=/opt/mailcow-deploy}"
if [[ "${SELF_DIR}" != "${DEPLOY_ROOT}" && -z "${MAILCOW_DEPLOY_VENDORED:-}" ]]; then
    if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
        echo "This installer must be run as root. Try: sudo $0 $*" >&2
        exit 1
    fi
    mkdir -p "${DEPLOY_ROOT}"
    if command -v rsync >/dev/null 2>&1; then
        rsync -a --delete --exclude '.git' "${SELF_DIR}/" "${DEPLOY_ROOT}/"
    else
        rm -rf "${DEPLOY_ROOT:?}"/*
        cp -a "${SELF_DIR}/." "${DEPLOY_ROOT}/"
    fi
    chmod +x "${DEPLOY_ROOT}"/install.sh "${DEPLOY_ROOT}"/uninstall.sh "${DEPLOY_ROOT}"/scripts/*.sh "${DEPLOY_ROOT}"/bin/* 2>/dev/null || true
    export MAILCOW_DEPLOY_VENDORED=1
    exec "${DEPLOY_ROOT}/install.sh" "$@"
fi

ROOT_DIR="${SELF_DIR}"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/os-check.sh"
source "${ROOT_DIR}/lib/config.sh"

trap_errors
require_root

SKIP_FIREWALL=0
SKIP_FAIL2BAN=0
SKIP_DNS=0
RECONFIGURE_FLAG=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --unattended) export UNATTENDED=1; shift ;;
        --reconfigure) RECONFIGURE_FLAG=1; export RECONFIGURE=1; shift ;;
        --skip-firewall) SKIP_FIREWALL=1; shift ;;
        --skip-fail2ban) SKIP_FAIL2BAN=1; shift ;;
        --skip-dns) SKIP_DNS=1; shift ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

ensure_dir "${STATE_DIR}"
ensure_dir "${LOG_DIR}"

install_cli() {
    log_step "Installing mailcow-manager CLI"
    chmod +x "${ROOT_DIR}/bin/mailcow-manager"
    ln -sf "${ROOT_DIR}/bin/mailcow-manager" "${CLI_BIN_PATH}"
    log_success "Installed: ${CLI_BIN_PATH} -> ${ROOT_DIR}/bin/mailcow-manager"
}

install_backup_timer() {
    log_step "Installing scheduled daily backup (systemd timer)"
    local svc="/etc/systemd/system/mailcow-backup.service"
    local timer="/etc/systemd/system/mailcow-backup.timer"

    sed "s#@@DEPLOY_ROOT@@#${ROOT_DIR}#g" "${ROOT_DIR}/config/systemd/mailcow-backup.service.template" >"${svc}"
    cp "${ROOT_DIR}/config/systemd/mailcow-backup.timer" "${timer}"

    systemctl daemon-reload
    systemctl enable --now mailcow-backup.timer >/dev/null 2>&1
    log_success "Daily backup timer enabled (03:00 local time). Check with: systemctl list-timers mailcow-backup.timer"
}

print_final_summary() {
    hr
    printf '%b%s%b\n' "${C_GREEN}${C_BOLD}" "Mailcow installation complete!" "${C_RESET}"
    hr
    printf '  Webmail / Admin UI:  %bhttps://%s%b\n' "${C_CYAN}" "${MAIL_HOSTNAME}" "${C_RESET}"
    printf '  Default login:       admin / moohoo  %b(change this immediately!)%b\n' "${C_YELLOW}" "${C_RESET}"
    printf '  Config file:         %s\n' "${CONFIG_FILE}"
    printf '  Mailcow directory:   %s\n' "${MAILCOW_DIR}"
    printf '  DNS records report:  %s\n' "${STATE_DIR}/dns/dns-records-latest.txt"
    printf '  Management CLI:      mailcow-manager --help\n'
    hr
    echo "Next steps:"
    echo "  1. Log in and change the default admin password."
    echo "  2. Add your mail domain(s) in the admin UI (or via API) and create mailboxes."
    echo "  3. Publish the DNS records shown above (or confirm Cloudflare sync succeeded)."
    echo "  4. Verify everything with: mailcow-manager health"
    echo "  5. Verify DNS with:        mailcow-manager dns-check"
    hr
}

main() {
    print_banner

    if ! config_exists || [[ "${RECONFIGURE_FLAG}" -eq 1 ]]; then
        if [[ -n "${UNATTENDED:-}" ]]; then
            die "No configuration exists and --unattended was given. Create ${CONFIG_FILE} first (see config/mailcow-deploy.conf.example) or run without --unattended."
        fi
        prompt_config
    else
        load_config
        set_config_defaults
        log_info "Using existing configuration at ${CONFIG_FILE} (use --reconfigure to change it)."
    fi

    validate_config || die "Configuration is invalid. Fix ${CONFIG_FILE} or run with --reconfigure."

    log_step "1/8 System requirement checks"
    "${ROOT_DIR}/scripts/00-preflight.sh"

    log_step "2/8 Docker installation"
    "${ROOT_DIR}/scripts/10-docker-install.sh"

    log_step "3/8 Mailcow installation"
    "${ROOT_DIR}/scripts/20-mailcow-install.sh"

    if [[ "${SKIP_FIREWALL}" -eq 0 ]]; then
        log_step "4/8 Firewall hardening"
        "${ROOT_DIR}/scripts/40-firewall-setup.sh"
    else
        log_info "4/8 Skipping firewall setup (--skip-firewall)"
    fi

    if [[ "${SKIP_FAIL2BAN}" -eq 0 ]]; then
        log_step "5/8 Fail2Ban hardening"
        "${ROOT_DIR}/scripts/50-fail2ban-setup.sh"
    else
        log_info "5/8 Skipping Fail2Ban setup (--skip-fail2ban)"
    fi

    log_step "6/8 TLS certificate"
    "${ROOT_DIR}/scripts/30-ssl-setup.sh" setup || true

    if [[ "${SKIP_DNS}" -eq 0 ]]; then
        log_step "7/8 DNS records"
        "${ROOT_DIR}/scripts/60-dns-generator.sh" generate || true
    else
        log_info "7/8 Skipping DNS record generation (--skip-dns)"
    fi

    log_step "8/8 Management tooling"
    install_cli
    install_backup_timer

    log_step "Final health check"
    "${ROOT_DIR}/scripts/health-check.sh" || log_warn "Some health checks failed — this is common immediately after install while containers finish warming up. Re-run: mailcow-manager health"

    print_final_summary
}

main "$@"
