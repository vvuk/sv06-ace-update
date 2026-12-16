#!/bin/sh
# Choose which kernel Sovol's vendor U-Boot boots on the SV06 ACE, by setting the Android
# bootloader message ("BCB") in the misc partition:
#   mainline  BCB = "boot-recovery": U-Boot boots the *recovery* partition (our mainline boot.img)
#   vendor    BCB cleared:            U-Boot boots the *boot* partition (Sovol's 5.10 kernel)
#   status    show the current setting
# Rockchip U-Boot reads the BCB at 16 KiB into misc, plain Android at 0. Both are written.
# One-shot alternative that writes nothing: systemctl reboot --reboot-argument=recovery
set -eu
MISC=/dev/disk/by-partlabel/misc
[ -b "$MISC" ] || { echo "no misc partition at $MISC" >&2; exit 1; }

bcb() { dd if="$MISC" bs=32 skip="$1" count=1 status=none | tr -d '\000'; }
setbcb() {   # $1 = command string ("" to clear)
	for blk in 0 512; do   # 32-byte blocks: offset 0 and 16384
		{ printf '%s' "$1"; head -c $((32 - ${#1})) /dev/zero; } |
			dd of="$MISC" bs=32 seek="$blk" count=1 conv=notrunc,fsync status=none
	done
	sync
}

case "${1:-status}" in
mainline) setbcb boot-recovery ;;
vendor)   setbcb "" ;;
status)   ;;
*) echo "usage: $0 mainline|vendor|status" >&2; exit 2 ;;
esac
c0=$(bcb 0); c16=$(bcb 512)
echo "misc BCB @0: '${c0}'  @16K: '${c16}'"
[ "$c16" = boot-recovery ] && echo "next boot: mainline (recovery partition)" || echo "next boot: vendor 5.10 (boot partition)"
