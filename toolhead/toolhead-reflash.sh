#!/bin/sh
# Called by udev when the Sovol toolhead bootloader (0483:5740) appears.
# udev can fire twice (live event + coldplug replay): only one instance may talk to the port.
exec 9>/run/toolhead-reflash.lock
flock -n 9 || { echo "$(date) another instance running, exiting"; exit 0; }
dev="$1"; fw=/home/sovol/extra_mcu.bin
echo "$(date) start on $dev"
i=0
while [ $i -lt 60 ]; do
  i=$((i+1))
  if [ ! -e "/dev/$dev" ]; then
    echo "attempt $i: /dev/$dev gone, waiting for Klipper to enumerate"
    for t in $(seq 1 30); do
      if ls /dev/serial/by-id/usb-Klipper_* >/dev/null 2>&1; then
        echo "$(date) Klipper is back: SUCCESS"; rm -f /etc/udev/rules.d/99-toolhead.rules; exit 0
      fi
      sleep 1
    done
    echo "$(date) Klipper did not come back"; exit 1
  fi
  /root/hid-flash "$fw" "$dev"; rc=$?
  if [ $rc -eq 0 ]; then
    echo "$(date) SUCCESS on attempt $i"
    rm -f /etc/udev/rules.d/99-toolhead.rules
    exit 0
  fi
  echo "attempt $i failed (rc=$rc)"; sleep 0.1
done
exit 1
