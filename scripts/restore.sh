#!/usr/bin/env bash
# Restores a Mailcow backup produced by scripts/backup.sh, using Mailcow's
# own helper-scripts/backup_and_restore.sh restore path. Destructive —
# always confirms before touching live data.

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
BACKUP_ITEMS=(vmail crypt redis rspamd postfix mysql dovecot-metadata)

list_backups() {
    find "${BACKUP_DIR}" -maxdepth 1 -mindepth 1 -type d -name 'mailcow-*' 2>/dev/null | sort
}

usage() {
    cat <<EOF
Usage: $0 [backup-directory]

Without an argument, lists available backups under ${BACKUP_DIR} and
prompts you to choose one interactively.
EOF
}

main() {
    [[ -f "${HELPER}" ]] || die "Mailcow backup helper not found at ${HELPER}. Is Mailcow installed?"

    local target="${1:-}"
    if [[ -z "${target}" ]]; then
        mapfile -t backups < <(list_backups)
        (( ${#backups[@]} > 0 )) || die "No backups found under ${BACKUP_DIR}."

        hr
        echo "Available backups:"
        local i=1
        for b in "${backups[@]}"; do
            printf '  %2d) %s (%s)\n' "${i}" "$(basename "${b}")" "$(du -sh "${b}" 2>/dev/null | cut -f1)"
            ((i++))
        done
        hr
        local choice
        choice="$(ask "Select a backup to restore (number)" "${#backups[@]}")"
        target="${backups[$((choice - 1))]:-}"
        [[ -n "${target}" ]] || die "Invalid selection."
    fi

    [[ -d "${target}" ]] || die "Backup directory not found: ${target}"

    log_warn "This will OVERWRITE current Mailcow data (mailboxes, DB, DKIM keys, etc.) with the contents of:"
    log_warn "  ${target}"
    confirm "Are you absolutely sure you want to restore this backup?" n || die "Aborted by user."

    log_step "Stopping Mailcow before restore"
    (cd "${MAILCOW_DIR}" && docker compose down)

    log_step "Restoring from ${target}"
    (
        cd "${MAILCOW_DIR}"
        export MAILCOW_BACKUP_LOCATION="${BACKUP_DIR}"
        bash "${HELPER}" restore "${target}" "${BACKUP_ITEMS[@]}"
    )

    log_step "Starting Mailcow"
    (cd "${MAILCOW_DIR}" && docker compose up -d)

    log_success "Restore complete. Run 'mailcow-manager health' to verify the stack."
}

main "$@"
