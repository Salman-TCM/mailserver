#!/usr/bin/env bash
# Idempotent Docker Engine + Compose plugin installation via Docker's
# official apt repository (not the convenience script, for reproducibility
# and pinning). Safe to rerun.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=/dev/null
source "${ROOT_DIR}/lib/constants.sh"
source "${ROOT_DIR}/lib/colors.sh"
source "${ROOT_DIR}/lib/logging.sh"
source "${ROOT_DIR}/lib/utils.sh"

trap_errors
require_root

MIN_COMPOSE_VERSION="2.20.0"

version_ge() {
    # returns 0 if $1 >= $2
    [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" == "$2" ]]
}

docker_fully_installed() {
    command_exists docker || return 1
    docker compose version >/dev/null 2>&1 || return 1
    systemctl is-active --quiet docker || return 1
    return 0
}

install_docker() {
    log_step "Installing Docker Engine"

    install -m 0755 -d /etc/apt/keyrings
    if [[ ! -f /etc/apt/keyrings/docker.gpg ]]; then
        curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
        chmod a+r /etc/apt/keyrings/docker.gpg
    fi

    local arch codename
    arch="$(dpkg --print-architecture)"
    codename="$(. /etc/os-release && echo "${VERSION_CODENAME}")"

    cat >/etc/apt/sources.list.d/docker.list <<EOF
deb [arch=${arch} signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${codename} stable
EOF

    apt-get update -qq
    apt-get install -y -qq \
        docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null

    systemctl enable --now docker >/dev/null 2>&1
    log_success "Docker Engine installed and running."
}

configure_docker_daemon() {
    # Sane production defaults: bounded log growth, live-restore for
    # zero-downtime daemon upgrades.
    local daemon_json="/etc/docker/daemon.json"
    if [[ ! -f "${daemon_json}" ]]; then
        cat >"${daemon_json}" <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true
}
EOF
        log_info "Wrote ${daemon_json} with bounded logging and live-restore."
        systemctl restart docker
    fi
}

add_sudo_user_to_docker_group() {
    local target_user="${SUDO_USER:-}"
    if [[ -n "${target_user}" && "${target_user}" != "root" ]]; then
        if ! id -nG "${target_user}" | grep -qw docker; then
            usermod -aG docker "${target_user}"
            log_info "Added '${target_user}' to the docker group (relogin required for it to take effect)."
        fi
    fi
}

main() {
    log_step "Docker prerequisite check"

    if docker_fully_installed; then
        local docker_v compose_v
        docker_v="$(docker --version | awk '{print $3}' | tr -d ',')"
        compose_v="$(docker compose version --short 2>/dev/null || echo 0.0.0)"
        log_success "Docker already installed: ${docker_v} (compose ${compose_v})"
        if ! version_ge "${compose_v}" "${MIN_COMPOSE_VERSION}"; then
            log_warn "docker compose ${compose_v} is older than recommended ${MIN_COMPOSE_VERSION}; upgrading."
            install_docker
        fi
    else
        install_docker
    fi

    configure_docker_daemon
    add_sudo_user_to_docker_group

    docker run --rm hello-world >/dev/null 2>&1 \
        && log_success "Docker engine verified (hello-world container ran successfully)." \
        || log_warn "Could not run a test container; check 'docker info' for details."
}

main "$@"
