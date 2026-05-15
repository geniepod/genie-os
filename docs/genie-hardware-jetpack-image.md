# GeniePod Home Custom JetPack Image

This document captures the local OrinClaw / GeniePod design inputs used to
start the `genie-os` image builder.

## Answer

Yes, we can build a custom JetPack image for the GeniePod Home
`genie-hardware` carrier. The repo now has the first image-builder scaffold:

- `scripts/build-jetpack-image.sh` prepares an L4T rootfs and mass-flash image
- `scripts/flash-geniepod.sh` flashes a generated mass-flash package
- `rootfs-overlay/` carries systemd units, first-boot provisioning hooks,
  health checks, sysctl hardening, and service trimming
- `configs/geniepod-home-v1.env` pins the initial build profile

The image is ready for devkit-level rootfs work now. It becomes a true custom
carrier image after `genie-hardware` provides the generated pinmux, board DTB,
and exact Jetson GPIO assignments.

## Local Design Inputs

Sources read locally:

- `../OrinClaw/geniepod/home-hardware-layout-spec.md`
- `../OrinClaw-Hardware/docs/OrinClaw-Hardware-Design-Requirements.md`
- `../OrinClaw-Hardware/docs/OrinClaw-Block-Diagram.md`
- `../OrinClaw-Hardware/docs/OrinClaw-ESP-Hosted-Integration.md`
- `../OrinClaw-Hardware/docs/OrinClaw-ESP32-Flash-OTA.md`
- `../OrinClaw-Hardware/docs/OrinClaw-Schematic-Review-V1.md`
- `../OrinClaw/engineering/OrinClaw-JetPack-Install-Profile.md`
- `../OrinClaw/engineering/OrinClaw-L4T-Customization.md`
- `../OrinClaw/engineering/OrinClaw-Production-Flash-Guide.md`
- `../OrinClaw/geniepod/github-organization-revision.md`
- `../OrinClaw/geniepod/v1-product-direction.md`

## Target Image Profile

Pinned from the local JetPack install profile:

| Layer | Decision |
| --- | --- |
| JetPack | 6.2.1+b38 |
| L4T | R36.4.7 |
| CUDA | 12.6 runtime required |
| CUDA x-AI | Runtime required |
| cuDNN | Runtime required |
| TensorRT | Runtime required |
| DLA compiler | Required |
| NVIDIA container runtime | Required |
| CUDA toolkit | Production skip, devkit optional |
| GStreamer / Multimedia / OpenCV / VPI / DeepStream / GXF | Production skip for V1 |

This matches the current Genie AI runtime target:

```text
/etc/nv_tegra_release: R36, REVISION 4.7
nvidia-jetpack: 6.2.1+b38
runtime banner: L4T 36.4, CUDA 12.6
```

The production goal remains a headless appliance image: no desktop, no public
display behavior, minimal services, hardened sysctl defaults, and systemd
units for hardware bring-up.

## Hardware Assumptions

The newest local hardware docs define these V1 assumptions:

| Subsystem | Image requirement |
| --- | --- |
| Compute | Jetson Orin Nano 8GB module |
| Storage | 512 GB M.2 NVMe 2280, PCIe Gen3 x4, boot on NVMe |
| Power | USB-C PD only, no V1 battery, no PoE |
| Public I/O | USB-C PD power and RJ45 only |
| Service I/O | Hidden USB-A and hidden USB-C data are service paths |
| Display | No public HDMI / DP / USB-C display output in V1 |
| WiFi/BLE | ESP32-C5 with ESP-Hosted-NG over SPI, exposed as `wlan0` and `hci0` |
| Thread/Matter | ESP32-H2 OpenThread RCP over UART to `ot-br-posix` |
| Audio input | Top mic daughterboard: ES7210 plus 4x IM73A135 |
| Audio output | 2x TAS5825M on shared speaker TDM plus I2C control |
| LEDs | Jetson-controlled SKC6812 RGBW lower light seam |
| Security | TPM2 device for LUKS/key sealing path |

## BSP Work Still Needed From genie-hardware

The image builder must not invent board-specific pins. These items need to come
from `genie-hardware`:

1. NVIDIA pinmux workbook export for the custom carrier.
2. Ball/net/spreadsheet-row cross-reference for each used GPIO and bus.
3. Generated pinmux DTSI files from NVIDIA's official flow.
4. Board DTS/DTB with:
   - ESP32-C5 SPI bus enabled
   - ESP32-C5 handshake/data-ready/reset/boot GPIOs
   - ESP32-H2 UART plus reset/boot GPIOs
   - ES7210 audio capture path
   - TAS5825M speaker TDM/I2C path
   - SKC6812 RGBW LED GPIO
   - TPM2 SPI/I2C node
   - unused camera/display paths disabled
5. ESP-Hosted-NG host module rebuilt against the exact L4T kernel.
6. ESP32-C5 and ESP32-H2 firmware binaries for first boot provisioning.

Until those land, `rootfs-overlay/etc/genie-os/hardware.env` keeps the GPIOs
empty and disables ESP-Hosted/provisioning by default.

## Build

```bash
BSP_TARBALL=/path/to/Jetson_Linux_R36.4*_aarch64.tbz2 \
ROOTFS_TARBALL=/path/to/Tegra_Linux_Sample-Root-Filesystem_R36.4*_aarch64.tbz2 \
./scripts/build-jetpack-image.sh
```

For rootfs-only iteration:

```bash
BSP_TARBALL=/path/to/Jetson_Linux_R36.4*_aarch64.tbz2 \
ROOTFS_TARBALL=/path/to/Tegra_Linux_Sample-Root-Filesystem_R36.4*_aarch64.tbz2 \
./scripts/build-jetpack-image.sh --skip-mfi
```

For a custom carrier build after BSP artifacts exist:

```bash
GENIE_CARRIER_DTB_DIR=/path/to/genie-hardware/bsp/dtb \
GENIE_PINMUX_DIR=/path/to/genie-hardware/bsp/pinmux \
BOARD_TARGET=<custom-board-target> \
BSP_TARBALL=/path/to/Jetson_Linux_R36.4*_aarch64.tbz2 \
ROOTFS_TARBALL=/path/to/Tegra_Linux_Sample-Root-Filesystem_R36.4*_aarch64.tbz2 \
./scripts/build-jetpack-image.sh
```

## Factory Behavior

On first boot the image:

1. Creates the `genie` runtime user and `/data` directories.
2. Applies sysctl hardening and enables trim/time sync.
3. Optionally flashes ESP32-C5 and ESP32-H2 from `/opt/genie/firmware`.
4. Runs `/opt/genie/factory/health-check.sh`.
5. Writes `/data/config/.genie_first_boot_done`.

ESP32 provisioning is intentionally disabled until the custom GPIOs are filled
in. To enable factory mode, set these in `/etc/genie-os/hardware.env`:

```bash
GENIE_PROVISION_ESP32_ON_FIRST_BOOT="1"
GENIE_REQUIRE_ESP32_PROVISIONING="1"
GENIE_ESP_HOSTED_ENABLED="1"
GENIE_HEALTH_STRICT="1"
```

Then fill every `GENIE_ESP32*GPIO` and `GENIE_ESP_HOSTED_*GPIO` value from the
pinmux workbook.
