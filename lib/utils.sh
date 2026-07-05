#!/usr/bin/env bash
# General-purpose helper functions shared across mailcow-deploy scripts.

command_exists() { command -v "$1" >/dev/null 2>&1; }

require_root() {
    if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
        die "This script must be run as root. Try: sudo $0"
    fi
}

confirm() {
    # confirm "Question?" [default(y/n)]
    local prompt="$1" default="${2:-n}" answer
    [[ -n "${UNATTENDED:-}" ]] && { [[ "${default}" == "y" ]] && return 0 || return 1; }
    local hint="y/N"
    [[ "${default}" == "y" ]] && hint="Y/n"
    read -r -p "$(printf '%b?%b %s [%s]: ' "${C_YELLOW}" "${C_RESET}" "${prompt}" "${hint}")" answer
    answer="${answer:-$default}"
    [[ "${answer,,}" == "y" || "${answer,,}" == "yes" ]]
}

ask() {
    # ask "Prompt" "default_value" -> echoes result. Always a single read;
    # a blank answer falls back to the default (even if that default is
    # itself empty, e.g. an optional field). Callers that require non-empty,
    # validated input (hostname, email, ...) already wrap this in their own
    # "while ! is_valid_x; do ask again; done" retry loop — ask() re-looping
    # internally too would desync a scripted/piped sequence of answers.
    local prompt="$1" default="${2:-}" answer
    if [[ -n "${UNATTENDED:-}" ]]; then
        echo "${default}"
        return 0
    fi
    if [[ -n "${default}" ]]; then
        read -r -p "$(printf '%b>%b %s [%s]: ' "${C_CYAN}" "${C_RESET}" "${prompt}" "${default}")" answer
    else
        read -r -p "$(printf '%b>%b %s: ' "${C_CYAN}" "${C_RESET}" "${prompt}")" answer
    fi
    echo "${answer:-$default}"
}

ask_secret() {
    local prompt="$1" answer
    if [[ -n "${UNATTENDED:-}" ]]; then
        echo ""
        return 0
    fi
    read -r -s -p "$(printf '%b>%b %s: ' "${C_CYAN}" "${C_RESET}" "${prompt}")" answer
    echo >&2
    echo "${answer}"
}

is_valid_domain() {
    [[ "$1" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,}$ ]]
}

is_valid_email() {
    [[ "$1" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]
}

is_valid_ipv4() {
    local ip="$1" IFS=.
    read -r a b c d <<<"${ip}" || return 1
    [[ "${a}${b}${c}${d}" =~ ^[0-9]+$ ]] || return 1
    for octet in "$a" "$b" "$c" "$d"; do
        [[ -n "${octet}" && "${octet}" -le 255 ]] || return 1
    done
    return 0
}

get_public_ip() {
    local ip=""
    for svc in "https://api.ipify.org" "https://ifconfig.me" "https://icanhazip.com"; do
        ip="$(curl -fsS --max-time 5 "${svc}" 2>/dev/null | tr -d '[:space:]')" || continue
        is_valid_ipv4 "${ip}" && { echo "${ip}"; return 0; }
    done
    return 1
}

retry() {
    # retry <attempts> <sleep_seconds> -- <command...>
    local attempts="$1" sleep_s="$2"; shift 2
    [[ "$1" == "--" ]] && shift
    local n=1
    until "$@"; do
        if (( n >= attempts )); then
            return 1
        fi
        log_warn "Command failed (attempt ${n}/${attempts}), retrying in ${sleep_s}s: $*"
        sleep "${sleep_s}"
        ((n++))
    done
    return 0
}

port_in_use() {
    local port="$1"
    if command_exists ss; then
        ss -Htln "sport = :${port}" 2>/dev/null | grep -q . && return 0
        ss -Htun "sport = :${port}" 2>/dev/null | grep -q . && return 0
        return 1
    fi
    command_exists nc && nc -z -w1 127.0.0.1 "${port}" 2>/dev/null && return 0
    return 1
}

detect_ssh_port() {
    local port
    port="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')"
    if [[ -z "${port}" ]]; then
        port="$(grep -riE '^\s*Port\s+[0-9]+' /etc/ssh/sshd_config 2>/dev/null | awk '{print $2}' | head -n1)"
    fi
    echo "${port:-22}"
}

human_bytes() {
    numfmt --to=iec-i --suffix=B "$1" 2>/dev/null || echo "$1 bytes"
}

timestamp() { date '+%Y%m%d-%H%M%S'; }

spinner_wait() {
    # spinner_wait <timeout_seconds> <interval_seconds> -- <test_command...>
    local timeout="$1" interval="$2"; shift 2
    [[ "$1" == "--" ]] && shift
    local elapsed=0
    while ! "$@" >/dev/null 2>&1; do
        if (( elapsed >= timeout )); then
            return 1
        fi
        sleep "${interval}"
        elapsed=$((elapsed + interval))
    done
    return 0
}

ensure_dir() {
    # Deliberately always returns 0 on success regardless of whether an
    # owner was given — under `set -e`, a bare `[[ -n "$owner" ]] && chown`
    # as the last statement would abort the calling script whenever owner
    # is omitted, which is the common case throughout this codebase.
    local dir="$1" owner="${2:-}" mode="${3:-0755}"
    [[ -d "${dir}" ]] || mkdir -p "${dir}"
    chmod "${mode}" "${dir}"
    if [[ -n "${owner}" ]]; then
        chown "${owner}" "${dir}"
    fi
    return 0
}
