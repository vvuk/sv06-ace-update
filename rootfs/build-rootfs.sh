#!/bin/bash
# Phase 2: build a Debian trixie rootfs for the SV06 ACE that runs on Sovol's vendor 5.10.160 kernel.
# Runs on the HOST only. Writes only under ./work and ./out. Never touches the printer.
#
# Inputs:
#   BACKUP_TAR  file-level backup of the live printer rootfs (default ./rootfs-files.tar.gz, made in README step 1); your printer state comes from here
# Output:
#   out/rootfs.img  ext4 image for the eMMC "rootfs" partition (flash with: rkdeveloptool wlx rootfs out/rootfs.img)
#
# Usage: sudo ./build-rootfs.sh            (needs mmdebstrap and qemu-user-binfmt for arm64)
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)

BACKUP_TAR=${BACKUP_TAR:-$PWD/rootfs-files.tar.gz}
SUITE=${SUITE:-trixie}
MIRROR=${MIRROR:-http://deb.debian.org/debian}
IMG_SIZE=${IMG_SIZE:-3G}          # grown to the full partition on first boot (x-systemd.growfs)
KVER=5.10.160
ROOT_PARTUUID=614e0000-0000-4b53-8000-1d28000054a9
SOVOL_UID=1002

WORK=${WORK:-$PWD/work}; OUT=${OUT:-$PWD/out}
STAGE=$WORK/stage; ROOT=$WORK/root
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ -f "$BACKUP_TAR" ] || { echo "missing $BACKUP_TAR"; exit 1; }

mkdir -p "$WORK" "$OUT"

# ---------------------------------------------------------------- 1. stage the pieces we carry over from the live printer
if [ ! -e "$STAGE/.done" ]; then
  rm -rf "$STAGE"; mkdir -p "$STAGE"
  tar -xzpf "$BACKUP_TAR" --numeric-owner --xattrs -C "$STAGE" \
    --exclude='./home/sovol/klippy-env' --exclude='./home/sovol/moonraker-env' \
    --exclude='./home/sovol/moonraker-obico-env' --exclude='./home/sovol/.cache' \
    --exclude='./home/sovol/printer_data/gcodes/sda1' \
    --wildcards \
    './home/sovol' \
    './root/mcu_update.sh' './root/extra_mcu_update.sh' './root/hid-flash' './root/mcu-id.sh' \
    './etc/ssh/ssh_host_*' \
    './etc/wpa_supplicant/wpa_supplicant-wlan0.conf' \
    './etc/nginx/sites-available/mainsail' './etc/nginx/conf.d/common_vars.conf' './etc/nginx/conf.d/upstreams.conf' \
    './etc/systemd/system/klipper.service' './etc/systemd/system/klipper-mcu.service' \
    './etc/systemd/system/moonraker.service' \
    './etc/systemd/system/crowsnest.service' \
    './etc/udev/rules.d/99-rockchip-permissions.rules' './etc/udev/rules.d/88-rockchip-camera.rules' \
    './usr/local/bin/klipper_mcu' './usr/local/bin/crowsnest' \
    './usr/lib/modules/RTL8189FS.ko' \
    './usr/bin/usbdevice' './usr/bin/adbd' './usr/lib/systemd/system/usbdevice.service' \
    './etc/shadow' './etc/hostname'
  # the stock usbdevice script sources hooks from here, if present
  tar -xzpf "$BACKUP_TAR" --numeric-owner -C "$STAGE" './etc/usbdevice.d' 2>/dev/null || true
  grep '^sovol:' "$STAGE/etc/shadow" | cut -d: -f2 > "$STAGE/sovol.hash"; rm -f "$STAGE/etc/shadow"
  touch "$STAGE/.done"
fi

# optional extra modules built against the reconstructed vendor config (../vendor-kernel-modules, README step 3)
KMOD_DIR=${KMOD_DIR:-$PWD/kmod-$KVER}
rm -rf "$STAGE/kmod"; mkdir -p "$STAGE/kmod"
cp "$KMOD_DIR"/*.ko "$STAGE/kmod/" 2>/dev/null || echo "no extra modules in $KMOD_DIR (USB-Ethernet on the vendor kernel will be unavailable)"

# ---------------------------------------------------------------- 2. bootstrap trixie
PKGS=(
  systemd-sysv systemd-resolved systemd-timesyncd udev dbus kmod polkitd
  iproute2 iw wpasupplicant wireless-regdb rfkill avahi-daemon libnss-mdns
  openssh-server sudo locales ca-certificates curl wget git less vim-tiny htop rsync zstd
  usbutils i2c-tools evtest libdrm-tests fbset v4l-utils crudini
  python3 python3-venv python3-dev build-essential libffi-dev
  libjpeg-dev zlib1g-dev libsodium-dev liblmdb-dev libopenjp2-7 libcurl4-openssl-dev libssl-dev
  libevent-dev libbsd-dev
  firmware-realtek
  nginx
)
rm -rf "$ROOT"
mmdebstrap --arch=arm64 --variant=minbase --components="main,non-free-firmware" \
  --include="$(IFS=,; echo "${PKGS[*]}")" \
  --customize-hook='mkdir -p "$1/stage"' \
  --customize-hook="sync-in $STAGE /stage" \
  --customize-hook="upload $HERE/setup-in-chroot.sh /setup-in-chroot.sh" \
  --customize-hook="chroot \"\$1\" env SOVOL_UID=$SOVOL_UID KVER=$KVER ROOT_PARTUUID=$ROOT_PARTUUID bash /setup-in-chroot.sh" \
  --customize-hook='rm -rf "$1/stage" "$1/setup-in-chroot.sh"' \
  "$SUITE" "$ROOT" "$MIRROR"

# ---------------------------------------------------------------- 3. make the ext4 image
# Only ext4 features the vendor 5.10 kernel handles (stock image: metadata_csum, 64bit, no orphan_file).
rm -f "$OUT/rootfs.img"
truncate -s "$IMG_SIZE" "$OUT/rootfs.img"
mkfs.ext4 -F -q -L rootfs -O ^orphan_file,^metadata_csum_seed -I 256 -d "$ROOT" "$OUT/rootfs.img"
e2fsck -fn "$OUT/rootfs.img"
sha256sum "$OUT/rootfs.img" | tee "$OUT/rootfs.img.sha256"
echo "OK: $OUT/rootfs.img"
