#!/usr/bin/env bash
# Convenience wrapper around `docker compose logs` for Mailcow services,
# plus mailcow-deploy's own installer/action log.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"
source "${ROOT_DIR}/lib/config.sh"

load_config || die "No configuration found. Run install.sh first."

usage() {
    cat <<EOF
Usage: $0 [service] [--tail N] [--deploy]

  (no args)        tail all Mailcow container logs
  <service>        tail a specific container, e.g. postfix-mailcow, dovecot-mailcow, sogo-mailcow
  --deploy         show mailcow-deploy's own installer/action log instead
  --tail N         number of lines to show before following (default 200)

Examples:
  $0 postfix-mailcow
  $0 --deploy
EOF
}

main() {
    local service="" tail_n=200 deploy_log=0
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --deploy) deploy_log=1; shift ;;
            --tail) tail_n="$2"; shift 2 ;;
            -h|--help) usage; exit 0 ;;
            *) service="$1"; shift ;;
        esac
    done

    if [[ "${deploy_log}" -eq 1 ]]; then
        tail -n "${tail_n}" -f "${LOG_FILE}"
        return
    fi

    cd "${MAILCOW_DIR}"
    if [[ -n "${service}" ]]; then
        docker compose logs --tail "${tail_n}" -f "${service}"
    else
        docker compose logs --tail "${tail_n}" -f
    fi
}

main "$@"
