#!/usr/bin/env bash
# Operating system / architecture compatibility checks.

SUPPORTED_UBUNTU_VERSIONS=("22.04" "24.04")

get_os_info() {
    if [[ ! -f /etc/os-release ]]; then
        die "Cannot detect operating system (/etc/os-release missing)."
    fi
    # shellcheck disable=SC1091
    source /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_VERSION="${VERSION_ID:-unknown}"
    OS_PRETTY="${PRETTY_NAME:-unknown}"
    export OS_ID OS_VERSION OS_PRETTY
}

check_os_supported() {
    get_os_info
    if [[ "${OS_ID}" != "ubuntu" ]]; then
        log_error "Unsupported OS: ${OS_PRETTY}. This installer supports Ubuntu 22.04 / 24.04 only."
        return 1
    fi

    local supported=0
    for v in "${SUPPORTED_UBUNTU_VERSIONS[@]}"; do
        [[ "${OS_VERSION}" == "${v}" ]] && supported=1
    done

    if [[ "${supported}" -ne 1 ]]; then
        log_warn "Detected ${OS_PRETTY}. Officially supported: ${SUPPORTED_UBUNTU_VERSIONS[*]}."
        confirm "Continue anyway on an unsupported Ubuntu version?" n || return 1
    else
        log_success "Operating system: ${OS_PRETTY}"
    fi

    local arch
    arch="$(uname -m)"
    if [[ "${arch}" != "x86_64" && "${arch}" != "aarch64" ]]; then
        log_error "Unsupported architecture: ${arch}. Mailcow requires x86_64 or aarch64."
        return 1
    fi
    log_success "Architecture: ${arch}"
    return 0
}
