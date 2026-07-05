#!/usr/bin/env bash
# Structured, colorized logging with persistent file output and robust
# error handling helpers. Sourced by every mailcow-deploy script.

: "${LOG_DIR:=/var/log/mailcow-deploy}"
: "${LOG_FILE:=${LOG_DIR}/mailcow-deploy.log}"

_ensure_log_dir() {
    if [[ ! -d "${LOG_DIR}" ]]; then
        mkdir -p "${LOG_DIR}" 2>/dev/null || LOG_DIR="/tmp/mailcow-deploy-logs"
        mkdir -p "${LOG_DIR}" 2>/dev/null || true
        LOG_FILE="${LOG_DIR}/mailcow-deploy.log"
    fi
    touch "${LOG_FILE}" 2>/dev/null || true
}
_ensure_log_dir

_ts() { date '+%Y-%m-%d %H:%M:%S'; }

_log_to_file() {
    printf '[%s] [%s] %s\n' "$(_ts)" "$1" "$2" >>"${LOG_FILE}" 2>/dev/null || true
}

log_info() {
    printf '%b[INFO]%b  %s\n' "${C_BLUE}${C_BOLD}" "${C_RESET}" "$*"
    _log_to_file "INFO" "$*"
}

log_success() {
    printf '%b[ OK ]%b  %s\n' "${C_GREEN}${C_BOLD}" "${C_RESET}" "$*"
    _log_to_file "OK" "$*"
}

log_warn() {
    printf '%b[WARN]%b  %s\n' "${C_YELLOW}${C_BOLD}" "${C_RESET}" "$*" >&2
    _log_to_file "WARN" "$*"
}

log_error() {
    printf '%b[FAIL]%b  %s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "$*" >&2
    _log_to_file "ERROR" "$*"
}

log_debug() {
    [[ -n "${DEBUG:-}" ]] || return 0
    printf '%b[DBG ]%b  %s\n' "${C_MAGENTA}" "${C_RESET}" "$*"
    _log_to_file "DEBUG" "$*"
}

log_step() {
    printf '\n%b==>%b %b%s%b\n' "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_BOLD}" "$*" "${C_RESET}"
    _log_to_file "STEP" "$*"
}

die() {
    log_error "$*"
    exit 1
}

# Call once near the top of every entrypoint script so unexpected failures
# produce an actionable message instead of a bare "exit 1".
trap_errors() {
    set -Eeuo pipefail
    trap 'on_error $? $LINENO' ERR
}

on_error() {
    local exit_code="$1" line_no="$2"
    log_error "Command failed (exit ${exit_code}) at ${BASH_SOURCE[1]:-$0}:${line_no}"
    log_error "Full log: ${LOG_FILE}"
    exit "${exit_code}"
}
