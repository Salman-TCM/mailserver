#!/usr/bin/env bash
# Quick at-a-glance overview: container states, resource usage, cert
# expiry, firewall/fail2ban status, and last backup time.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/config.sh"

load_config || die "No configuration found. Run install.sh first."

main() {
    print_banner
    print_config_summary

    printf '%b%s%b\n' "${C_BOLD}" "Containers" "${C_RESET}"
    (cd "${MAILCOW_DIR}" && docker compose ps) 2>/dev/null || log_warn "Mailcow stack not running."
    hr

    printf '%b%s%b\n' "${C_BOLD}" "System resources" "${C_RESET}"
    printf '  Uptime:   %s\n' "$(uptime -p 2>/dev/null || uptime)"
    printf '  Load avg: %s\n' "$(cut -d' ' -f1-3 /proc/loadavg)"
    printf '  Memory:   %s\n' "$(free -h | awk '/Mem:/{print $3" used / "$2" total"}')"
    printf '  Disk:     %s\n' "$(df -h "${MAILCOW_DIR}" 2>/dev/null | awk 'NR==2{print $3" used / "$2" total ("$5")"}')"
    hr

    printf '%b%s%b\n' "${C_BOLD}" "Security" "${C_RESET}"
    if command_exists ufw; then
        printf '  UFW:       %s\n' "$(ufw status | head -n1)"
    fi
    if command_exists fail2ban-client; then
        printf '  Fail2Ban:  %s (jails: %s)\n' \
            "$(systemctl is-active fail2ban 2>/dev/null)" \
            "$(fail2ban-client status 2>/dev/null | grep 'Jail list' | sed 's/.*://')"
    fi
    hr

    printf '%b%s%b\n' "${C_BOLD}" "Backups" "${C_RESET}"
    if [[ -f "${STATE_DIR}/backups.log" ]]; then
        printf '  Last backup: %s\n' "$(tail -n1 "${STATE_DIR}/backups.log")"
    else
        printf '  %s\n' "No backups recorded yet."
    fi
    hr
}

main "$@"
