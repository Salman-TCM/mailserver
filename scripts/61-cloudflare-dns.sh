#!/usr/bin/env bash
# Pushes all required records to Cloudflare via the API, idempotently
# (create-or-update by name+type). Enforces that mail-critical records
# (the mail A record above all) are never proxied — Cloudflare's proxy
# only understands HTTP(S); proxying SMTP/IMAP/POP3 breaks mail delivery
# entirely, and proxying the mail hostname also breaks Let's Encrypt's
# TLS-ALPN/HTTP-01 validation against the real origin.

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

[[ "${DNS_PROVIDER}" == "cloudflare" ]] || die "DNS_PROVIDER is not set to 'cloudflare' in ${CONFIG_FILE}."
[[ -n "${CF_API_TOKEN}" ]] || die "CF_API_TOKEN is not set in ${CONFIG_FILE}."
[[ -n "${CF_ZONE_NAME}" ]] || die "CF_ZONE_NAME is not set in ${CONFIG_FILE}."
command_exists jq || die "jq is required for Cloudflare integration but is not installed."

CF_API="https://api.cloudflare.com/client/v4"
ZONE_ID=""

cf_curl() {
    local method="$1" path="$2" data="${3:-}"
    local args=(-fsS --max-time 15 -X "${method}"
        -H "Authorization: Bearer ${CF_API_TOKEN}" -H "Content-Type: application/json")
    [[ -n "${data}" ]] && args+=(-d "${data}")
    curl "${args[@]}" "${CF_API}${path}"
}

verify_token() {
    log_step "Validating Cloudflare API token"
    local resp success
    resp="$(cf_curl GET "/user/tokens/verify" || true)"
    success="$(echo "${resp}" | jq -r '.success // false')"
    [[ "${success}" == "true" ]] || die "Cloudflare token verification failed: $(echo "${resp}" | jq -r '.errors[0].message // "unknown error"')"
    log_success "Cloudflare API token is valid."
}

resolve_zone() {
    log_step "Resolving Cloudflare zone '${CF_ZONE_NAME}'"
    local resp
    resp="$(cf_curl GET "/zones?name=${CF_ZONE_NAME}&status=active")"
    ZONE_ID="$(echo "${resp}" | jq -r '.result[0].id // empty')"
    [[ -n "${ZONE_ID}" ]] || die "Zone '${CF_ZONE_NAME}' not found or not active in this Cloudflare account/token scope."
    log_success "Zone resolved: ${CF_ZONE_NAME} (${ZONE_ID})"
}

cf_find_record_id() {
    local type="$1" name="$2"
    cf_curl GET "/zones/${ZONE_ID}/dns_records?type=${type}&name=${name}" \
        | jq -r '.result[0].id // empty'
}

cf_upsert_record() {
    # cf_upsert_record TYPE NAME CONTENT PROXIED [PRIORITY]
    local type="$1" name="$2" content="$3" proxied="$4" priority="${5:-}"
    local existing_id payload

    payload=$(jq -n --arg type "${type}" --arg name "${name}" --arg content "${content}" \
        --argjson proxied "${proxied}" \
        '{type:$type, name:$name, content:$content, ttl:3600, proxied:$proxied}')
    if [[ -n "${priority}" ]]; then
        payload="$(echo "${payload}" | jq --argjson p "${priority}" '. + {priority:$p}')"
    fi

    existing_id="$(cf_find_record_id "${type}" "${name}")"
    local resp success
    if [[ -n "${existing_id}" ]]; then
        resp="$(cf_curl PUT "/zones/${ZONE_ID}/dns_records/${existing_id}" "${payload}")"
    else
        resp="$(cf_curl POST "/zones/${ZONE_ID}/dns_records" "${payload}")"
    fi
    success="$(echo "${resp}" | jq -r '.success // false')"
    if [[ "${success}" == "true" ]]; then
        log_success "$( [[ -n "${existing_id}" ]] && echo "Updated" || echo "Created" ) ${type} ${name} -> ${content}"
    else
        log_error "Failed to upsert ${type} ${name}: $(echo "${resp}" | jq -r '.errors[0].message // "unknown error"')"
    fi
}

enforce_dns_only() {
    # Validates (and if needed, forces) proxied=false for a record that
    # MUST be DNS-only for mail to function — most importantly the mail
    # hostname's A record.
    local type="$1" name="$2"
    local id proxied
    id="$(cf_find_record_id "${type}" "${name}")"
    [[ -n "${id}" ]] || return 0
    proxied="$(cf_curl GET "/zones/${ZONE_ID}/dns_records/${id}" | jq -r '.result.proxied // false')"
    if [[ "${proxied}" == "true" ]]; then
        log_warn "${name} (${type}) is currently proxied (orange-clouded) — this WILL break mail delivery and SSL issuance."
        log_warn "Forcing it to 'DNS only' now."
        local content
        content="$(cf_curl GET "/zones/${ZONE_ID}/dns_records/${id}" | jq -r '.result.content')"
        cf_upsert_record "${type}" "${name}" "${content}" false
    else
        log_success "${name} (${type}) is correctly set to DNS only."
    fi
}

push_domain_records() {
    local domain="$1" public_ip="$2"

    cf_upsert_record "MX" "${domain}" "${MAIL_HOSTNAME}" false 10
    cf_upsert_record "TXT" "${domain}" "$(spf_value)" false
    cf_upsert_record "TXT" "_dmarc.${domain}" "$(dmarc_value)" false
    cf_upsert_record "CNAME" "autodiscover.${domain}" "${MAIL_HOSTNAME}" false
    cf_upsert_record "CNAME" "autoconfig.${domain}" "${MAIL_HOSTNAME}" false
    cf_upsert_record "CNAME" "mta-sts.${domain}" "${MAIL_HOSTNAME}" false
    cf_upsert_record "TXT" "_mta-sts.${domain}" "$(mta_sts_value)" false
    cf_upsert_record "TXT" "_smtp._tls.${domain}" "$(tls_rpt_value)" false

    local dkim_line
    if dkim_line="$(fetch_dkim_record "${domain}")"; then
        local selector value
        selector="$(cut -f1 <<<"${dkim_line}")"
        value="$(cut -f2 <<<"${dkim_line}")"
        cf_upsert_record "TXT" "${selector}._domainkey.${domain}" "${value}" false
    else
        log_warn "No DKIM record available yet for ${domain} — skipping. Rerun after generating a DKIM key in Mailcow."
    fi

    if [[ "${domain}" == "${MAIL_DOMAIN}" ]]; then
        cf_upsert_record "A" "${MAIL_HOSTNAME}" "${public_ip}" false
        enforce_dns_only "A" "${MAIL_HOSTNAME}"
    fi
}

main() {
    verify_token
    resolve_zone

    local public_ip
    public_ip="$(get_public_ip)" || die "Could not determine this server's public IP."
    log_info "Public IP: ${public_ip}"

    log_step "Pushing DNS records to Cloudflare"
    while read -r domain; do
        [[ -z "${domain}" ]] && continue
        log_info "Domain: ${domain}"
        push_domain_records "${domain}" "${public_ip}"
    done < <(all_domains)

    hr
    log_success "Cloudflare DNS sync complete."
    log_info "DNSSEC/propagation can take a few minutes. Verify with: mailcow-manager dns-check"
}

main "$@"
