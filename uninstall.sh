#!/usr/bin/env bash
# Top-level uninstall entrypoint. Thin wrapper around
# scripts/uninstall-mailcow.sh so `sudo ./uninstall.sh` works the same way
# `sudo ./install.sh` does, whether run from the original clone or from
# the vendored copy at /opt/mailcow-deploy.

set -Eeuo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo "This script must be run as root. Try: sudo $0" >&2
    exit 1
fi

exec "${SELF_DIR}/scripts/uninstall-mailcow.sh" "$@"
