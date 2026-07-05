#!/usr/bin/env bash
# Generates every DNS record Mailcow needs for MAIL_DOMAIN and any
# ADDITIONAL_DOMAINS: A, MX, SPF, DKIM, DMARC, autodiscover/autoconfig,
# MTA-STS, and TLS-RPT. Writes a human-readable report and a BIND-style
# zone snippet under $STATE_DIR/dns/, and optionally hands off to
# 61-cloudflare-dns.sh when DNS_PROVIDER=cloudflare.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/config.sh"
source "${ROOT_DIR}/lib/dns-records.sh"

trap_errors
load_config || die "No configuration found. Run install.sh first."

DNS_OUT_DIR="${STATE_DIR}/dns"

generate_records_for_domain() {
    local domain="$1" out="$2" public_ip="$3"
    local dkim_line dkim_selector dkim_value

    {
        echo "### ${domain} ###"
        echo
        printf '%-45s %-6s %-6s %s\n' "NAME" "TYPE" "TTL" "VALUE"
        printf '%-45s %-6s %-6s %s\n' "${domain}." "MX" "3600" "10 ${MAIL_HOSTNAME}."
        printf '%-45s %-6s %-6s %s\n' "${domain}." "TXT" "3600" "\"$(spf_value)\""
        printf '%-45s %-6s %-6s %s\n' "_dmarc.${domain}." "TXT" "3600" "\"$(dmarc_value)\""
        printf '%-45s %-6s %-6s %s\n' "autodiscover.${domain}." "CNAME" "3600" "${MAIL_HOSTNAME}."
        printf '%-45s %-6s %-6s %s\n' "autoconfig.${domain}." "CNAME" "3600" "${MAIL_HOSTNAME}."
        printf '%-45s %-6s %-6s %s\n' "mta-sts.${domain}." "CNAME" "3600" "${MAIL_HOSTNAME}."
        printf '%-45s %-6s %-6s %s\n' "_mta-sts.${domain}." "TXT" "3600" "\"$(mta_sts_value)\""
        printf '%-45s %-6s %-6s %s\n' "_smtp._tls.${domain}." "TXT" "3600" "\"$(tls_rpt_value)\""

        if dkim_line="$(fetch_dkim_record "${domain}")"; then
            dkim_selector="$(cut -f1 <<<"${dkim_line}")"
            dkim_value="$(cut -f2 <<<"${dkim_line}")"
            printf '%-45s %-6s %-6s %s\n' "${dkim_selector}._domainkey.${domain}." "TXT" "3600" "\"${dkim_value}\""
        else
            printf '%-45s %-6s %-6s %s\n' "dkim._domainkey.${domain}." "TXT" "3600" "<PENDING — see note below>"
        fi
        echo
        if [[ "${domain}" == "${MAIL_DOMAIN}" ]]; then
            printf '%-45s %-6s %-6s %s\n' "${MAIL_HOSTNAME}." "A" "3600" "${public_ip}"
        fi
        echo
        if [[ -z "${dkim_line:-}" ]]; then
            echo "NOTE: DKIM key for ${domain} is not available yet."
            echo "      Log in to https://${MAIL_HOSTNAME} -> Configuration -> ARC/DKIM keys,"
            echo "      generate a key for '${domain}', then rerun:"
            echo "        mailcow-manager dns-check"
            echo "      Alternatively set MAILCOW_API_KEY in ${CONFIG_FILE} to automate this."
            echo
        fi
    } >>"${out}"
}

print_report() {
    local out="$1"
    hr
    cat "${out}"
    hr
}

dig_txt() { dig +short TXT "$1" 2>/dev/null | tr -d '"'; }
dig_a()   { dig +short A "$1" 2>/dev/null; }
dig_cname() { dig +short CNAME "$1" 2>/dev/null | sed 's/\.$//'; }
dig_mx()  { dig +short MX "$1" 2>/dev/null; }

verify_domain() {
    local domain="$1" public_ip="$2" ok=1

    printf '%b%s%b\n' "${C_BOLD}" "${domain}" "${C_RESET}"

    if [[ "${domain}" == "${MAIL_DOMAIN}" ]]; then
        local a_val
        a_val="$(dig_a "${MAIL_HOSTNAME}")"
        if [[ "${a_val}" == "${public_ip}" ]]; then
            log_success "A ${MAIL_HOSTNAME} -> ${a_val}"
        else
            log_error "A ${MAIL_HOSTNAME} -> '${a_val:-<none>}' (expected ${public_ip})"
            ok=0
        fi
    fi

    local mx_val
    mx_val="$(dig_mx "${domain}")"
    if [[ "${mx_val}" == *"${MAIL_HOSTNAME}"* ]]; then
        log_success "MX ${domain} -> ${mx_val}"
    else
        log_error "MX ${domain} -> '${mx_val:-<none>}' (expected 10 ${MAIL_HOSTNAME}.)"
        ok=0
    fi

    local spf_val
    spf_val="$(dig_txt "${domain}" | grep '^v=spf1' || true)"
    if [[ -n "${spf_val}" ]]; then
        log_success "SPF ${domain} -> ${spf_val}"
    else
        log_error "SPF TXT record missing on ${domain}"
        ok=0
    fi

    local dmarc_val
    dmarc_val="$(dig_txt "_dmarc.${domain}" | grep '^v=DMARC1' || true)"
    if [[ -n "${dmarc_val}" ]]; then
        log_success "DMARC _dmarc.${domain} -> ${dmarc_val}"
    else
        log_error "DMARC TXT record missing on _dmarc.${domain}"
        ok=0
    fi

    local dkim_line dkim_selector dkim_val
    if dkim_line="$(fetch_dkim_record "${domain}")"; then
        dkim_selector="$(cut -f1 <<<"${dkim_line}")"
        dkim_val="$(dig_txt "${dkim_selector}._domainkey.${domain}" | grep '^v=DKIM1' || true)"
        if [[ -n "${dkim_val}" ]]; then
            log_success "DKIM ${dkim_selector}._domainkey.${domain} -> present"
        else
            log_warn "DKIM ${dkim_selector}._domainkey.${domain} -> not published yet"
        fi
    else
        log_warn "DKIM not generated in Mailcow yet for ${domain}"
    fi

    local ad_val ac_val
    ad_val="$(dig_cname "autodiscover.${domain}")"
    ac_val="$(dig_cname "autoconfig.${domain}")"
    [[ "${ad_val}" == "${MAIL_HOSTNAME}" ]] && log_success "CNAME autodiscover.${domain} -> ${MAIL_HOSTNAME}" || log_warn "CNAME autodiscover.${domain} -> '${ad_val:-<none>}'"
    [[ "${ac_val}" == "${MAIL_HOSTNAME}" ]] && log_success "CNAME autoconfig.${domain} -> ${MAIL_HOSTNAME}" || log_warn "CNAME autoconfig.${domain} -> '${ac_val:-<none>}'"

    echo
    return "$(( ok == 1 ? 0 : 1 ))"
}

run_verify() {
    command_exists dig || { apt-get update -qq && apt-get install -y -qq dnsutils >/dev/null; }
    log_step "Verifying live DNS records"
    local public_ip overall=0
    public_ip="$(get_public_ip)" || public_ip="unknown"
    log_info "Expected public IP: ${public_ip}"
    hr
    while read -r domain; do
        [[ -z "${domain}" ]] && continue
        verify_domain "${domain}" "${public_ip}" || overall=1
    done < <(all_domains)
    hr
    if [[ "${overall}" -eq 0 ]]; then
        log_success "All critical DNS records verified successfully."
    else
        log_error "Some DNS records are missing or incorrect. See details above."
    fi
    return "${overall}"
}

run_generate() {
    ensure_dir "${DNS_OUT_DIR}"
    log_step "Generating DNS records"

    local public_ip
    public_ip="$(get_public_ip)" || { log_warn "Could not auto-detect public IP; using 0.0.0.0 placeholder."; public_ip="0.0.0.0"; }
    log_info "Detected public IP: ${public_ip}"

    local ts report latest
    ts="$(timestamp)"
    report="${DNS_OUT_DIR}/dns-records-${ts}.txt"
    latest="${DNS_OUT_DIR}/dns-records-latest.txt"
    {
        echo "Mailcow DNS records — generated $(date -Iseconds)"
        echo "Mail hostname: ${MAIL_HOSTNAME}"
        echo "Public IP:     ${public_ip}"
        echo
    } >"${report}"

    while read -r domain; do
        [[ -z "${domain}" ]] && continue
        generate_records_for_domain "${domain}" "${report}" "${public_ip}"
    done < <(all_domains)

    cp "${report}" "${latest}"
    print_report "${report}"
    log_success "Full report saved to ${report} (and ${latest})"

    if [[ "${DNS_PROVIDER}" == "cloudflare" ]]; then
        log_info "DNS_PROVIDER=cloudflare — handing off to 61-cloudflare-dns.sh"
        "${SCRIPT_DIR}/61-cloudflare-dns.sh"
    else
        log_info "DNS_PROVIDER=manual — add the records above at your DNS provider, then verify with:"
        log_info "  mailcow-manager dns-check"
    fi
}

main() {
    case "${1:-generate}" in
        generate) run_generate ;;
        verify|check) run_verify ;;
        *) die "Usage: $0 [generate|verify]" ;;
    esac
}

main "$@"
