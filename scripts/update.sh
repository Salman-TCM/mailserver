#!/usr/bin/env bash
# Safely updates Mailcow: takes a full backup, snapshots the current git
# commit and mailcow.conf so scripts/rollback.sh can undo the update, then
# runs Mailcow's own official update.sh.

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

main() {
    [[ -d "${MAILCOW_DIR}/.git" ]] || die "Mailcow not found at ${MAILCOW_DIR}."

    log_step "Pre-update backup"
    "${SCRIPT_DIR}/backup.sh"
    local last_backup
    last_backup="$(tail -n1 "${STATE_DIR}/backups.log" 2>/dev/null | cut -f3)"

    local snapshot_id snapshot_dir before_commit
    snapshot_id="$(timestamp)"
    snapshot_dir="${UPDATES_DIR}/${snapshot_id}"
    ensure_dir "${snapshot_dir}"

    before_commit="$(git -C "${MAILCOW_DIR}" rev-parse HEAD)"
    echo "${before_commit}" >"${snapshot_dir}/commit_before"
    cp "${MAILCOW_DIR}/mailcow.conf" "${snapshot_dir}/mailcow.conf.bak"
    echo "${last_backup:-unknown}" >"${snapshot_dir}/backup_dir"
    log_info "Rollback point recorded: ${snapshot_id} (commit ${before_commit:0:12})"

    log_step "Running Mailcow's official updater"
    cd "${MAILCOW_DIR}"
    if [[ -n "${UNATTENDED:-}" ]]; then
        log_warn "Running unattended — auto-confirming update.sh prompts with defaults."
        yes "" | timeout 1800 ./update.sh || die "Mailcow update failed. Roll back with: mailcow-manager rollback ${snapshot_id}"
    else
        ./update.sh || die "Mailcow update failed. Roll back with: mailcow-manager rollback ${snapshot_id}"
    fi

    local after_commit
    after_commit="$(git -C "${MAILCOW_DIR}" rev-parse HEAD)"
    log_success "Updated Mailcow ${before_commit:0:12} -> ${after_commit:0:12}"
    log_info "If anything looks wrong, run: mailcow-manager rollback ${snapshot_id}"

    "${ROOT_DIR}/scripts/health-check.sh" || log_warn "Health check reported issues after update — investigate before considering this update final."
}

main "$@"
