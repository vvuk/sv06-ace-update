#!/bin/bash
# Runs inside the arm64 chroot (qemu) from build-rootfs.sh. /stage holds the files carried over from the live printer.
set -euxo pipefail
: "${SOVOL_UID:?}" "${KVER:?}" "${ROOT_PARTUUID:?}"
S=/stage
export DEBIAN_FRONTEND=noninteractive LC_ALL=C

# ---- base system
echo 'en_US.UTF-8 UTF-8' > /etc/locale.gen; locale-gen; echo 'LANG=en_US.UTF-8' > /etc/default/locale
cp $S/etc/hostname /etc/hostname
H=$(cat /etc/hostname)
cat > /etc/hosts <<EOF
127.0.0.1 localhost
127.0.1.1 $H
::1       localhost ip6-localhost ip6-loopback
EOF
cat > /etc/fstab <<EOF
PARTUUID=$ROOT_PARTUUID / ext4 defaults,noatime,commit=60,x-systemd.growfs 0 1
debugfs  /sys/kernel/debug  debugfs  defaults 0 0
configfs /sys/kernel/config configfs defaults 0 0
EOF
cat > /etc/apt/sources.list.d/debian.sources <<'EOF'
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://security.debian.org/debian-security
Suites: trixie-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
rm -f /etc/apt/sources.list
# 512 MB RAM, eMMC: keep the journal small
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nStorage=persistent\nSystemMaxUse=64M\n' > /etc/systemd/journald.conf.d/size.conf

for g in i2c netdev plugdev render input moonraker-admin; do getent group $g >/dev/null || groupadd -r $g; done
# ---- user sovol (same uid/gid as the stock image so restored files keep their owner)
groupadd -g "$SOVOL_UID" sovol
useradd -u "$SOVOL_UID" -g sovol -M -d /home/sovol -s /bin/bash \
        -G sudo,tty,dialout,video,render,input,plugdev,netdev,i2c,moonraker-admin sovol
usermod -p "$(cat $S/sovol.hash)" sovol
echo '%sudo ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/90-sudo-nopasswd; chmod 440 /etc/sudoers.d/90-sudo-nopasswd
cp -a $S/home/sovol /home/
chown -R sovol:sovol /home/sovol

# ---- ssh: keep the printer's host keys so existing known_hosts entries stay valid
cp -a $S/etc/ssh/ssh_host_* /etc/ssh/

# ---- vendor kernel modules (the kernel itself stays Sovol's 5.10.160)
mkdir -p /lib/modules/$KVER/extra
cp $S/usr/lib/modules/RTL8189FS.ko /lib/modules/$KVER/extra/
# USB Ethernet (usbnet, cdc_ether, cdc_ncm, r8152, ax88179_178a, asix), built in phase2/kmod
cp $S/kmod/*.ko /lib/modules/$KVER/extra/ 2>/dev/null || true
depmod -a "$KVER"
# DHCP on any USB Ethernet adapter, preferred over Wi-Fi
cat > /etc/systemd/network/20-usb-ether.network <<'EOF2'
[Match]
Driver=r8152 r8153_ecm ax88179_178a asix cdc_ether cdc_ncm
[Network]
DHCP=yes
MulticastDNS=yes
[DHCPv4]
RouteMetric=100
EOF2
echo 8189fs > /etc/modules-load.d/wifi.conf
systemctl disable getty@tty1 || true   # keep the LCD free for a display app; re-enable with: systemctl enable --now getty@tty1
echo "options 8189fs rtw_power_mgnt=0" > /etc/modprobe.d/8189fs.conf   # no Wi-Fi power save: avoids latency spikes and the LPS-leave WARN on mainline
printf "libcomposite\nusb_f_fs\n" > /etc/modules-load.d/usb-gadget.conf   # built-in on vendor 5.10, modules on mainline (adbd)

# ---- Wi-Fi: wpa_supplicant@wlan0 + systemd-networkd DHCP (replaces makerbase-wlan0/wifibt-init)
install -m 600 $S/etc/wpa_supplicant/wpa_supplicant-wlan0.conf /etc/wpa_supplicant/wpa_supplicant-wlan0.conf
cat > /etc/systemd/network/25-wlan0.network <<'EOF'
[Match]
Name=wlan0
[Network]
DHCP=yes
MulticastDNS=yes
EOF
systemctl enable systemd-networkd systemd-resolved systemd-timesyncd wpa_supplicant@wlan0 ssh avahi-daemon
ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf || true

# ---- USB-C recovery shell (adbd, as on the stock image). Only usable with the OTG DIP switch on.
install -m 755 $S/usr/bin/usbdevice $S/usr/bin/adbd /usr/bin/
cp $S/usr/lib/systemd/system/usbdevice.service /lib/systemd/system/
[ -d $S/etc/usbdevice.d ] && cp -a $S/etc/usbdevice.d /etc/
systemctl enable usbdevice

# ---- udev: video group for the Rockchip media devices; spidev for the host MCU (bed accelerometer)
cp $S/etc/udev/rules.d/99-rockchip-permissions.rules $S/etc/udev/rules.d/88-rockchip-camera.rules /etc/udev/rules.d/

# ---- MCU flashing tools from the stock image
install -d -m 700 /root
cp -a $S/root/mcu_update.sh $S/root/extra_mcu_update.sh $S/root/hid-flash $S/root/mcu-id.sh /root/

# ---- Klipper host MCU (bed lis2dw on spidev1.0)
install -m 755 $S/usr/local/bin/klipper_mcu /usr/local/bin/klipper_mcu
cp $S/etc/systemd/system/klipper-mcu.service /etc/systemd/system/

# ---- Python environments, rebuilt for trixie's Python
as_sovol() { runuser -u sovol -- "$@"; }
# klippy: the tree's pins (cffi 1.14, greenlet 3.0.3) have no Python 3.13 builds; use upstream Klipper's current pins
as_sovol python3 -m venv /home/sovol/klippy-env
as_sovol /home/sovol/klippy-env/bin/pip install --no-cache-dir -q \
  cffi==1.17.1 pyserial==3.4 greenlet==3.1.1 Jinja2==3.1.4 markupsafe==2.1.5 python-can==3.3.4 msgspec numpy
as_sovol /home/sovol/klippy-env/bin/python -c 'import sys; sys.path.insert(0,"/home/sovol/klipper/klippy"); import chelper; chelper.get_ffi(); print("chelper OK")'

# moonraker: keep the user's checkout; relax the two pins that lack Python 3.13 builds
as_sovol python3 -m venv /home/sovol/moonraker-env
sed -e 's/^pillow==.*/pillow>=10.4 ; python_version>="3.8"/' \
    -e 's/^streaming-form-data==.*/streaming-form-data>=1.16 ; python_version>="3.8"/' \
    /home/sovol/moonraker/scripts/moonraker-requirements.txt | grep -v "python_version=='3.7'" > /tmp/mr-req.txt
cd /home/sovol/moonraker/scripts && as_sovol /home/sovol/moonraker-env/bin/pip install --no-cache-dir -q -r /tmp/mr-req.txt; cd /
[ -f /home/sovol/moonraker/scripts/moonraker-speedups.txt ] && \
  as_sovol /home/sovol/moonraker-env/bin/pip install --no-cache-dir -q -r /home/sovol/moonraker/scripts/moonraker-speedups.txt || true

# obico is dropped on purpose (user doesn't want it): remove its code, config and service entry
rm -rf /home/sovol/moonraker-obico /home/sovol/moonraker-obico-env
rm -f /home/sovol/printer_data/config/moonraker-obico.cfg /home/sovol/printer_data/config/moonraker_obico_macros.cfg \
      /home/sovol/printer_data/config/moonraker-obico-update.cfg /home/sovol/printer_data/logs/moonraker-obico.log*
sed -i '/^moonraker-obico$/d' /home/sovol/printer_data/moonraker.asvc 2>/dev/null || true

# moonraker needs polkit rights for reboot/shutdown/service control
cat > /etc/polkit-1/rules.d/moonraker.rules <<'EOF'
polkit.addRule(function(action, subject) {
    if ((action.id == "org.freedesktop.systemd1.manage-units" ||
         action.id == "org.freedesktop.login1.power-off" ||
         action.id == "org.freedesktop.login1.power-off-multiple-sessions" ||
         action.id == "org.freedesktop.login1.reboot" ||
         action.id == "org.freedesktop.login1.reboot-multiple-sessions" ||
         action.id.startsWith("org.freedesktop.packagekit.")) &&
        subject.user == "sovol") {
        return polkit.Result.YES;
    }
});
EOF

# ---- crowsnest: ustreamer was linked against bullseye libraries, rebuild it
if [ -d /home/sovol/crowsnest/bin/ustreamer ]; then
  as_sovol make -C /home/sovol/crowsnest/bin/ustreamer clean >/dev/null || true
  as_sovol make -C /home/sovol/crowsnest/bin/ustreamer -j"$(nproc)" >/dev/null || echo "WARN: ustreamer build failed"
fi
ln -sf /home/sovol/crowsnest/crowsnest /usr/local/bin/crowsnest

# ---- web UI
cp $S/etc/nginx/sites-available/mainsail /etc/nginx/sites-available/mainsail
cp $S/etc/nginx/conf.d/common_vars.conf $S/etc/nginx/conf.d/upstreams.conf /etc/nginx/conf.d/
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/mainsail /etc/nginx/sites-enabled/mainsail
nginx -t

# ---- printer services
for u in klipper moonraker crowsnest; do
  [ -f $S/etc/systemd/system/$u.service ] && cp $S/etc/systemd/system/$u.service /etc/systemd/system/
done
systemctl enable klipper klipper-mcu moonraker nginx
[ -f /etc/systemd/system/crowsnest.service ] && systemctl enable crowsnest

apt-get clean
rm -rf /var/lib/apt/lists/* /tmp/*
echo "setup-in-chroot: done"
