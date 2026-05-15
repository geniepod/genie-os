#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

CONFIG_FILE="${GENIE_CONFIG:-${REPO_ROOT}/configs/geniepod-home-v1.env}"
SKIP_MFI=0
CLEAN=0
WORK_DIR_OVERRIDE=""

usage() {
    cat <<'USAGE'
Usage: scripts/build-jetpack-image.sh [options]

Build a GeniePod Home JetPack/L4T rootfs and optionally generate an NVIDIA
mass-flash image.

Options:
  --config PATH       Build profile to source
  --work-dir PATH     Override GENIE_WORK_DIR
  --skip-mfi          Stop after preparing Linux_for_Tegra/rootfs
  --clean             Remove the existing Linux_for_Tegra work tree first
  -h, --help          Show this help

Required inputs:
  BSP_TARBALL=/path/to/Jetson_Linux_R36.4*_aarch64.tbz2
  ROOTFS_TARBALL=/path/to/Tegra_Linux_Sample-Root-Filesystem_R36.4*_aarch64.tbz2

Optional:
  BSP_URL and ROOTFS_URL can be set instead of local tarballs when direct
  download URLs are available.
USAGE
}

log() {
    printf '[genie-os] %s\n' "$*"
}

die() {
    printf '[genie-os] ERROR: %s\n' "$*" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --config)
            CONFIG_FILE="$2"
            shift 2
            ;;
        --work-dir)
            WORK_DIR_OVERRIDE="$2"
            shift 2
            ;;
        --skip-mfi)
            SKIP_MFI=1
            shift
            ;;
        --clean)
            CLEAN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1"
            ;;
    esac
done

[[ -f "${CONFIG_FILE}" ]] || die "config file not found: ${CONFIG_FILE}"
# shellcheck source=/dev/null
source "${CONFIG_FILE}"

if [[ -n "${WORK_DIR_OVERRIDE}" ]]; then
    GENIE_WORK_DIR="${WORK_DIR_OVERRIDE}"
    GENIE_DOWNLOAD_DIR="${GENIE_WORK_DIR}/downloads"
    GENIE_ARTIFACTS_DIR="${GENIE_WORK_DIR}/artifacts"
fi

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

download_file() {
    local url="$1"
    local out="$2"

    if command -v curl >/dev/null 2>&1; then
        curl -L --fail -o "${out}" "${url}"
    elif command -v wget >/dev/null 2>&1; then
        wget -O "${out}" "${url}"
    else
        die "curl or wget is required to download ${url}"
    fi
}

resolve_tarball() {
    local explicit_path="$1"
    local url="$2"
    local label="$3"

    if [[ -n "${explicit_path}" && -f "${explicit_path}" ]]; then
        printf '%s\n' "${explicit_path}"
        return
    fi

    if [[ -n "${url}" ]]; then
        mkdir -p "${GENIE_DOWNLOAD_DIR}"
        local out="${GENIE_DOWNLOAD_DIR}/${url##*/}"
        if [[ ! -f "${out}" ]]; then
            log "downloading ${label}: ${url}"
            download_file "${url}" "${out}"
        fi
        printf '%s\n' "${out}"
        return
    fi

    die "${label} tarball not found. Set ${label}_TARBALL or ${label}_URL."
}

copy_optional_dir() {
    local source_dir="$1"
    local dest_dir="$2"
    local label="$3"

    if [[ -n "${source_dir}" && -d "${source_dir}" ]]; then
        log "copying ${label} from ${source_dir}"
        sudo mkdir -p "${dest_dir}"
        sudo cp -a "${source_dir}/." "${dest_dir}/"
    else
        log "skipping ${label}; source not found"
    fi
}

systemctl_root() {
    local rootfs="$1"
    shift

    if command -v systemctl >/dev/null 2>&1; then
        sudo systemctl --root="${rootfs}" "$@" >/dev/null 2>&1 || true
    fi
}

enable_unit_fallback() {
    local rootfs="$1"
    local unit="$2"

    sudo mkdir -p "${rootfs}/etc/systemd/system/multi-user.target.wants"
    sudo ln -sf "../${unit}" "${rootfs}/etc/systemd/system/multi-user.target.wants/${unit}"
}

write_build_info() {
    local rootfs="$1"
    local git_rev="unknown"

    if git -C "${REPO_ROOT}" rev-parse --short HEAD >/dev/null 2>&1; then
        git_rev="$(git -C "${REPO_ROOT}" rev-parse --short HEAD)"
    fi

    sudo mkdir -p "${rootfs}/etc/genie-os"
    sudo tee "${rootfs}/etc/genie-os/build-info.env" >/dev/null <<EOF
GENIE_PRODUCT_ID=${GENIE_PRODUCT_ID}
GENIE_PRODUCT_NAME=${GENIE_PRODUCT_NAME}
JETPACK_VERSION=${JETPACK_VERSION}
JETPACK_PACKAGE_VERSION=${JETPACK_PACKAGE_VERSION}
L4T_RELEASE=${L4T_RELEASE}
CUDA_VERSION=${CUDA_VERSION}
BOARD_TARGET=${BOARD_TARGET}
EXTERNAL_DEVICE=${EXTERNAL_DEVICE}
BUILD_DATE_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)
GENIE_OS_GIT_REV=${git_rev}
EOF
}

need_cmd tar
need_cmd sudo

mkdir -p "${GENIE_WORK_DIR}" "${GENIE_DOWNLOAD_DIR}" "${GENIE_ARTIFACTS_DIR}"

BSP_PATH="$(resolve_tarball "${BSP_TARBALL}" "${BSP_URL}" "BSP")"
ROOTFS_PATH="$(resolve_tarball "${ROOTFS_TARBALL}" "${ROOTFS_URL}" "ROOTFS")"

L4T_DIR="${GENIE_WORK_DIR}/Linux_for_Tegra"
ROOTFS_DIR="${L4T_DIR}/rootfs"

if [[ "${CLEAN}" == "1" ]]; then
    log "removing existing work tree: ${L4T_DIR}"
    sudo rm -rf "${L4T_DIR}"
fi

if [[ ! -d "${L4T_DIR}" ]]; then
    log "extracting BSP into ${GENIE_WORK_DIR}"
    tar -xf "${BSP_PATH}" -C "${GENIE_WORK_DIR}"
else
    log "using existing BSP work tree: ${L4T_DIR}"
fi

[[ -d "${L4T_DIR}" ]] || die "Linux_for_Tegra was not created by BSP extraction"
sudo mkdir -p "${ROOTFS_DIR}"

if [[ ! -f "${ROOTFS_DIR}/.genie-rootfs-extracted" ]]; then
    log "extracting sample rootfs"
    sudo tar -xpf "${ROOTFS_PATH}" -C "${ROOTFS_DIR}"
    sudo touch "${ROOTFS_DIR}/.genie-rootfs-extracted"
else
    log "sample rootfs already extracted"
fi

if [[ ! -f "${ROOTFS_DIR}/.genie-apply-binaries-done" ]]; then
    log "applying NVIDIA L4T binaries"
    (cd "${L4T_DIR}" && sudo ./apply_binaries.sh)
    sudo touch "${ROOTFS_DIR}/.genie-apply-binaries-done"
else
    log "NVIDIA binaries already applied"
fi

log "installing GeniePod rootfs overlay"
sudo cp -a "${REPO_ROOT}/rootfs-overlay/." "${ROOTFS_DIR}/"
sudo chmod +x "${ROOTFS_DIR}/opt/genie/factory/"*.sh

copy_optional_dir "${GENIE_CORE_BIN_DIR}" "${ROOTFS_DIR}/opt/genie/bin" "genie-core binaries"
copy_optional_dir "${GENIE_MODELS_DIR}" "${ROOTFS_DIR}/data/models" "AI models"
copy_optional_dir "${GENIE_CONFIG_DIR}" "${ROOTFS_DIR}/etc/genie" "product config"
copy_optional_dir "${GENIE_FIRMWARE_DIR}" "${ROOTFS_DIR}/opt/genie/firmware" "ESP32 firmware"
copy_optional_dir "${GENIE_ESP_HOSTED_DIR}" "${ROOTFS_DIR}/opt/genie/esp-hosted" "ESP-Hosted host artifacts"
copy_optional_dir "${GENIE_CARRIER_DTB_DIR}" "${L4T_DIR}/kernel/dtb" "custom carrier DTB artifacts"
copy_optional_dir "${GENIE_PINMUX_DIR}" "${L4T_DIR}/bootloader" "custom carrier pinmux artifacts"

log "masking and disabling desktop/unneeded services in rootfs"
systemctl_root "${ROOTFS_DIR}" mask \
    gdm3.service lightdm.service cups.service cups-browsed.service \
    ModemManager.service whoopsie.service apport.service \
    nv-l4t-usb-device-mode.service
systemctl_root "${ROOTFS_DIR}" disable \
    snapd.service snapd.socket snapd.seeded.service packagekit.service \
    unattended-upgrades.service bluetooth.service

log "enabling GeniePod boot services"
systemctl_root "${ROOTFS_DIR}" enable \
    genie-first-boot.service genie-esp-hosted.service genie-health.service \
    fstrim.timer systemd-timesyncd.service
enable_unit_fallback "${ROOTFS_DIR}" "genie-first-boot.service"
enable_unit_fallback "${ROOTFS_DIR}" "genie-esp-hosted.service"
enable_unit_fallback "${ROOTFS_DIR}" "genie-health.service"

if [[ "${GENIE_CHROOT_TRIM}" == "1" ]]; then
    log "running optional chroot package trim"
    sudo chroot "${ROOTFS_DIR}" /bin/bash -lc '
        apt-get remove -y ubuntu-desktop gdm3 gnome-* nautilus* firefox* || true
        apt-get autoremove -y || true
        rm -rf /usr/local/cuda/samples /usr/share/doc/cuda-* || true
    '
else
    log "skipping chroot package trim; set GENIE_CHROOT_TRIM=1 to enable"
fi

write_build_info "${ROOTFS_DIR}"

log "rootfs is ready: ${ROOTFS_DIR}"

if [[ "${SKIP_MFI}" == "1" ]]; then
    log "skipping mass-flash generation"
    exit 0
fi

log "generating mass-flash package for ${BOARD_TARGET} on ${EXTERNAL_DEVICE}"
FLASH_ARGS=(sudo ./tools/kernel_flash/l4t_initrd_flash.sh --no-flash --massflash "${MASSFLASH_COUNT}" --showlogs)
if [[ -n "${FLASH_XML}" ]]; then
    FLASH_ARGS+=(-c "${FLASH_XML}")
fi
FLASH_ARGS+=("${BOARD_TARGET}" "${EXTERNAL_DEVICE}")

(cd "${L4T_DIR}" && "${FLASH_ARGS[@]}")

log "mass-flash generation complete"
log "look under ${L4T_DIR} for the generated mfi_* package"
