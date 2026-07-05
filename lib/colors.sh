#!/usr/bin/env bash
# Color and formatting definitions shared by every mailcow-deploy script.
# Disabled automatically when stdout is not a terminal or NO_COLOR is set.

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    export C_RESET='\033[0m'
    export C_BOLD='\033[1m'
    export C_DIM='\033[2m'
    export C_RED='\033[0;31m'
    export C_GREEN='\033[0;32m'
    export C_YELLOW='\033[0;33m'
    export C_BLUE='\033[0;34m'
    export C_MAGENTA='\033[0;35m'
    export C_CYAN='\033[0;36m'
    export C_WHITE='\033[0;37m'
else
    export C_RESET='' C_BOLD='' C_DIM='' C_RED='' C_GREEN='' C_YELLOW=''
    export C_BLUE='' C_MAGENTA='' C_CYAN='' C_WHITE=''
fi

print_banner() {
    printf '%b\n' "${C_CYAN}${C_BOLD}"
    cat <<'EOF'
  __  __       _ _
 |  \/  | __ _(_) | ___ _____      __
 | |\/| |/ _` | | |/ __/ _ \ \ /\ / /
 | |  | | (_| | | | (_| (_) \ V  V /
 |_|  |_|\__,_|_|_|\___\___/ \_/\_/

        Mailcow Deploy — Production Installer
EOF
    printf '%b\n' "${C_RESET}"
}

hr() {
    printf '%b%s%b\n' "${C_DIM}" "------------------------------------------------------------" "${C_RESET}"
}
