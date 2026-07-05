#!/usr/bin/env bash
# Host-level Fail2Ban hardening for SSH brute-force protection.
#
# Note: Mailcow ships its own "netfilter-mailcow" container which already
# watches Postfix/Dovecot/SOGo logs *inside* the Docker network and bans
# offenders at the iptables level for mail-protocol auth failures — that
# part needs no extra configuration. This script covers the host's SSH
# daemon, which sits outside Mailcow's container network.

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

main() {
    if [[ "${ENABLE_FAIL2BAN}" != "yes" ]]; then
        log_info "Fail2Ban disabled in configuration — skipping."
        return 0
    fi

    log_step "Configuring Fail2Ban"

    command_exists fail2ban-client || { apt-get update -qq; apt-get install -y -qq fail2ban >/dev/null; }

    local jail_file="/etc/fail2ban/jail.d/mailcow-deploy.local"
    cat >"${jail_file}" <<EOF
# Managed by mailcow-deploy — do not edit by hand, rerun
# 'mailcow-manager install' or edit ${CONFIG_FILE} instead.
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
backend  = systemd
destemail = ${ADMIN_EMAIL}
sender = fail2ban@${MAIL_DOMAIN}

[sshd]
enabled  = true
port     = ${SSH_PORT}
maxretry = 4
bantime  = 2h

[recidive]
enabled  = true
logpath  = /var/log/fail2ban.log
bantime  = 1w
findtime = 1d
maxretry = 5
EOF
    log_success "Wrote ${jail_file}"

    systemctl enable fail2ban >/dev/null 2>&1
    systemctl restart fail2ban

    spinner_wait 15 1 -- fail2ban-client ping \
        && log_success "Fail2Ban is running." \
        || log_warn "Fail2Ban did not respond to ping after restart; check 'systemctl status fail2ban'."

    log_info "Mail-protocol brute-force protection is handled separately by Mailcow's built-in netfilter-mailcow container."
}

main "$@"
