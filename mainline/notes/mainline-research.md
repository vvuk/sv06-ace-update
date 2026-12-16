# SV06 ACE: mainline prep (Phase 3), 2026-12-15

Sources checked (sparse clones in `../ext/`):
- Linux torvalds master **7.4-rc7** (0c96cc29d)
- U-Boot **v2026.07**
- armbian/build 7a4aa9b
- rockchip-linux/rkbin 3e288fe and armbian/rkbin
- Rockchip BSP kernel develop-5.10: only the files we need, in `../ext/vendor-kernel/`

## Files here
| File | What |
|---|---|
| `rk3308-sovol-sv06-ace.dts` | Board DTS for mainline `rk3308.dtsi`. **Compiles cleanly** with dtc against 7.4-rc7 includes (no warnings); `rk3308-sovol-sv06-ace.dtb` is the result. Not booted. |
| `0001-drm-rockchip-vop-add-rk3308-vop-support.patch` | Adds the RK3308 VOP to mainline (27 lines: vop_data + compatible + binding enum). Applies to 7.4-rc7; not compile-tested. |
| `rk3308_ddr_589MHz_uart3_m1_v2.11.bin` | rkbin DDR3-589 MHz TPL re-targeted to **UART3 m1** at 1.5 Mbaud with `ddrbin_tool.py` (sha256 79eb28d6…7d5e) |
| `sv06ace.csc` | Draft Armbian board config |
| `vendor-loader/` | Sovol `MiniLoaderAll.bin` unpacked: 471 = DDR V2.07 (6ede97a868, the build in our boot log), 472 = usbplug, FlashBoot = miniloader v1.39. `*.rc4dec` are de-scrambled copies. |

## 1. Display (480x272 parallel RGB)
**Mainline has no RK3308 display support at all:**
- `rockchip_vop_reg.c` has no rk3308 entry.
- The `rockchip-vop.yaml` binding doesn't list it.
- `rk3308.dtsi` has no VOP node and no `lcdc` pinctrl groups.

The CRU clocks do exist (`clk-rk3308.c:450-457` dclk_vop, `:850` aclk_vop, `:862` hclk_vop). Web search found no upstream series for it.

**But the hardware is an already-supported block.**
- BSP `rk3308_vop` (vendor `rockchip_vop_reg.c:1694-1792`) is VOP-lite v2.7 on the `RK3366_LIT_*` register map.
- Those offsets are identical to mainline's `PX30_*` (e.g. SYS_CTRL2 0x18, DSP_CTRL0 0x20, WIN1_CTRL0 0x90).
- Mainline already drives PX30 VOP-big/lit, RV1126 and RK3506 with the internal RGB encoder (`VOP_FEATURE_INTERNAL_RGB`, `rockchip_rgb.c`).
- The vendor `rockchip,rk3308-rgb` has no GRF data (vendor `rockchip_rgb.c:1217`), so pinctrl is all it needs.

The patch defines `rk3308_vop` as {px30_intr, px30_common, px30_modeset, px30_output, win0 = px30_win0 (primary), win1 = px30_win1 (overlay)}.

**Effort: small.** About a day including debugging. The panel is the generic `panel-dpi` with the vendor native timing:
- 9 MHz pixel clock
- 480/8/4/43 horizontal, 272/8/4/12 vertical (front porch / sync / back porch)
- hsync, vsync and DE active high; pixel clock active 1

That matches U-Boot's `480x272p57`. The bus format defaults to RGB888 (vendor `bus-format 0x100a`). The VOP has **no IOMMU**, so it needs CMA (16 MB in the csc). It appears as `/dev/dri/card0` plus fbdev emulation `/dev/fb0`.

Risks and TODOs:
- dclk polarity: mainline always sets `rgb_dclk_pol=1`, which matches vendor `pixelclk-active=1`.
- The vendor `enable-gpios` (GPIO1_A3) is muxed to the LCDC in the vendor DT, so I dropped it.
- `panel-simple` doesn't support the panel reset (GPIO0_C4); a gpio-hog holds it deasserted.
- The panel's physical size is a guess.

Fallbacks if the patch misbehaves:
- (a) Use the U-Boot-initialised framebuffer via `simple-framebuffer`. Mainline U-Boot doesn't init this LCD, so this would mean porting U-Boot video too; not recommended.
- (b) Stay on the vendor 5.10 kernel.

**Touch:** GT911 at i2c3 0x5d, IRQ GPIO0_B0, reset GPIO0_A7. The mainline `goodix` driver is fine. The vendor DT claims 800x480 for a 480x272 panel, so check axes and scaling on hardware.

## 2. DTS port: status and TODOs
Ported:
- uart3 m1 as console. Verified: live.dts phandle 0x14 = `uart3m1-xfer`, GPIO0_C1/C2 func 3.
- uart1 → `/dev/ttyS1`, via the dtsi alias serial1.
- uart0 + CTS. Nothing seems attached (vendor ttyS0 tx:88 rx:0).
- eMMC 8-bit with vmmc vcc_io and vqmmc vcc_1v8, **HS200 left off** for now.
- SDIO Wi-Fi on `&sdmmc` with mmc-pwrseq (reset GPIO0_A2; wake GPIO0_A0, not wired).
- USB EHCI/OHCI with vbus GPIO0_C5; dwc2 OTG.
- spi1 m1, CS GPIO2_B5, with a `rohm,dh2228fv` child so mainline spidev binds and gives `/dev/spidev1.0`. Alternative: `st,lis2dw12` plus a udev driver_override.
- i2c3 m0 + GT911; pwm0 = vdd_core pwm-regulator (5000 ns, inverted, 827–1340 mV); pwm1 = backlight (25000 ns).
- LEDs GPIO0_A5/A6; io-domains (vccio3 = 1.8 V, as vendor).
- **RK3308B-S OPPs**: 408/600/816/1008/1104 MHz at 850/900/1000/1125/1200 mV. Mainline's plain-RK3308 table is 950/950/1025/1125 mV with a max of 1008 MHz: safe, just more power.
- **TSADC**: missing from mainline `rk3308.dtsi`, and mainline has no rk3308 thermal data. The BSP rk3308 data equals rk3328 except for a second channel, so the DTS uses `"rockchip,rk3308-tsadc", "rockchip,rk3328-tsadc"` and gets channel 0 with no driver patch. Klipper's `[temperature_sensor soc]` needs thermal_zone0.

TODO (check on hardware):
- goodix reset polarity
- uart0 purpose
- whether sdmmc-pwren is needed
- OTG `dr_mode` (the DIP switch's role)
- the vendor adc-keys "micmute" on saradc ch1 is an EVB leftover, so not ported
- audio (i2s/acodec) not ported; is there a speaker?

## 3. U-Boot (mainline v2026.07)
- RK3308 defconfigs: `evb-rk3308`, `roc-cc-rk3308`, `rock-pi-s-rk3308`, `rock-s0-rk3308`. Armbian adds `luckfox-rk3308b-nova`, which is the closest match (RK3308B + 8 GB eMMC + 1.5 Mbaud). Its patch is at `armbian/build patch/u-boot/v2026.07/board_luckfox-rk3308b-nova/`.
- Build pieces: TPL = external rkbin DDR blob (`ROCKCHIP_EXTERNAL_TPL`); mainline SPL; BL31 from rkbin (`rk3308_bl31_v2.26.elf`, Armbian; rkbin has v2.28). binman produces `u-boot-rockchip.bin`.
- Our defconfig = the Nova one with these changes: `CONFIG_DEBUG_UART_BASE=0xFF0D0000`, `BAUDRATE=1500000`, `DEFAULT_DEVICE_TREE="rockchip/rk3308-sovol-sv06-ace"` (OF_UPSTREAM, so the DTS goes into `dts/upstream/src/arm64/rockchip/` plus a `-u-boot.dtsi`), no GMAC, and `CONFIG_ROCKCHIP_MASKROM_IMAGE=y` (see below).
- **DDR blob:** no `uart3_m1` DDR blob exists anywhere:
  - rkbin has uart2_m1/uart4_m0 at v2.11.
  - armbian/rkbin adds uart0/1/2/3 **m0** at v1.26 and uart0/2/4 at v2.07.
  - Sovol's v2.07 has no `0x12345678` param block, so ddrbin_tool can't read or patch it.
  - `ddrbin_tool.py` v1.35 supports RK3308(S) UART edits from v2.05, so I made `rk3308_ddr_589MHz_uart3_m1_v2.11.bin`. The tool also rewrote the date in the version string; only 10 bytes changed.
  - If v2.11 misbehaves on this B-S, fall back to the vendor v2.07 from `vendor-loader/` (as the external TPL, untested).
- **Layout conflict:** mainline puts the idbloader at sector 64 and `u-boot.itb` at **sector 0x4000** (8 MiB; `SPL_PAD_TO=0x7f8000`). The vendor GPT has `misc` at 0x4000 and `recovery` at 0x4800, so mainline U-Boot **can't coexist** with the vendor partition table. The vendor loader at 0x40, uboot at 0x2000 and trust at 0x3000 would also be overwritten. Going mainline means a new GPT, as in an Armbian image (rootfs from 16 MiB). Our raw backups cover the way back.
- **Iteration without eMMC writes:** `CONFIG_ROCKCHIP_MASKROM_IMAGE` (`arch/arm/mach-rockchip/Kconfig:753`) builds `u-boot-rockchip-usb471.bin` (TPL/DDR) and `u-boot-rockchip-usb472.bin` (SPL+FIT, loaded from RAM). Wrapped with rkbin `boot_merger` (ini: CODE471=usb471, CODE472=usb472; the same shape as `RKBOOT/RK3308MINIALL.ini`), `rkdeveloptool db` should run mainline U-Boot **from RAM** in maskrom (untested on RK3308).
  - From there: `usb start` and load kernel/DTB/rootfs from the USB stick already on the host port.
  - Or `ums 0 mmc 0` exposes the eMMC over OTG.
  - Each cycle still needs maskrom, i.e. physical access, unless the U-Boot download-key/rockusb patch from the Nova set is used later.
- **Kernel-only alternative** (keeps the vendor chain): vendor U-Boot 2017.09 boots Android-format images and takes the DTB from the resource section. A mainline `Image` + our DTB packed as an Android `boot.img` (with resource) can go in the 20 MB `recovery` partition and be selected via misc/BCB. That partition write is reversible (we have `mmcblk0p4.img`). It also tests mainline kernel/DTS remotely, assuming a console or network comes up. Vendor BL31 v1.3 should be fine with mainline.

## 4. Armbian
- rk3308 boards: `rock-s0.conf`, `rockpi-s.conf`, `luckfox-rk3308b-nova.conf`, `sakurapi-rk3308b.conf`. All use `BOOTBRANCH_BOARD=tag:v2026.07`, `BOOT_SCENARIO=binman`, `rk3308_bl31_v2.26.elf`, and **blacklist rockchipdrm** (none of them have video).
- Kernel branches (rockchip64): current 6.18, edge 7.3, bleedingedge 7.4. Board DTs are carried as `patch/kernel/archive/rockchip64-<ver>/dt/*.dts` (the Nova is there for 6.18/7.3/7.4).
- `linux-rockchip64-current.config` already has CONFIG_RTL8189FS=m (driver_rtl8189FS → EvilOlaf/rtl8189ES_linux @ce71395, Nov 2026), DRM_ROCKCHIP=m, ROCKCHIP_RGB=y, DRM_PANEL_SIMPLE=m, BACKLIGHT_PWM=m, TOUCHSCREEN_GOODIX=m, SPI_SPIDEV=m, ROCKCHIP_THERMAL=y, REGULATOR_PWM=y, USB_DWC2=y, PREEMPT=y.
- **I couldn't find `CONFIG_USB_ACM`** in that (minimised) config. The toolhead MCU is USB CDC-ACM, so verify it, or add it via a userpatches kernel config.
- Files needed for an Armbian build:
  1. `userpatches/config/boards/sv06ace.csc` (draft here)
  2. `userpatches/kernel/archive/rockchip64-<ver>/dt/rk3308-sovol-sv06-ace.dts`
  3. `userpatches/kernel/archive/rockchip64-<ver>/0001-drm-rockchip-vop-add-rk3308-vop-support.patch`
  4. `userpatches/u-boot/v2026.07/board_sv06ace/add-board-sv06ace.patch` (defconfig + upstream-dts copy + `-u-boot.dtsi`, cloned from the Nova patch)
  5. `config/bootscripts/boot-rockchip64-ttyS3.cmd` (ttyS4 copy with console=ttyS3)
  6. The DDR blob in the rkbin cache
  7. The csc drops rockchipdrm from MODULES_BLACKLIST.

## Open questions needing physical access
1. DIP switch: does putting it on OTG attach the dwc2 port? That's needed for maskrom/rkdeveloptool/ums.
2. The maskrom short point. Also whether vendor U-Boot's serial Ctrl+B/Ctrl+D hotkeys work with bootdelay=0.
3. Do the eMMC IO voltage (vccio3 = 1.8 V) and the regulators match the board? Check against the schematic or with a meter before enabling HS200.
4. What's on UART0 (with CTS) and the remaining headers; the panel model and size; touch orientation.
