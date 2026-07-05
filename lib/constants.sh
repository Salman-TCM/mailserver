#!/usr/bin/env bash
# Central path/version constants used by every mailcow-deploy script.
# Override any of these as environment variables before invoking install.sh
# if you need a non-standard layout.

: "${DEPLOY_ROOT:=/opt/mailcow-deploy}"
: "${CONFIG_DIR:=/etc/mailcow-deploy}"
: "${CONFIG_FILE:=${CONFIG_DIR}/mailcow-deploy.conf}"
: "${STATE_DIR:=/var/lib/mailcow-deploy}"
: "${LOG_DIR:=/var/log/mailcow-deploy}"
: "${LOG_FILE:=${LOG_DIR}/mailcow-deploy.log}"
: "${MAILCOW_DIR:=/opt/mailcow-dockerized}"
: "${MAILCOW_REPO_URL:=https://github.com/mailcow/mailcow-dockerized.git}"
: "${MAILCOW_BRANCH:=master}"
: "${CLI_BIN_PATH:=/usr/local/bin/mailcow-manager}"
: "${BACKUP_DIR:=/var/backups/mailcow}"

export DEPLOY_ROOT CONFIG_DIR CONFIG_FILE STATE_DIR LOG_DIR LOG_FILE
export MAILCOW_DIR MAILCOW_REPO_URL MAILCOW_BRANCH CLI_BIN_PATH BACKUP_DIR

MAILCOW_DEPLOY_VERSION="1.0.0"
export MAILCOW_DEPLOY_VERSION
