#!/usr/bin/env bash
set -Eeuo pipefail

HARDWARE_ENV="/etc/genie-os/hardware.env"
if [[ -f "${HARDWARE_ENV}" ]]; then
    # shellcheck source=/dev/null
    source "${HARDWARE_ENV}"
fi

log() {
    printf '[esp32-provision] %s\n' "$*"
}

die() {
    log "ERROR: $*"
    exit 1
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

require_value() {
    local name="$1"
    local value="${!name:-}"
    [[ -n "${value}" ]] || die "missing ${name}; populate it from the genie-hardware pinmux workbook"
}

has_required_config() {
    local name
    for name in \
        GENIE_ESP32C5_UART \
        GENIE_ESP32C5_FIRMWARE \
        GENIE_ESP32C5_EN_GPIO \
        GENIE_ESP32C5_BOOT_GPIO \
        GENIE_ESP32H2_UART \
        GENIE_ESP32H2_FIRMWARE \
        GENIE_ESP32H2_EN_GPIO \
        GENIE_ESP32H2_BOOT_GPIO
    do
        [[ -n "${!name:-}" ]] || return 1
    done
    return 0
}

gpio_set() {
    local gpio="$1"
    local value="$2"
    gpioset "${GENIE_GPIO_CHIP:-gpiochip0}" "${gpio}=${value}"
}

enter_bootloader() {
    local en_gpio="$1"
    local boot_gpio="$2"

    gpio_set "${boot_gpio}" 0
    gpio_set "${en_gpio}" 0
    sleep 0.1
    gpio_set "${en_gpio}" 1
    sleep 0.5
}

normal_boot() {
    local en_gpio="$1"
    local boot_gpio="$2"

    gpio_set "${boot_gpio}" 1
    gpio_set "${en_gpio}" 0
    sleep 0.1
    gpio_set "${en_gpio}" 1
    sleep 1
}

wait_for_iface() {
    local iface="$1"
    local seconds="${2:-30}"

    for _ in $(seq 1 "${seconds}"); do
        if ip link show "${iface}" >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
    done
    return 1
}

if [[ "${GENIE_REQUIRE_ESP32_PROVISIONING:-0}" != "1" ]]; then
    log "GENIE_REQUIRE_ESP32_PROVISIONING is not enabled; running in best-effort mode"
    if ! has_required_config; then
        log "GPIO/UART config is incomplete; skipping ESP32 provisioning"
        exit 0
    fi
fi

require_cmd gpioset
require_cmd esptool.py
require_cmd ip

require_value GENIE_ESP32C5_UART
require_value GENIE_ESP32C5_FIRMWARE
require_value GENIE_ESP32C5_EN_GPIO
require_value GENIE_ESP32C5_BOOT_GPIO
require_value GENIE_ESP32H2_UART
require_value GENIE_ESP32H2_FIRMWARE
require_value GENIE_ESP32H2_EN_GPIO
require_value GENIE_ESP32H2_BOOT_GPIO

[[ -f "${GENIE_ESP32C5_FIRMWARE}" ]] || die "ESP32-C5 firmware not found: ${GENIE_ESP32C5_FIRMWARE}"
[[ -f "${GENIE_ESP32H2_FIRMWARE}" ]] || die "ESP32-H2 firmware not found: ${GENIE_ESP32H2_FIRMWARE}"

log "flashing ESP32-C5 WiFi/BLE firmware"
enter_bootloader "${GENIE_ESP32C5_EN_GPIO}" "${GENIE_ESP32C5_BOOT_GPIO}"
esptool.py --port "${GENIE_ESP32C5_UART}" --baud 460800 \
    write_flash 0x0 "${GENIE_ESP32C5_FIRMWARE}"
normal_boot "${GENIE_ESP32C5_EN_GPIO}" "${GENIE_ESP32C5_BOOT_GPIO}"

if wait_for_iface "${GENIE_WIFI_IFACE:-wlan0}" 30; then
    log "ESP32-C5 ready: ${GENIE_WIFI_IFACE:-wlan0}"
else
    die "ESP32-C5 flashed but ${GENIE_WIFI_IFACE:-wlan0} did not appear"
fi

log "flashing ESP32-H2 Thread RCP firmware"
enter_bootloader "${GENIE_ESP32H2_EN_GPIO}" "${GENIE_ESP32H2_BOOT_GPIO}"
esptool.py --port "${GENIE_ESP32H2_UART}" --baud 460800 \
    write_flash 0x0 "${GENIE_ESP32H2_FIRMWARE}"
normal_boot "${GENIE_ESP32H2_EN_GPIO}" "${GENIE_ESP32H2_BOOT_GPIO}"

log "ESP32 provisioning complete"
touch /data/config/.genie_esp32_provisioned
