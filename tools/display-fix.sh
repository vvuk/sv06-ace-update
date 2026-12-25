#!/bin/sh
# SV06 ACE display under the mainline 6.18 kernel: runtime workaround for two
# kernel bugs, until the kernel patch fixes them. Run as root on the printer,
# after boot. A reboot undoes all of it; a DRM modeset undoes the VOP part.
#
#  1. VOP pixel clock edge: mainline rockchip_drm_vop.c sets rgb_dclk_pol = 1
#     for every RGB panel; the vendor driver derives it from the panel's bus
#     flags, which gives 0 here. Wrong edge: the picture fades and fine
#     detail is scrambled.
#  2. RK3308B iomux of GPIO2_C0 (LCD D23, red bit 7): the B variant keeps its
#     mux at GRF 0x610 bits 8-10; mainline's plain-RK3308 table writes GRF
#     0x50 bits 0-1 instead, so the pin stays a GPIO. Wrong colours, cyan
#     greys, vertical lines on flat colours.
#
# Also as the vendor kernel (slightly better, not needed): the pixel clock on
# the integer divider (VPLL0 / 131 = 9.005 MHz) and the VOP AXI setting.
# Needs /dev/mem (CONFIG_DEVMEM) and python3.
set -eu

reg() {   # reg ADDR [VALUE]: write VALUE if given, print the register
	python3 -I - "$@" <<'EOF'
import mmap, os, struct, sys
a = int(sys.argv[1], 0); base = a & ~0xfff; off = a & 0xfff
fd = os.open('/dev/mem', os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=base)
if len(sys.argv) > 2:
    struct.pack_into('<I', m, off, int(sys.argv[2], 0))
print('%08x: %08x' % (a, struct.unpack_from('<I', m, off)[0]))
EOF
}

reg 0xff000610 0x07000300     # GRF: GPIO2_C0 -> LCDC D23, func 3 (write-masked)
reg 0xff000050 0x00030000     # GRF: clear mainline's write for the plain RK3308 layout
d=$(reg 0xff2e0020 | awk '{print $2}')
reg 0xff2e0020 "$(printf '0x%08x' $(( 0x$d & ~2 )))"   # VOP DSP_CTRL0: rgb_dclk_pol = 0
reg 0xff500120 0xccff0482     # CRU CLKSEL8: dclk_vop integer path, VPLL0 / 131
reg 0xff2e0014 0x001e1000     # VOP SYS_CTRL1: AXI outstanding 30, enabled
reg 0xff2e0000 0x1            # VOP REG_CFG_DONE
