#!/bin/bash
# RAM-boot /boot/sv06ace/{Image,dtb} from the Debian rootfs via Sovol's U-Boot (no partition writes).
# usage: PRINTER=<ssh host> ramboot.sh LOGFILE [SECONDS]
# Needs the debug UART on $SERIAL (default /dev/ttyACM0, 1500000 baud); see sercon.py.
PRINTER=${PRINTER:-sovol.local}
T=$(dirname "$0"); L=${1:?log}; S=${2:-150}; C=$(mktemp)
($T/sercon.py uboot 150 > $C 2>&1 &); sleep 1
ssh -o ConnectTimeout=5 "$PRINTER" "sudo systemctl stop klipper; sudo reboot" 2>/dev/null || { adb shell "systemctl stop klipper; reboot" 2>/dev/null || $T/sercon.py cmd "sudo reboot" 2 >/dev/null; }
for i in $(seq 1 75); do grep -q "got U-Boot prompt" $C && break; sleep 2; done
grep -q "got U-Boot prompt" $C || { echo "no U-Boot prompt"; exit 1; }
ROOT_PARTUUID=${ROOT_PARTUUID:-614e0000-0000-4b53-8000-1d28000054a9}
$T/sercon.py cmd "setenv bootargs \"earlycon=uart8250,mmio32,0xff0d0000 console=ttyS3,1500000n8 root=PARTUUID=$ROOT_PARTUUID rootfstype=ext4 rootwait rw\"" 3 >/dev/null
$T/sercon.py cmd 'ext4load mmc 0:6 0x00280000 /boot/sv06ace/Image' 30 | tail -1
$T/sercon.py cmd 'ext4load mmc 0:6 0x08300000 /boot/sv06ace/rk3308-sovol-sv06-ace.dtb' 10 | tail -1
$T/sercon.py cmd 'booti 0x00280000 - 0x08300000' "$S" > "$L"
grep -n -i -E "Linux version|Kernel panic|Oops|HARDWARE PROTECTION|Call trace|login:" "$L" | head
