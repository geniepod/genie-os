#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

CONFIG_FILE="${GENIE_CONFIG:-${REPO_ROOT}/configs/geniepod-home-v1.env}"

usage() {
    cat <<'USAGE'
Usage: scripts/flash-geniepod.sh [options] MFI_DIR [SERIAL]

Flash one GeniePod Home unit from an NVIDIA mass-flash package.

Options:
  --config PATH       Build profile to source
  -h, --help          Show this help

The target board must be in NVIDIA USB recovery mode.
USAGE
}

die() {
    printf '[genie-flash] ERROR: %s\n' "$*" >&2
    exit 1
}

log() {
    printf '[genie-flash] %s\n' "$*"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --config)
            CONFIG_FILE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --*)
            die "unknown option: $1"
            ;;
        *)
            break
            ;;
    esac
done

[[ -f "${CONFIG_FILE}" ]] || die "config file not found: ${CONFIG_FILE}"
# shellcheck source=/dev/null
source "${CONFIG_FILE}"

MFI_DIR="${1:-}"
SERIAL="${2:-GP-$(date -u +%Y%m%d)-001}"

[[ -n "${MFI_DIR}" ]] || die "MFI_DIR is required"
[[ -d "${MFI_DIR}" ]] || die "MFI_DIR not found: ${MFI_DIR}"

if ! command -v lsusb >/dev/null 2>&1; then
    die "lsusb is required to verify recovery mode"
fi

if ! lsusb | grep -qi "NVIDIA"; then
    die "no NVIDIA Jetson detected in USB recovery mode"
fi

FLASH_SCRIPT="$(find "${MFI_DIR}" -maxdepth 1 -type f -name 'mfi_*.sh' | head -n 1)"
[[ -n "${FLASH_SCRIPT}" ]] || die "no mfi_*.sh script found in ${MFI_DIR}"

LOG_DIR="${MFI_DIR}/logs"
mkdir -p "${LOG_DIR}"

log "product: ${GENIE_PRODUCT_NAME}"
log "serial: ${SERIAL}"
log "flashing with ${FLASH_SCRIPT}"

(cd "${MFI_DIR}" && sudo "./$(basename "${FLASH_SCRIPT}")" 2>&1 | tee "${LOG_DIR}/${SERIAL}.log")

log "flash complete"
log "log: ${LOG_DIR}/${SERIAL}.log"
