#!/usr/bin/env bash
# Tears down the Mailcow stack and the mailcow-deploy tooling around it.
# Destructive — requires explicit confirmation at each irreversible step.
# Backups under BACKUP_DIR are preserved by default.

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

main() {
    load_config || log_warn "No configuration file found — proceeding with best-effort cleanup only."

    print_banner
    log_warn "This will stop and remove the Mailcow stack from this server."
    confirm "Continue with uninstall?" n || die "Aborted by user."

    if [[ -n "${MAILCOW_DIR:-}" && -f "${MAILCOW_DIR}/docker-compose.yml" ]]; then
        if confirm "Take a final backup before removing anything?" y; then
            "${SCRIPT_DIR}/backup.sh" || log_warn "Backup failed — continuing anyway."
        fi

        local remove_flags=(--remove-orphans)
        if confirm "Also DELETE all Mailcow data volumes (mailboxes, database)? This is IRREVERSIBLE." n; then
            remove_flags=(-v --remove-orphans)
        fi
        log_step "Stopping and removing containers"
        (cd "${MAILCOW_DIR}" && docker compose down "${remove_flags[@]}")

        if confirm "Delete the Mailcow directory (${MAILCOW_DIR})?" n; then
            rm -rf "${MAILCOW_DIR}"
            log_success "Removed ${MAILCOW_DIR}"
        fi
    else
        log_info "No Mailcow installation detected at ${MAILCOW_DIR:-unset}."
    fi

    if command_exists ufw && [[ -n "${HTTP_PORT:-}" ]]; then
        confirm "Remove the UFW rules mailcow-deploy added (mail + web ports)?" n && {
            for port in 25 465 587 110 995 143 993 4190 "${HTTP_PORT}" "${HTTPS_PORT}"; do
                ufw delete allow "${port}/tcp" >/dev/null 2>&1 || true
            done
            log_success "Removed mail/web UFW rules (SSH rule left intact)."
        }
    fi

    if [[ -f /etc/fail2ban/jail.d/mailcow-deploy.local ]]; then
        confirm "Remove the Fail2Ban jail mailcow-deploy created?" n && {
            rm -f /etc/fail2ban/jail.d/mailcow-deploy.local
            systemctl restart fail2ban 2>/dev/null || true
            log_success "Removed Fail2Ban jail config."
        }
    fi

    if [[ -f /etc/systemd/system/mailcow-backup.timer ]]; then
        confirm "Remove the scheduled backup timer?" y && {
            systemctl disable --now mailcow-backup.timer >/dev/null 2>&1 || true
            rm -f /etc/systemd/system/mailcow-backup.timer /etc/systemd/system/mailcow-backup.service
            systemctl daemon-reload
            log_success "Removed backup timer."
        }
    fi

    if [[ -f "${CLI_BIN_PATH}" ]]; then
        confirm "Remove the mailcow-manager CLI (${CLI_BIN_PATH})?" y && rm -f "${CLI_BIN_PATH}"
    fi

    confirm "Remove mailcow-deploy configuration and state (${CONFIG_DIR}, ${STATE_DIR})? Backups in ${BACKUP_DIR:-/var/backups/mailcow} are kept regardless." n && {
        rm -rf "${CONFIG_DIR}" "${STATE_DIR}"
        log_success "Removed configuration and state directories."
    }

    if confirm "Remove the mailcow-deploy tooling itself (${DEPLOY_ROOT})?" n; then
        log_info "Removing ${DEPLOY_ROOT} in the background after this process exits..."
        nohup bash -c "sleep 1 && rm -rf '${DEPLOY_ROOT}'" >/dev/null 2>&1 &
    fi

    log_success "Uninstall complete."
}

main "$@"
