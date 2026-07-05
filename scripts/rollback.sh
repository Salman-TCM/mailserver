#!/usr/bin/env bash
# Reverts Mailcow to the state recorded by scripts/update.sh just before a
# given update: the git commit and mailcow.conf as they were beforehand.
# Does NOT restore mailbox/database data by default — pass --with-data to
# also restore the data backup taken right before that update.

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

UPDATES_DIR="${STATE_DIR}/updates"

usage() {
    cat <<EOF
Usage: $0 [snapshot-id] [--with-data]

Without a snapshot-id, rolls back to the most recent recorded update
snapshot. List snapshots with: ls ${UPDATES_DIR}
EOF
}

main() {
    local snapshot_id="" with_data=0
    for arg in "$@"; do
        case "${arg}" in
            --with-data) with_data=1 ;;
            -h|--help) usage; exit 0 ;;
            *) snapshot_id="${arg}" ;;
        esac
    done

    [[ -d "${UPDATES_DIR}" ]] || die "No update snapshots found in ${UPDATES_DIR}."

    if [[ -z "${snapshot_id}" ]]; then
        snapshot_id="$(ls -1 "${UPDATES_DIR}" | sort | tail -n1)"
        [[ -n "${snapshot_id}" ]] || die "No update snapshots available to roll back to."
        log_info "No snapshot specified — using the most recent: ${snapshot_id}"
    fi

    local snapshot_dir="${UPDATES_DIR}/${snapshot_id}"
    [[ -d "${snapshot_dir}" ]] || die "Snapshot not found: ${snapshot_dir}"

    local commit_before
    commit_before="$(cat "${snapshot_dir}/commit_before")"
    log_warn "This will roll Mailcow's code/config back to commit ${commit_before:0:12} (snapshot ${snapshot_id})."
    [[ "${with_data}" -eq 1 ]] && log_warn "It will ALSO restore mailbox/database data from the backup taken at that time."
    confirm "Proceed with rollback?" n || die "Aborted by user."

    log_step "Stopping Mailcow"
    (cd "${MAILCOW_DIR}" && docker compose down)

    log_step "Reverting code and configuration"
    git -C "${MAILCOW_DIR}" checkout "${commit_before}"
    cp "${snapshot_dir}/mailcow.conf.bak" "${MAILCOW_DIR}/mailcow.conf"

    if [[ "${with_data}" -eq 1 ]]; then
        local backup_dir
        backup_dir="$(cat "${snapshot_dir}/backup_dir" 2>/dev/null || true)"
        if [[ -n "${backup_dir}" && -d "${backup_dir}" ]]; then
            "${ROOT_DIR}/scripts/restore.sh" "${backup_dir}"
        else
            log_warn "No data backup recorded for this snapshot — skipping data restore."
        fi
    fi

    log_step "Starting Mailcow"
    (cd "${MAILCOW_DIR}" && docker compose pull --quiet && docker compose up -d)

    log_success "Rollback to ${commit_before:0:12} complete."
    "${ROOT_DIR}/scripts/health-check.sh" || true
}

main "$@"
