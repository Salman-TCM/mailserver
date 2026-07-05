#!/usr/bin/env bash
# System requirement checks: OS, CPU, RAM, disk, required commands, and
# mail-related ports. Safe to run standalone via `mailcow-manager check`.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/os-check.sh"

trap_errors

MIN_CPU_CORES=1
RECOMMENDED_CPU_CORES=2
MIN_RAM_MB=4000
RECOMMENDED_RAM_MB=6000
MIN_DISK_GB=20
RECOMMENDED_DISK_GB=40
REQUIRED_PORTS=(25 80 443 110 143 465 587 993 995 4190)
REQUIRED_COMMANDS=(curl git openssl awk grep sed)

FAILED=0
WARNED=0

fail() { log_error "$1"; FAILED=1; }
warn() { log_warn "$1"; WARNED=1; }

check_root() {
    if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
        fail "Preflight must run as root (sudo)."
    else
        log_success "Running as root."
    fi
}

check_cpu() {
    local cores
    cores="$(nproc --all 2>/dev/null || echo 1)"
    if (( cores < MIN_CPU_CORES )); then
        fail "CPU cores: ${cores} (minimum ${MIN_CPU_CORES})"
    elif (( cores < RECOMMENDED_CPU_CORES )); then
        warn "CPU cores: ${cores} (recommended >= ${RECOMMENDED_CPU_CORES} for production mail load)"
    else
        log_success "CPU cores: ${cores}"
    fi
}

check_ram() {
    local ram_mb
    ram_mb="$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)"
    if (( ram_mb < MIN_RAM_MB )); then
        fail "RAM: ${ram_mb}MB (minimum ${MIN_RAM_MB}MB / ~4GB)"
    elif (( ram_mb < RECOMMENDED_RAM_MB )); then
        warn "RAM: ${ram_mb}MB (recommended >= ${RECOMMENDED_RAM_MB}MB / ~6GB for Mailcow's full stack)"
    else
        log_success "RAM: ${ram_mb}MB"
    fi
}

check_disk() {
    local target="${MAILCOW_DIR:-/opt}"
    while [[ ! -d "${target}" && "${target}" != "/" ]]; do
        target="$(dirname "${target}")"
    done
    local avail_gb
    avail_gb="$(df -BG --output=avail "${target}" 2>/dev/null | tail -n1 | tr -dc '0-9')"
    avail_gb="${avail_gb:-0}"
    if (( avail_gb < MIN_DISK_GB )); then
        fail "Free disk on ${target}: ${avail_gb}GB (minimum ${MIN_DISK_GB}GB)"
    elif (( avail_gb < RECOMMENDED_DISK_GB )); then
        warn "Free disk on ${target}: ${avail_gb}GB (recommended >= ${RECOMMENDED_DISK_GB}GB)"
    else
        log_success "Free disk on ${target}: ${avail_gb}GB"
    fi
}

check_commands() {
    local missing=()
    for cmd in "${REQUIRED_COMMANDS[@]}"; do
        command_exists "${cmd}" || missing+=("${cmd}")
    done
    if (( ${#missing[@]} > 0 )); then
        log_warn "Installing missing base packages: ${missing[*]}"
        apt-get update -qq
        apt-get install -y -qq curl git openssl gawk grep sed ca-certificates gnupg lsb-release jq uuid-runtime >/dev/null
    fi
    log_success "Required base commands available."
}

check_ports() {
    local busy=()
    for port in "${REQUIRED_PORTS[@]}"; do
        if port_in_use "${port}"; then
            busy+=("${port}")
        fi
    done
    if (( ${#busy[@]} > 0 )); then
        warn "Ports already in use: ${busy[*]} — Mailcow needs these free. If another mail/web stack is running, stop it first."
    else
        log_success "All required ports are free: ${REQUIRED_PORTS[*]}"
    fi
}

check_virtualization() {
    if command_exists systemd-detect-virt; then
        local virt
        virt="$(systemd-detect-virt 2>/dev/null || true)"
        if [[ -n "${virt}" && "${virt}" != "none" ]]; then
            log_info "Virtualization detected: ${virt}"
        fi
    fi
    return 0
}

check_hostname_resolution() {
    if command_exists getent && [[ -n "${MAIL_HOSTNAME:-}" ]]; then
        if ! getent hosts "${MAIL_HOSTNAME}" >/dev/null 2>&1; then
            warn "DNS for ${MAIL_HOSTNAME} does not resolve yet. That's fine pre-install, but it must resolve to this server's public IP before SSL issuance will succeed."
        fi
    fi
}

main() {
    log_step "Running system requirement checks"
    check_root
    check_os_supported || FAILED=1
    check_cpu
    check_ram
    check_disk
    check_virtualization
    check_commands
    check_ports
    check_hostname_resolution

    hr
    if [[ "${FAILED}" -eq 1 ]]; then
        die "One or more mandatory checks failed. Resolve the issues above and rerun."
    elif [[ "${WARNED}" -eq 1 ]]; then
        log_warn "Preflight passed with warnings."
        [[ -n "${UNATTENDED:-}" ]] || confirm "Continue despite warnings?" y || die "Aborted by user."
    else
        log_success "All preflight checks passed."
    fi
}

main "$@"
