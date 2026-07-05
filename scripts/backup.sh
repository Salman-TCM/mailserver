#!/usr/bin/env bash
# Wraps Mailcow's own helper-scripts/backup_and_restore.sh (the
# officially supported backup mechanism) with retention pruning, a backup
# manifest log, and an optional off-site copy hook.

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

HELPER="${MAILCOW_DIR}/helper-scripts/backup_and_restore.sh"
MANIFEST="${STATE_DIR}/backups.log"
BACKUP_ITEMS=(vmail crypt redis rspamd postfix mysql dovecot-metadata)

main() {
    [[ -x "${HELPER}" || -f "${HELPER}" ]] || die "Mailcow backup helper not found at ${HELPER}. Is Mailcow installed?"

    ensure_dir "${BACKUP_DIR}"
    ensure_dir "${STATE_DIR}"

    log_step "Backing up Mailcow to ${BACKUP_DIR}"
    local start_ts before_dirs after_dirs new_dir
    start_ts="$(date -Iseconds)"
    before_dirs="$(find "${BACKUP_DIR}" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sort)"

    (
        cd "${MAILCOW_DIR}"
        export MAILCOW_BACKUP_LOCATION="${BACKUP_DIR}"
        bash "${HELPER}" backup "${BACKUP_ITEMS[@]}" --delete-days "${BACKUP_RETENTION_DAYS}"
    )

    after_dirs="$(find "${BACKUP_DIR}" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | sort)"
    new_dir="$(comm -13 <(echo "${before_dirs}") <(echo "${after_dirs}") | head -n1)"

    local size=""
    [[ -n "${new_dir}" ]] && size="$(du -sh "${new_dir}" 2>/dev/null | cut -f1)"

    printf '%s\tOK\t%s\t%s\n' "${start_ts}" "${new_dir:-unknown}" "${size:-unknown}" >>"${MANIFEST}"
    log_success "Backup complete: ${new_dir:-${BACKUP_DIR}} (${size:-size unknown})"

    if [[ -n "${REMOTE_BACKUP_CMD}" && -n "${new_dir}" ]]; then
        log_step "Running off-site backup copy hook"
        if BACKUP_PATH="${new_dir}" bash -c "${REMOTE_BACKUP_CMD}"; then
            log_success "Off-site copy completed."
        else
            log_warn "Off-site copy command failed — local backup is still intact at ${new_dir}."
        fi
    fi

    log_info "Retention: backups older than ${BACKUP_RETENTION_DAYS} days are pruned automatically by Mailcow's helper script."
}

main "$@"
