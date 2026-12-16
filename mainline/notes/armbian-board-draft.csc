# Sovol SV06 ACE mainboard: Rockchip RK3308B-S, 512MB DDR3, 8GB eMMC, RTL8189FS SDIO Wi-Fi, 480x272 RGB LCD
# DRAFT, modeled on config/boards/luckfox-rk3308b-nova.conf and rock-s0.conf (armbian/build 7a4aa9b, 2026-12-15).
# .csc = community supported / unofficial.
BOARD_NAME="Sovol SV06 ACE"
BOARD_VENDOR="sovol"
BOARDFAMILY="rockchip64"
BOARD_MAINTAINER=""
INTRODUCED="2026"

BOOT_SOC="rk3308"
BOOTCONFIG="sovol-sv06-ace-rk3308_defconfig"      # new: add via patch/u-boot/v2026.07/board_sv06ace/
BOOT_FDT_FILE="rockchip/rk3308-sovol-sv06-ace.dtb" # new: patch/kernel/archive/rockchip64-<ver>/dt/

KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"

DEFAULT_CONSOLE="serial"
SERIALCON="ttyS3"                  # UART3 m1 @ 0xff0d0000, 1500000 baud
HAS_VIDEO_OUTPUT="yes"             # only once the rk3308 VOP patch is carried (see README)
# The Rock S0 and Nova blacklist rockchipdrm (no VOP support); we need it for the panel:
MODULES_BLACKLIST="analogix_dp dw_mipi_dsi dw_hdmi gpu_sched lima hantro_vpu panfrost"

BOOTBRANCH_BOARD="tag:v2026.07"
BOOTPATCHDIR="v2026.07"
BOOT_SCENARIO="binman"
BOOTFS_TYPE="ext4"
IMAGE_PARTITION_TABLE="gpt"
# No uart3_m1 blob exists in rkbin or armbian/rkbin. Generated from rkbin
# rk3308_ddr_589MHz_uart2_m1_v2.11.bin with ddrbin_tool (uart id=3, iomux=1, 1500000).
# Put it in the rkbin cache, or ship it from userpatches and point DDR_BLOB at it.
DDR_BLOB="rk33/rk3308_ddr_589MHz_uart3_m1_v2.11.bin"
BL31_BLOB="rk33/rk3308_bl31_v2.26.elf"
FORCE_UBOOT_UPDATE="yes"
OVERLAY_PREFIX_BOARD="rk3308"

# Klipper host bits: spidev for the bed accelerometer, dtc for overlays
PACKAGE_LIST_BOARD="device-tree-compiler"

function post_family_config__sv06ace_boot() {
	# needs a new config/bootscripts/boot-rockchip64-ttyS3.cmd (copy of the ttyS4 one with console=ttyS3)
	declare -g BOOTSCRIPT="boot-rockchip64-ttyS3.cmd:boot.cmd"
}

function pre_install_kernel_debs__sv06ace_cma() {
	# 512MB RAM. The 480x272x4 framebuffer needs <1MB but the VOP has no IOMMU, so keep some CMA.
	display_alert "$BOARD" "set CMA size to 16MB due to small DRAM size"
	run_host_command_logged echo "extraargs=cma=16M" ">>" "${SDCARD}"/boot/armbianEnv.txt
}
