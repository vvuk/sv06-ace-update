#!/bin/bash
# Build an RK3308 maskrom loader whose usbplug has no 32 MiB read limit.
#
# Rockchip's usbplug (rockusb) refuses reads past LBA 32*2048 (RKUSB_READ_LIMIT_ADDR in U-Boot's
# cmd/rockusb.c): it returns 0xCC fill while reporting success, so `rkdeveloptool rl` of the whole
# eMMC silently gives garbage after 32 MiB. Writes are not limited.
# The fix patches one instruction in rkbin's rk3308_usbplug_v1.46.bin:
#   file offset 0x169fc: mov w10,#0x10000 (2a00a052)  ->  mov w10,#-1 (0a008012)
#
# Needs a rkbin checkout (https://github.com/rockchip-linux/rkbin) in $RKBIN.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
RKBIN=${RKBIN:?set RKBIN to a rkbin checkout}
W=$(mktemp -d); mkdir -p "$W/bin"
cp "$RKBIN/bin/rk33/rk3308_ddr_589MHz_uart2_m1_v2.11.bin" "$RKBIN/bin/rk33/rk3308_miniloader_v1.43.bin" "$W/bin/"
U="$W/bin/rk3308_usbplug_v1.46-nolimit.bin"
cp "$RKBIN/bin/rk33/rk3308_usbplug_v1.46.bin" "$U"
echo "01c60ad77c0333534800840ae4f9a2d1f3e8c5d1ef6cde42ca64a929c7aff91d  $RKBIN/bin/rk33/rk3308_usbplug_v1.46.bin" | sha256sum -c --quiet
[ "$(xxd -s 0x169fc -l 4 -p "$U")" = 2a00a052 ] || { echo "unexpected bytes at 0x169fc"; exit 1; }
printf '\x0a\x00\x80\x12' | dd of="$U" bs=1 seek=$((0x169fc)) conv=notrunc status=none
cp "$HERE/RK3308-nolimit.ini" "$W/"
( cd "$W" && "$RKBIN/tools/boot_merger" RK3308-nolimit.ini >/dev/null )
cp "$W/rk3308_loader_v2.11_nolimit.bin" "$HERE/"
echo "built $HERE/rk3308_loader_v2.11_nolimit.bin"
echo "use:  rkdeveloptool db rk3308_loader_v2.11_nolimit.bin   (board in maskrom)"
