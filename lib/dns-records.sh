#!/usr/bin/env bash
# Shared DNS-record helpers used by both scripts/60-dns-generator.sh and
# scripts/61-cloudflare-dns.sh so the two never drift out of sync.

all_domains() {
    local domains=("${MAIL_DOMAIN}")
    if [[ -n "${ADDITIONAL_DOMAINS}" ]]; then
        IFS=',' read -ra extra <<<"${ADDITIONAL_DOMAINS}"
        for d in "${extra[@]}"; do
            d="$(echo "${d}" | xargs)"
            [[ -n "${d}" ]] && domains+=("${d}")
        done
    fi
    printf '%s\n' "${domains[@]}"
}

mailcow_api() {
    # mailcow_api METHOD PATH [JSON_BODY]
    local method="$1" path="$2" body="${3:-}"
    local args=(-fsS --max-time 10 -X "${method}" -H "X-API-Key: ${MAILCOW_API_KEY}" -H "Content-Type: application/json")
    [[ -n "${body}" ]] && args+=(-d "${body}")
    curl "${args[@]}" "https://${MAIL_HOSTNAME}/api/v1${path}" 2>/dev/null
}

ensure_domain_in_mailcow() {
    local domain="$1"
    [[ -n "${MAILCOW_API_KEY}" ]] || return 1
    local exists
    exists="$(mailcow_api GET "/get/domain/${domain}" | jq -r 'if type=="array" and length>0 then .[0].domain_name // empty else empty end' 2>/dev/null || true)"
    [[ "${exists}" == "${domain}" ]] && return 0
    log_info "Registering domain ${domain} in Mailcow via API..."
    mailcow_api POST "/add/domain" "{\"domain\":\"${domain}\",\"description\":\"Added by mailcow-deploy\",\"aliases\":\"400\",\"mailboxes\":\"10\",\"defquota\":\"3072\",\"maxquota\":\"10240\",\"quota\":\"10240\",\"active\":\"1\",\"backupmx\":\"0\"}" >/dev/null || true
}

fetch_dkim_record() {
    # Prints "selector<TAB>value" on success, returns 1 on failure.
    local domain="$1"

    if [[ -n "${MAILCOW_API_KEY}" ]]; then
        ensure_domain_in_mailcow "${domain}"
        local resp selector txt
        resp="$(mailcow_api GET "/get/dkim/${domain}" || true)"
        selector="$(echo "${resp}" | jq -r '.dkim_selector // empty' 2>/dev/null)"
        txt="$(echo "${resp}" | jq -r '.dkim_txt // empty' 2>/dev/null)"
        if [[ -z "${txt}" ]]; then
            log_info "No DKIM key yet for ${domain}; requesting Mailcow to generate one..."
            mailcow_api POST "/add/dkim" "{\"domains\":\"${domain}\",\"dkim_selector\":\"dkim\",\"key_size\":\"2048\"}" >/dev/null || true
            resp="$(mailcow_api GET "/get/dkim/${domain}" || true)"
            selector="$(echo "${resp}" | jq -r '.dkim_selector // empty' 2>/dev/null)"
            txt="$(echo "${resp}" | jq -r '.dkim_txt // empty' 2>/dev/null)"
        fi
        if [[ -n "${txt}" ]]; then
            printf '%s\t%s\n' "${selector:-dkim}" "${txt}"
            return 0
        fi
    fi

    local candidate
    for candidate in \
        "${MAILCOW_DIR}/data/dkim/${domain}/dkim.txt" \
        "${MAILCOW_DIR}/data/dkim/${domain}/dkim.pub"; do
        if [[ -f "${candidate}" ]]; then
            printf 'dkim\t%s\n' "$(tr -d '\n' <"${candidate}")"
            return 0
        fi
    done

    return 1
}

spf_value()      { printf 'v=spf1 mx a:%s %s' "${MAIL_HOSTNAME}" "${SPF_POLICY}"; }
dmarc_value()    { printf 'v=DMARC1; p=%s; rua=mailto:%s; ruf=mailto:%s; fo=1; adkim=r; aspf=r' "${DMARC_POLICY}" "${ADMIN_EMAIL}" "${ADMIN_EMAIL}"; }
mta_sts_value()  { printf 'v=STSv1; id=%s' "$(date +%Y%m%d%H%M)"; }
tls_rpt_value()  { printf 'v=TLSRPTv1; rua=mailto:%s' "${ADMIN_EMAIL}"; }
