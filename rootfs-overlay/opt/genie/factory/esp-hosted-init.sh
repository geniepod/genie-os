#!/usr/bin/env bash
set -Eeuo pipefail

HARDWARE_ENV="/etc/genie-os/hardware.env"
if [[ -f "${HARDWARE_ENV}" ]]; then
    # shellcheck source=/dev/null
    source "${HARDWARE_ENV}"
fi

log() {
    printf '[esp-hosted] %s\n' "$*"
}

if [[ "${GENIE_ESP_HOSTED_ENABLED:-0}" != "1" ]]; then
    log "disabled; set GENIE_ESP_HOSTED_ENABLED=1 after pinmux and module validation"
    exit 0
fi

MODULE_PATH="${GENIE_ESP_HOSTED_MODULE:-/opt/genie/esp-hosted/esp32_spi.ko}"
RESET_GPIO="${GENIE_ESP_HOSTED_RESET_GPIO:-}"
CLOCK_MHZ="${GENIE_ESP_HOSTED_CLOCK_MHZ:-10}"
WIFI_IFACE="${GENIE_WIFI_IFACE:-wlan0}"

if [[ -z "${RESET_GPIO}" ]]; then
    log "missing GENIE_ESP_HOSTED_RESET_GPIO"
    exit 1
fi

if lsmod | grep -q '^esp32_spi'; then
    log "esp32_spi module already loaded"
else
    if [[ -f "${MODULE_PATH}" ]]; then
        log "loading ${MODULE_PATH}"
        insmod "${MODULE_PATH}" "resetpin=${RESET_GPIO}" "clockspeed=${CLOCK_MHZ}"
    else
        log "module file not found, trying modprobe esp32_spi"
        modprobe esp32_spi "resetpin=${RESET_GPIO}" "clockspeed=${CLOCK_MHZ}"
    fi
fi

for _ in $(seq 1 30); do
    if ip link show "${WIFI_IFACE}" >/dev/null 2>&1; then
        log "ready: ${WIFI_IFACE}"
        exit 0
    fi
    sleep 1
done

log "ERROR: ${WIFI_IFACE} did not appear"
exit 1
