#!/usr/bin/env bash
set -Eeuo pipefail

HARDWARE_ENV="/etc/genie-os/hardware.env"
if [[ -f "${HARDWARE_ENV}" ]]; then
    # shellcheck source=/dev/null
    source "${HARDWARE_ENV}"
fi

STRICT="${GENIE_HEALTH_STRICT:-0}"
FAILURES=0
WARNINGS=0

check_required() {
    local name="$1"
    local command="$2"

    if bash -lc "${command}" >/dev/null 2>&1; then
        printf '[health] PASS: %s\n' "${name}"
    else
        printf '[health] FAIL: %s\n' "${name}"
        FAILURES=$((FAILURES + 1))
    fi
}

check_optional() {
    local name="$1"
    local command="$2"

    if bash -lc "${command}" >/dev/null 2>&1; then
        printf '[health] PASS: %s\n' "${name}"
    else
        printf '[health] WARN: %s\n' "${name}"
        WARNINGS=$((WARNINGS + 1))
    fi
}

NVME_DEVICE="${GENIE_NVME_DEVICE:-nvme0n1}"
WIFI_IFACE="${GENIE_WIFI_IFACE:-wlan0}"
THREAD_UART="${GENIE_THREAD_RCP_UART:-/dev/ttyTHS1}"

check_required "NVMe device ${NVME_DEVICE}" "lsblk -ndo NAME | grep -qx '${NVME_DEVICE}'"

if [[ "${GENIE_ESP_HOSTED_ENABLED:-0}" == "1" ]]; then
    check_required "WiFi interface ${WIFI_IFACE}" "ip link show '${WIFI_IFACE}'"
else
    check_optional "WiFi interface ${WIFI_IFACE}" "ip link show '${WIFI_IFACE}'"
fi

check_optional "Thread RCP UART ${THREAD_UART}" "test -e '${THREAD_UART}'"

if [[ "${GENIE_TPM_REQUIRED:-1}" == "1" ]]; then
    check_required "TPM device" "test -e /dev/tpm0 -o -e /dev/tpmrm0"
else
    check_optional "TPM device" "test -e /dev/tpm0 -o -e /dev/tpmrm0"
fi

if [[ "${GENIE_AUDIO_REQUIRED:-1}" == "1" ]]; then
    check_required "ALSA cards" "test -r /proc/asound/cards && grep -qi . /proc/asound/cards"
else
    check_optional "ALSA cards" "test -r /proc/asound/cards && grep -qi . /proc/asound/cards"
fi

check_optional "genie-core binary" "test -x /opt/genie/bin/genie-core"
check_optional "model payloads" "find /data/models -maxdepth 1 -type f | grep -q ."
check_optional "ESP32-C5 firmware" "test -s '${GENIE_ESP32C5_FIRMWARE:-/opt/genie/firmware/esp32c5_esp_hosted.bin}'"
check_optional "ESP32-H2 firmware" "test -s '${GENIE_ESP32H2_FIRMWARE:-/opt/genie/firmware/esp32h2_ot_rcp.bin}'"
check_optional "build info" "test -f /etc/genie-os/build-info.env"

printf '[health] result: %s failure(s), %s warning(s)\n' "${FAILURES}" "${WARNINGS}"

if [[ "${STRICT}" == "1" && "${FAILURES}" -gt 0 ]]; then
    exit 1
fi

exit 0
