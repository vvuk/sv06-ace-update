#!/bin/sh
# SV06 ACE bed accelerometer (LIS2DW on spidev1.0) under the mainline 6.18
# kernel: runtime workaround until the kernel has patches/0002. Run as root on
# the printer, before anything reads the chip. A reboot undoes it.
#
# The RK3308 can put SPI1 on two pin sets. GRF_SOC_CON5 (0xff000314) bit 9
# picks the set MISO listens to: 0 = m0 (GPIO3), 1 = m1 (GPIO2, used here).
# Mainline's pinctrl driver has no route entry for SPI1, so the bit stays 0 and
# every read returns 0x00.
# Needs /dev/mem (CONFIG_DEVMEM) and python3.
set -eu

python3 -I - <<'EOF2'
import mmap, os, struct, sys
fd = os.open('/dev/mem', os.O_RDWR | os.O_SYNC)
m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=0xff000000)
# The high half is the write mask, so this changes bit 9 only.
struct.pack_into('<I', m, 0x314, 1 << (9 + 16) | 1 << 9)
v = struct.unpack_from('<I', m, 0x314)[0]
print('ff000314: %08x' % v)
sys.exit(0 if v & 1 << 9 else 'SPI1 MISO route bit did not stick')
EOF2
