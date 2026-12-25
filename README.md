# Replacing the stock Linux on a Sovol SV06 ACE (RK3308B-S)

These are working notes from doing this on one printer. They're written for a reasonably technical person, or their coding agent, to follow and adapt. **Status markers:** ✅ done and verified, 🚧 in progress, ⏳ not yet done.

> 💡 It's best to point an agent such as Claude (Opus or better) to this document and repo instead of trying to do this by hand.

**Goal, stage 1 (vendor kernel):** keep Sovol's bootloader and kernel. Replace the old Debian 11 userland with a fresh Debian 13 (trixie) rootfs, running current Klipper, Moonraker and Mainsail.

**Goal, stage 2 (mainline):** move to a mainline kernel. This works: 6.18 LTS, booted by Sovol's own U-Boot.

## What's in this repo

| Path | What |
|---|---|
| `loader/make-nolimit-loader.sh` | Builds an RK3308 maskrom loader without the 32 MiB USB read limit, for full eMMC backups (step 2) |
| `vendor-kernel-modules/` | Reconstructed config for Sovol's 5.10.160 kernel, used to build matching out-of-tree modules such as USB‑Ethernet (step 3) |
| `rootfs/` | `build-rootfs.sh` and `setup-in-chroot.sh`: build a Debian 13 rootfs image from a file backup of your printer (step 4) |
| `mainline/kernel/` | Kernel config fragment, patch (RK3308 VOP, RK3308B‑S TSADC, RK3308 GRF defaults), and `build.sh` producing Image/DTB/modules/boot.img (step 6) |
| `mainline/dts/` | Device tree for the SV06 ACE mainboard on mainline Linux |
| `mainline/notes/` | Research notes and a draft Armbian board file |
| `toolhead/` | Flash the toolhead MCU over USB through Sovol's bootloader, plus a one-shot udev recovery for a toolhead that won't start, the bootloader protocol, and a Katapult patch for replacing it with Katapult over USB (step 7) |
| `tools/` | `sercon.py` (1.5 Mbaud debug-UART helper: log, stop U‑Boot, send commands), `ramboot.sh` (boot a test kernel from RAM, no flashing), `regdump.py` (dump GRF pin/CRU/dw_mmc registers via /dev/mem, to diff vendor vs mainline), `boot-select.sh` (choose mainline or the vendor kernel at next boot), `display-fix.sh` (runtime workaround for the mainline display bugs: VOP pixel clock edge and the RK3308B mux of LCD D23; needed after each boot until the kernel patch has them. To run it automatically, install it as `/usr/local/sbin/sv06-display-fix`, `sv06-display-fix.service` in `/etc/systemd/system/` and `90-sv06-display-fix.rules` in `/etc/udev/rules.d/`; the rule starts the service when `fb0` appears, so there is nothing to enable), `accel-fix.sh` (runtime workaround for the bed accelerometer reading all zeros on mainline; see step 6) |

Nothing here contains Sovol's binaries or your printer's data. The scripts expect your own backup and Sovol's own files where needed.

**What you need:** a PC and a USB cable to the printer's USB‑C port, with the DIP switch in the OTG position (0/OFF). Everything here works over that cable: adb on Sovol's stock firmware, rkdeveloptool in loader/maskrom mode, and later adb or SSH on the new system.

A serial adapter on the debug UART (3.3 V, 1.5 Mbaud) is **optional**. It's very useful for troubleshooting and for the RAM-boot test in step 6, but no step needs it. Without it, test a new kernel only with the **one-shot** `systemctl reboot --reboot-argument=recovery`. If that boot fails, a power cycle returns to the working kernel. Make it the default (`boot-select.sh mainline`) only once it boots and you can reach it over adb or SSH. A default kernel that hangs with no network and no adb can't be switched back without a serial console or a maskrom short inside the case.

> ⚠️ You can brick your board (recoverable via maskrom, but annoying). Don't write anything to the eMMC until you have a full raw image of it, stored in two places. Keep heaters off the whole time.

---

## 0. Know the hardware ✅

Things that aren't obvious, and that some online write-ups get wrong:

- **SoC:** RK3308B-S, 4× Cortex‑A35 running at up to 1.1 GHz, with 512 MB DDR3 and 8 GB eMMC.
- **Boot chain:** Rockchip miniloader (`MiniLoaderAll.bin`), then BL31 (no OP-TEE), then vendor U-Boot 2017.09, then kernel **5.10.160** (Rockchip BSP). Boot delay is 0.
- **Debug UART:** UART3 at **1,500,000 baud**. It appears as `ttyFIQ0` on the vendor kernel and as `ttyS3` on mainline.
- **eMMC GPT layout** (sectors):

  | Partition | Starts at |
  |---|---|
  | uboot | 0x2000 |
  | trust | 0x3000 |
  | misc | 0x4000 |
  | recovery | 0x4800 |
  | boot | 0xE800 |
  | rootfs | 0x12800, running to the end |

  The total is 15,269,888 sectors.
- **Klipper MCUs:**
  - `[mcu]` is an STM32F4-class chip on the mainboard. It talks over **UART (`/dev/ttyS1`, 250000)** and drives the steppers.
  - `[mcu extra_mcu]` is an STM32F103 on the **toolhead, over USB**. It handles the extruder, hotend and HX711 load cell. Sovol's HX711 commands live in that firmware.
  - `[mcu rpi]` is the Linux host MCU (`klipper_mcu`). Its only job is the bed accelerometer (lis2dw on `spidev1.0`).
  - So Linux kernel latency doesn't affect stepping, and a non-RT kernel is fine.
- **Display:** 480×272 RGB panel via the RK3308 VOP. The vendor kernel exposes `/dev/fb0` and `/dev/dri/card0`. The touch controller is a GT911 on i2c3 at 0x5d.
- **Stock software:** Sovol's Klipper fork (upstream v0.12 plus edits to about 9 klippy files, plus an untracked `hx711.py`). The stock screen app `makerbase-client` often segfaults anyway.
- **Stock login:** `sovol` / `sovol`. **`adbd`** runs at boot, giving a root shell over USB‑C when the port is in OTG mode.

## 1. Capture the stock system over SSH ✅

Do this while the printer still runs stock. Everything is read-only.

1. Save `dmesg` and `/proc/cmdline`.
2. Save `/sys/firmware/fdt` as the live DTB, then decompile it with `dtc`.
3. Save the outputs of `lsmod`, `lsusb`, `i2cdetect`, the systemd unit list, and package and pip lists.
4. Save `~/printer_data/config`.
5. Save the Klipper `git describe` and `git diff`.
6. Back up every small partition plus the first 0x12800 sectors with `dd` from `/dev/mmcblk0*`, and record their sha256 sums.
7. Back up the rootfs as a file-level tar: `sudo tar --one-file-system --numeric-owner -cpzf - / | ssh host 'cat > rootfs.tar.gz'`.
8. **Kernel config:** the kernel has no `/proc/config.gz`. If you'll be building modules, save `/proc/kallsyms` (run with sudo so the addresses are real).
9. Download Sovol's firmware image (`KLP_IMG_sovol_V002.4_*.7z`) and unpack it with `afptool` (for example `afptool-rs`). It contains the same uboot, trust and boot images as the board, plus `MiniLoaderAll.bin`.

## 2. Full raw eMMC backup ✅

> ⚠️ **USB download modes can only read the first 32 MiB on this board.**
>
> - In Rockchip Loader mode (`reboot loader`) and in maskrom with any usbplug, `rkdeveloptool rl` returns `0xCC` filler for every sector ≥ 65536, **and reports success**.
> - The cause is deliberate. Rockchip's U-Boot `cmd/rockusb.c` (`rkusb_read_sector`) has `if (blkstart + blkcnt > RKUSB_READ_LIMIT_ADDR /* 32*2048 */) memset(buf, 0xcc, ...)`, and the usbplug blobs are built from the same code.
> - **Writes are not limited** (`rkusb_write_sector` has no such check).
> - Others have hit the same limit on the RK3566: [Pine64 forum](https://forum.pine64.org/showthread.php?tid=15012). One XDA user patched the branch out of U-Boot and **flashed** it back to the eMMC. Don't do that: patch the RAM-only usbplug instead (below).

**✅ Fix: a RAM-only loader with the limit patched out.** Nothing is written to the eMMC, and a power cycle undoes it.

`loader/make-nolimit-loader.sh` does steps 1–4 (`RKBIN=/path/to/rkbin loader/make-nolimit-loader.sh`). By hand:

1. Get `rkbin`, which has `bin/rk33/rk3308_usbplug_v1.46.bin`, `rk3308_ddr_589MHz_uart2_m1_v2.11.bin`, `rk3308_miniloader_v1.43.bin`, `RKBOOT/RK3308MINIALL.ini` and `tools/boot_merger`.
2. In `rk3308_usbplug_v1.46.bin`, find the instruction that sets the read-limit variable:
   - In v1.46 it's `mov w10, #0x10000` (bytes `2a 00 a0 52`) at file offset `0x169fc`, just before `str w10, [x9, #3908]`.
   - Both read paths do `cmp ...; b.cs <memset(buf, 0xcc)>` against that variable.
3. Patch it to `mov w10, #0xffffffff`:

   ```
   printf '\x0a\x00\x80\x12' | dd of=rk3308_usbplug_v1.46-nolimit.bin bs=1 seek=$((0x169fc)) conv=notrunc
   ```

   Check it with `aarch64-*-objdump -D -b binary -m aarch64`.
4. Point a copy of `RK3308MINIALL.ini` at the patched usbplug, then run `boot_merger` on it to get the loader.
5. Get to maskrom: `reboot loader` over SSH, then `rkdeveloptool rd 3`. Wait until it re-enumerates as `2207:330e` with **no** USB strings.
6. Run `rkdeveloptool db rk3308_loader_v2.11_nolimit.bin`. Now `rl` reads the whole eMMC (upstream rkdeveloptool, sizes in sectors):

   ```
   rkdeveloptool rl 0 15269888 emmc-full.img
   ```

   Rockchip's stock DDR v2.11 blob works fine on the RK3308B-S.

**Alternative: a full image from running Linux, with `/` read-only (consistent).** Use `adb` over the USB‑C cable, which is much faster than the 8189 Wi‑Fi (which managed about 0.3 MB/s):

1. Stop everything that writes to the disk:

   ```
   sudo systemctl stop klipper moonraker moonraker-obico crowsnest klipper-mcu \
       makerbase-client makerbase-mac nginx anacron anacron.timer rsyslog syslog.socket usbdevice
   sudo pkill adbd; sudo pkill pulseaudio
   sudo journalctl --relinquish-var; sync
   sudo mount -o remount,ro /     # check with: lsof / | awk '$4 ~ /[0-9]+[wu]/'
   ```

2. Sovol's gadget script writes to `/tmp` and `/var/log`, so cover both with RAM disks first, then start the service again: `sudo mount -t tmpfs tmpfs /tmp; sudo mount -t tmpfs tmpfs /var/log; sudo systemctl start usbdevice`.
3. On the PC, run `adb pull /dev/mmcblk0 emmc-full.img`. It runs at about 6–7 MB/s. The old adbd doesn't support `exec-out`, but `pull` of a block device works.
4. Run `sudo sha256sum /dev/mmcblk0` on the printer and compare it with the PC's copy.
5. Copy the image to a second location, then reboot the printer to bring everything back.

**USB modes and maskrom without the pads** (needed for flashing):

- Set the **red DIP switch to 0/OFF. That is OTG** (device mode), even though some guides say 1/ON. Note the original position.
- With stock Linux booted, the USB‑C port shows up as `2207:0006` (the adb gadget).
- Over SSH, `sudo reboot loader` restarts into U-Boot's rockusb mode (`2207:330d`, `rkdeveloptool ld` shows `Loader`).
- From there, `rkdeveloptool rd 3` drops into the boot ROM's **maskrom** (`2207:330e`, no USB strings). Wait for it to re-enumerate fully before running `db`, or the boot ROM wedges and needs a power cycle.
- Gotcha: Ubuntu's `rkdeveloptool` (the Pine64 fork) takes the `rl` length in **bytes**. Rockchip's upstream build takes **sectors**.

**Restore:** use the patched loader in maskrom, then `rkdeveloptool wl 0 emmc-full.img`, and read it back with `rl` to verify.

## 3. Build USB‑Ethernet modules for the vendor kernel (optional) ✅

The stock kernel has no `usbnet` drivers. `CONFIG_MODVERSIONS` is off, so a module loads if its vermagic matches: `5.10.160 SMP preempt mod_unload aarch64`. The ABI still has to match, so build carefully:

1. **Toolchain:** ARM GNU **10.3‑2021.07** aarch64 (`gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu`). This is the compiler Sovol's kernel banner reports.
2. **Source:** Armbian's `linux-rockchip`, branch `rk-5.10-rkr6` (SUBLEVEL 160). Start from `rk3308_linux_defconfig`.
3. **Config:** adjust it until the built `vmlinux` symbol list matches the live `/proc/kallsyms`. The main things to add:
   - ext4/vfat, fuse and autofs
   - cgroups
   - USB: ACM, ch341, storage, uvcvideo and gs_usb CAN
   - the goodix touchscreen
   - CMA at 16 MB
   - dynamic debug

   Then disable the extra Armbian vendor drivers. A close match also keeps struct layouts the same.
4. **Modules:** enable `USB_USBNET`, `USB_NET_CDCETHER`, `USB_NET_CDC_NCM`, `USB_RTL8152`, `USB_NET_AX88179_178A` and `USB_NET_AX8817X` as `=m`. Build them, then strip.
5. **Check:**
   - Every undefined symbol of each `.ko` exists in the live kallsyms.
   - Optionally, disassemble a few exported functions and compare them against Sovol's `Image` from `boot.img`.
   - Then `insmod` on an idle printer: `usbnet`, then `r8152` and `ax88179_178a`. They load cleanly, with no taint.
6. **Use the USB‑A ports.** The printer has two USB‑A ports on the internal USB 2.0 hub, which also carries the toolhead MCU and the camera. An adapter there just works: an RTL8153 was tested on mainline (`r8152`, shows up as `enx…`, gets DHCP from systemd-networkd). The SoC has no USB 3; everything is USB 2.0 at 480 Mbit/s.
   - The USB‑C port is not a host port on mainline. See "Optional: more uses for the USB‑C port" in step 6.

## 4. Build a Debian trixie rootfs for the vendor kernel ✅

Done on an x86 PC with `mmdebstrap` and `qemu-user-binfmt`.

1. Run `mmdebstrap --arch=arm64 --variant=minbase trixie`, with these packages:
   - systemd, udev, openssh-server, sudo
   - wpasupplicant, `firmware-realtek`, avahi-daemon
   - nginx, git, python3-venv and python3-dev, build-essential
   - plus the libraries Klipper, Moonraker and crowsnest need: libffi, libopenblas, libjpeg, libevent, liblmdb, libsodium, and so on
2. Copy these from the stock rootfs backup:
   - `/usr/lib/modules/RTL8189FS.ko`, the Wi‑Fi driver. Put it in `/lib/modules/5.10.160/extra/`, run `depmod`, and load `8189fs` via `modules-load.d`.
   - `/home/sovol`, which holds Klipper, Moonraker, Mainsail and `printer_data`.
   - The SSH host keys and the Wi‑Fi config.
   - Sovol's USB‑gadget and `adbd` bits (`usbdevice.service`). Keep these as your recovery path.
   - Any udev rules and the host‑MCU (`klipper_mcu`) binary.
3. **User:** create `sovol` with the same UID/GID (1002) and NOPASSWD sudo.
4. **Networking:** systemd-networkd plus `wpa_supplicant@wlan0`. Add a `.network` file matching `Driver=r8152 r8153_ecm ax88179_178a asix cdc_ether cdc_ncm` to get DHCP on USB Ethernet.
5. **Python venvs:** rebuild them for Python 3.13 (Klipper's `klippy-env`, `moonraker-env`, and obico if used). Older pins (cffi, greenlet) need bumping. Rebuild Klipper's `chelper` and crowsnest's ustreamer.
6. **fstab:** `PARTUUID=<stock rootfs PARTUUID> / ext4 defaults,noatime,commit=60,x-systemd.growfs`. Keeping the PARTUUID means U-Boot's `root=` still works.
7. **Filesystem:** `mkfs.ext4 -O ^orphan_file,^metadata_csum_seed -d <tree> rootfs.img 3G`. Those two features are newer than the vendor 5.10 kernel understands. Compare with `dumpe2fs -h` against the stock rootfs.
8. **Easy things to miss** (each one bit us on first boot):
   - Create the `moonraker-admin` group and add `sovol` to it. Moonraker's unit has `SupplementaryGroups=moonraker-admin`, and without the group it fails with `status=216/GROUP`.
   - `/usr/local/bin/crowsnest` must be a **symlink** to `~/crowsnest/crowsnest`, not a copy, because it finds `libs/` relative to itself.
   - Install crowsnest's packages too: `crudini` (it reads its config with this), `v4l-utils`, `bsdutils`.
   - Obico, if you keep it: install its `requirements.txt` **with the exact pins**, plus `Werkzeug<3`. Newer `sentry-sdk` and `netaddr` break it. We removed obico entirely.
9. **Sanity test in a chroot under qemu** (bind-mount `/dev/pts`). Klippy should parse `printer.cfg` up to the point of opening `/dev/ttyS1`, and Moonraker should load all its components.

## 5. Flash the new rootfs ✅

1. Put the board in maskrom and load the **patched** loader (see step 2).
2. Run `rkdeveloptool ppt` and confirm that `rootfs` starts at `0x12800`.
3. Write the image and read it back (upstream rkdeveloptool, sizes in sectors):

   ```
   sudo rkdeveloptool wl 0x12800 rootfs.img              # about 5.5 min for 3 GiB
   sudo rkdeveloptool rl 0x12800 6291456 readback.img    # 3 GiB / 512
   sha256sum rootfs.img readback.img                     # must match
   sudo rkdeveloptool rd
   ```

This writes only the `rootfs` partition. Bootloader, kernel and recovery stay stock, so restoring the raw image fully reverts.

**Result:** Debian 13 boots on the vendor 5.10.160 kernel. In about 20 s it has:

- Wi‑Fi up, with the same IP, so the same host keys and wpa config carried over
- the rootfs grown to 7.1 GB
- Klipper `ready` with all three MCUs connected
- Moonraker, Mainsail and the crowsnest webcam working
- `/dev/fb0` (480×272), `/dev/dri/card0`, the backlight, the GT911 touch input and adb all present

## 6. Mainline kernel (6.18 LTS) on Sovol's U-Boot ✅

**Approach:** keep Sovol's bootloader, which is the vendor U-Boot 2017.09. Build linux-stable **6.18.y** with Armbian's `linux-rockchip64-current.config`, plus:

- `USB_ACM`, which the toolhead MCU needs; Armbian's config lacks it
- `CMA_SIZE_MBYTES=16`, since there is only 512 MB of RAM
- `USB_DWC2_DUAL_ROLE` and configfs/FunctionFS, for Sovol's adbd
- the USB‑Ethernet drivers, as modules

Build the RTL8189FS driver out of tree from Armbian's pinned `EvilOlaf/rtl8189ES_linux` commit.

**Test without writing anything to a partition:**

1. Copy `Image` and the DTB into `/boot/sv06ace/` on the Debian rootfs, and unpack `build.sh`'s modules tarball at `/`. It puts the modules in `/usr/lib/modules/<ver>/`; see the tarball warning below.
2. *(Needs the serial console; skip to "Make it the default boot" below if you don't have one, and use the one-shot test there.)* Over the 1.5 Mbaud serial console, send **Ctrl+C** repeatedly during boot. U-Boot's `bootdelay=0` still honours it.
3. At the U-Boot prompt:

   ```
   setenv bootargs "earlycon=uart8250,mmio32,0xff0d0000 console=ttyS3,1500000n8 root=PARTUUID=<rootfs PARTUUID> rootfstype=ext4 rootwait rw"
   ext4load mmc 0:6 0x00280000 /boot/sv06ace/Image
   ext4load mmc 0:6 0x08300000 /boot/sv06ace/rk3308-sovol-sv06-ace.dtb
   booti 0x00280000 - 0x08300000
   ```

   A plain reset goes back to the stock kernel.

   `tools/ramboot.sh` does all of this: it reboots the printer over SSH, catches U‑Boot and boots the test kernel, logging the console.

**What was needed beyond a straight port** (patch in `mainline/kernel/patches/`, DTS in `mainline/dts/`, build with `mainline/kernel/build.sh`):

- **Display:** mainline has no RK3308 VOP. Add an `rk3308_vop` entry to `rockchip_vop_reg.c` using the PX30 register map: win0 primary plus win1, with the internal RGB output.
  - The panel is `panel-dpi` at 480×272, 9 MHz, with the timings from the vendor DT's `timing3`.
  - Result: `/dev/dri/card0`, `/dev/fb0`, a PWM backlight, and the GT911 touch on i2c3.
- **Temperature sensor:** the RK3308**B-S** TSADC is not the RK3328 one. Klipper's `[temperature_sensor soc]` needs `thermal_zone0`. Port the BSP `rk3308bs_tsadc_data`:
  - a linear conversion, `temp = (code − 2796) × 10000 / 2699 × 100` m°C
  - v2 control, a 4 MHz tsadc clock, and a 2.1 ms settle time
  - compatible `rockchip,rk3308bs-tsadc`
  - With the RK3328 fallback, the first reading was "critical" and the kernel shut down.
- **⚠️ The TSADC OTP pin (GPIO0_B2) must stay a GPIO.** Mainline's usual `pinctrl-1 = <&tsadc_otp_out>` resets the board at probe on this board. Use `tsadc_otp_pin` in every state; CRU-reset over-temperature protection still works.
- **Wi‑Fi (RTL8189FTV, SDIO ID 024c:f179)** is on the *SDMMC* controller (GPIO4_D pins), not the SDIO one. It needs two fixes:
  - Add `&sdmmc_pwren` to the sdmmc pinctrl. Without it the card never enumerates.
  - **Disable the RK3308's "uart2 auto switching"** (GRF_SOC_CON13 bit 12). When no SD card is detected, the SoC reroutes UART2‑m1 onto GPIO4_D2/D3, which are SDMMC D2/D3. 1‑bit SDIO then works but 4‑bit fails: every CMD53 gives a start-bit error (RINTSTS `0x2004`) and the firmware download fails (`sdio_power_on_check: cmd52 and cmd53 is not the same`). Mainline's `drivers/soc/rockchip/grf.c` has no RK3308 entry. Our patch adds the BSP's two defaults, this one plus the "uart dma mask".
  - Optional, matching the BSP: the B‑S uses a different drive-strength encoding (SMIC: `{0,2,4,6,6,8,10,12}` mA, 3-bit). Mainline's RK3308 table makes "4 mA" really 2 mA. The DTS sets the SDMMC pins to the vendor's 6/4 mA using codes `<12>`/`<8>`.
  - Result: 4‑bit at 50 MHz. Throughput is limited by the 1×1 2.4 GHz radio (~16 Mbit/s over ssh), not by the bus.
- **Bed accelerometer (SPI1):** `/dev/spidev1.0` appears, but without a fix every read returns `0x00`, as if no chip were there. The RK3308 has two pin sets for SPI1, and GRF register `0xff000314` bit 9 picks the one MISO listens to: 0 for GPIO3 (m0), 1 for GPIO2 (m1, used on this board). The BSP pinctrl driver sets it; mainline's has no SPI1 entry. The DTS is fine as it is. Either:
  - **Kernel fix:** `patches/0002-sv06ace-rk3308-spi1-miso-route.patch` adds the BSP's two route entries. Apply it with `git apply -p0`, rebuild and install the kernel.
  - **No rebuild:** set the bit at each boot. From `tools/`, as root on the printer:

    ```
    install -m 755 accel-fix.sh /usr/local/sbin/sv06-accel-fix
    install -m 644 sv06-accel-fix.service /etc/systemd/system/
    systemctl daemon-reload && systemctl enable --now sv06-accel-fix
    ```

    It skips the vendor kernel, and is harmless on a patched one. Then run `ACCELEROMETER_QUERY CHIP=bed` in Klipper to check the chip.
- **USB gadget:** `libcomposite` and `usb_f_fs` are modules on mainline. Add them to `/etc/modules-load.d/` or Sovol's `usbdevice` script fails with "UDC not writable".
- **Size limit:** the vendor `boot_android` path decompresses the kernel to 0x280000, with the FDT at 0x1f00000. A `boot.img` kernel must stay under ~28.5 MB. Armbian's config gives 29.2 MB. `sv06ace.config` drops PCI, KVM/Xen, SATA, NVMe, NUMA, hibernation and kexec, all useless on this SoC, which brings it to 26.3 MB.
- **Modules tarball:** unpack it at `/`, but it must contain `usr/lib/modules/...` (as `build.sh` makes it). ⚠️ A tarball with a top-level `lib/` **replaces the `/lib → usr/lib` symlink** on Debian's merged /usr, and every program stops running.

**Result on 6.18.68:**

- Klipper is `ready` with all three MCUs: `ttyS1`, USB‑ACM to the toolhead, and the Linux host MCU for the bed accelerometer. (`ready` doesn't prove the accelerometer answers; see the SPI1 fix above.)
- The SoC temperature reads correctly; Moonraker, Mainsail and the webcam work.
- Wi‑Fi gets the same IP, and adb over USB‑C works.

**Make it the default boot (keeps 5.10 as a fallback):** Sovol's `boot` partition (8 MB) is too small for the new kernel, so use the 20 MB `recovery` partition. Sovol's U-Boot boots `recovery` when the `misc` partition holds an Android "boot-recovery" message.

1. Write the boot.img to recovery, then check the read-back hash: `dd if=boot-<ver>.img of=/dev/disk/by-partlabel/recovery bs=1M conv=fsync`
2. Test it once, with no persistent change: `systemctl reboot --reboot-argument=recovery`. U-Boot prints `boot mode: recovery (cmd)`.
3. Make it permanent with `tools/boot-select.sh mainline`, which writes `boot-recovery` at misc offsets 0 and 16 KiB. U-Boot then prints `boot mode: recovery (misc)`. Run `boot-select.sh vendor` to go back to 5.10.
4. To update the kernel later, rebuild, write the new boot.img to `recovery`, and unpack the new modules tarball.

Also set `options 8189fs rtw_power_mgnt=0`: leaving Wi‑Fi power save can time out once and print a harmless `WARNING ... SetHwReg` stack trace, and power save only adds latency on a mains-powered printer.

**Screen login prompt:** we disabled the text login on the screen and hid the blinking cursor, so the screen stays blank for an app to use. Any app that draws on `/dev/fb0` directly would otherwise fight with the console; DRM/KMS apps such as KlipperScreen take over cleanly either way. To bring the login prompt back: run `systemctl enable --now getty@tty1`, and remove `vt.global_cursor_default=0` from the DTS `bootargs`, which means rebuilding the boot.img.

**Display:** it works on mainline (`/dev/fb0`, `/dev/dri/card0`, 480×272). Two DT details matter:
- **Pin drive strength.** Set the LCD pins to the B‑S 6 mA the vendor uses, which is `drive-strength = <12>` in mainline terms.
- **Rotation.** The panel is mounted upside down, so set `rotation = <180>` on the panel node and enable `CONFIG_FRAMEBUFFER_CONSOLE_ROTATION`.

### Optional: more uses for the USB‑C port (not done here)

The USB‑C port is the SoC's dwc2 OTG controller. With the DIP switch in the OTG position (0/OFF), the printer is a USB *device*, and Sovol's `usbdevice` script sets up a configfs gadget with adb (FunctionFS). Neither option below is needed; both are written down for anyone who wants them.

- **USB networking (gadget).** Add an NCM or ECM function next to adb in the configfs gadget (`usb_f_ncm`/`usb_f_ecm`, already built as modules in `sv06ace.config`). Then give the printer's `usb0` a fixed address, or run a small DHCP server on it with systemd-networkd's `DHCPServer=yes`. A laptop plugged into the USB‑C port then gets SSH to the printer with no Wi‑Fi. That's handy for first setup or when Wi‑Fi is broken. You can add a serial console the same way (`usb_f_acm` plus a getty on `ttyGS0`).
- **Host mode on the USB‑C port.** The mainline DTS uses `dr_mode = "peripheral"`, so flipping the DIP switch to host does nothing; the USB‑A ports are the host ports. Setting `&usb20_otg { dr_mode = "otg"; }`, as Sovol's kernel does, should make the switch work both ways. That relies on the PHY's ID detection following the switch, so test it with a RAM boot or a one-shot recovery boot, and check that adb still works in the OTG position before making it the default.

### Mainline U-Boot: not needed, not attempted

Sovol's vendor U-Boot (2017.09) boots the mainline kernel fine, so replacing the bootloader isn't necessary, and nobody has tried it here. Notes in case someone does:

- **DDR blob:** one can be generated with the rkbin tools, for DDR3 at 589 MHz with UART3 m1 at 1.5 Mbaud.
- **Partition layout:** mainline U-Boot at sector 0x4000 collides with the stock `misc` partition, which this guide uses to choose the kernel. Mainline U-Boot would need a new GPT.

## 7. Toolhead MCU: flash over USB, no DFU ✅

The toolhead MCU (STM32F103) runs Sovol/Makerbase's own 20 KiB USB serial bootloader, not Katapult. After every reset it shows up for about 9 s as `0483:5740` "STM32 Virtual ComPort", then jumps to the app at `0x08005000`. The flasher is Sovol's `/root/hid-flash` (Makerbase-modified HID-Flash, aarch64). Steps 4–5 carry it over, together with the stock `/home/sovol/extra_mcu.bin`. The protocol is in `toolhead/bootloader-protocol.md`.

**Klipper `make menuconfig` (matches the stock `extra_mcu.bin`):**
- STM32
- STM32F103
- **20KiB bootloader**
- 8 MHz crystal
- USB (on PA11/PA12)

Sovol's stock firmware adds HX711 commands (`config_hx71x`, `query_hx711_*`) that upstream Klipper lacks. With an upstream build, Sovol's `hx711.py` probing stops working unless you switch to upstream `load_cell`.

**Flash (toolhead running Klipper):**
1. Stop Klipper.
2. Start a watcher that runs hid-flash as soon as the bootloader appears:
   ```sh
   sudo sh -c 'while ! ls /dev/serial/by-id/*STM32_Virtual_ComPort* >/dev/null 2>&1; do sleep 0.05; done
     dev=$(basename $(readlink -f /dev/serial/by-id/*STM32_Virtual_ComPort*))
     /root/hid-flash /path/to/klipper.bin $dev'
   ```
3. In another shell, reset the toolhead: run `~/klippy-env/bin/python ~/klipper/klippy/console.py /dev/serial/by-id/usb-Klipper_stm32f103xe_*`, then type `reset`.

Gotchas:
- **The 1200-baud bootloader request does nothing on this board.** Klipper only acts on it when the existing bootloader has a Katapult signature.
- **Never point hid-flash at Klipper's own tty.** Its hello check accepts any reply, so it "flashes" Klipper: nothing is written, and the output is misleading.
- **Sovol's bootloader doesn't check the app.** After its window it jumps to 0x08005000 unconditionally, so an interrupted or partial upload leaves a toolhead with no USB. Recover as below.

**Optional: replace Sovol's bootloader with Katapult, over USB ✅.** This needs no SWD and no DFU. There is no write protection: WRP is all `FF` and RDP is `A5`, and the flash controller unlocks normally. The chip is a medium-density STM32F103 with **128 KB** flash (1 KB pages) and 20 KB RAM, whatever "stm32f103xe" in the USB name says.

Apply `toolhead/katapult-sv06ace-toolhead.patch` to Katapult; it was tested on upstream commit 3b973a4. It does two things:
- It adds 16 KiB and 20 KiB application start options for STM32F1. Upstream offers only 4 and 8 KiB there.
- It makes the deployer erase the first page at the new app address before writing Katapult, whenever that address is below the deployer's. Without that, stale Sovol code would look like a valid app.

Every Katapult build here uses STM32F103, an 8 MHz crystal (72 MHz; checked in Sovol's clock setup and in the live RCC registers) and USB on PA11/PA12.

1. **Replace Sovol's bootloader.** Build Katapult with **Application start offset: 20KiB**, plus the deployment application with a **20KiB** bootloader offset. Flash `out/deployer.bin` **once** using the hid-flash method above, and check it reaches `> Done!`. A few seconds later the toolhead enumerates as `1d50:6177` (`usb-katapult_stm32f103xe_…`). Until Klipper is flashed, a power cut is harmless: the deployer at 0x5000 just reboots into Katapult.
2. **Optional: move the app down to 8 KiB** to get about 120 KB for Klipper. Rebuild Katapult with **Application start offset: 8KiB**, keeping the deployer at **20KiB**, because that's where the current Katapult launches apps. Flash the deployer with `python3 scripts/flashtool.py -d /dev/serial/by-id/usb-katapult_* -f out/deployer.bin`. It erases 0x08002000, writes the new Katapult, and reboots into it.
3. **Flash Klipper** with the matching offset: "8KiB bootloader", or "20KiB bootloader" if you stopped after step 1. Use `flashtool.py -f klipper.bin`. After that, Klipper's normal bootloader request works (`flashtool.py -r`, or Klipper's `make flash`).

Don't go straight to an 8 KiB Katapult with an unpatched deployer. The deployer only overwrites the first ~5 KiB, so 0x08002000 still holds old Sovol code. Katapult treats any first word other than `00000000`/`FFFFFFFF` as a valid app, so a normal boot (any boot without the request flag, such as after a power cut) would jump into that code, and only SWD could recover the toolhead. A 4 KiB application start isn't possible: Katapult is about 4.9 KiB.

**Recovery: the toolhead shows no Klipper USB device.** Sovol's bootloader survives a bad app and still appears for about 9 s after power-on. That's too early to catch by hand, so let udev do it:
1. Copy `toolhead/toolhead-reflash.sh` to `/root/` and set `fw=` inside it. It defaults to the stock `extra_mcu.bin`.
2. Copy `toolhead/99-toolhead.rules` to `/etc/udev/rules.d/`.
3. Run `echo cdc_acm > /etc/modules-load.d/cdc_acm.conf` so the port exists early in the window.
4. Run `udevadm control --reload`, then power-cycle the printer.
5. Check `/root/toolhead-reflash.log`. The script deletes the rule after a successful flash; otherwise it would reflash on every boot.

What the script handles:
- **Two udev events.** udev fires the add event twice, once live and once on coldplug replay, so the script takes a `flock`. Two hid-flash processes on one port corrupted the app on the first try.
- **EAGAIN on the first write.** hid-flash doesn't retry, so the script does.
- **EIO after "end".** The bootloader resets as soon as it gets "end", so the script also counts the reappearance of Klipper's port as success.
- **`systemd-run` in the udev rule.** udev kills long-running RUN programs, so the flash runs as a separate unit.

## License

MIT (see `LICENSE`), except the kernel patch in `mainline/kernel/patches/`, which is GPL-2.0 like the kernel files it changes. The device tree is `GPL-2.0+ OR MIT`.
