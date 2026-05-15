#!/usr/bin/env bash
set -Eeuo pipefail

HARDWARE_ENV="/etc/genie-os/hardware.env"
if [[ -f "${HARDWARE_ENV}" ]]; then
    # shellcheck source=/dev/null
    source "${HARDWARE_ENV}"
fi

RUNTIME_USER="${GENIE_RUNTIME_USER:-genie}"
FLAG="/data/config/.genie_first_boot_done"
LOG_DIR="/data/logs/factory"
LOG_FILE="${LOG_DIR}/first-boot.log"

mkdir -p "${LOG_DIR}" /data/config /data/models /data/ota-staging /data/user /var/lib/genie
exec > >(tee -a "${LOG_FILE}") 2>&1

log() {
    printf '[first-boot] %s\n' "$*"
}

fail_or_warn() {
    local message="$1"
    if [[ "${GENIE_HEALTH_STRICT:-0}" == "1" ]]; then
        log "ERROR: ${message}"
        exit 1
    fi
    log "WARN: ${message}"
}

if [[ -f "${FLAG}" ]]; then
    log "already provisioned"
    exit 0
fi

log "starting GeniePod first boot provisioning"

if ! id -u "${RUNTIME_USER}" >/dev/null 2>&1; then
    log "creating runtime user: ${RUNTIME_USER}"
    useradd --system --user-group --home-dir /var/lib/genie --shell /usr/sbin/nologin "${RUNTIME_USER}"
fi

install -d -m 0750 -o "${RUNTIME_USER}" -g "${RUNTIME_USER}" /var/lib/genie
install -d -m 0750 -o "${RUNTIME_USER}" -g "${RUNTIME_USER}" /data/config /data/user /data/ota-staging
install -d -m 0755 -o "${RUNTIME_USER}" -g "${RUNTIME_USER}" /data/models /data/logs /data/logs/factory

if command -v systemd-tmpfiles >/dev/null 2>&1; then
    systemd-tmpfiles --create /etc/tmpfiles.d/genie-os.conf || true
fi

if command -v sysctl >/dev/null 2>&1; then
    sysctl --system >/dev/null || true
fi

if command -v systemctl >/dev/null 2>&1; then
    systemctl enable fstrim.timer >/dev/null 2>&1 || true
    systemctl enable systemd-timesyncd.service >/dev/null 2>&1 || true
fi

if command -v nvpmodel >/dev/null 2>&1; then
    nvpmodel -m 0 >/dev/null 2>&1 || true
fi

if [[ "${GENIE_PROVISION_ESP32_ON_FIRST_BOOT:-0}" == "1" ]]; then
    log "running ESP32 provisioning"
    /opt/genie/factory/provision-esp32.sh || fail_or_warn "ESP32 provisioning failed"
else
    log "ESP32 provisioning disabled until genie-hardware GPIOs are configured"
fi

log "running first boot health check"
/opt/genie/factory/health-check.sh || fail_or_warn "health check reported failures"

touch "${FLAG}"
chown "${RUNTIME_USER}:${RUNTIME_USER}" "${FLAG}"

log "first boot provisioning complete"
