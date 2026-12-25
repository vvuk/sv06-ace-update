#!/bin/bash
# Build a mainline (6.18 LTS) kernel for the Sovol SV06 ACE (RK3308B-S):
#   Image + DTB + modules + out-of-tree rtl8189fs Wi-Fi driver,
#   plus an Android boot.img that Sovol's vendor U-Boot 2017.09 can boot.
#
# Prerequisites (see README.md, section 6):
#   - linux-stable v6.18.y checkout in $LINUX_SRC with patches/*.patch applied (git apply -p0)
#   - armbian/build checkout (for config/kernel/linux-rockchip64-current.config)
#   - EvilOlaf/rtl8189ES_linux checkout (Armbian pins commit ce7139592e5b)
#   - Rockchip resource_tool (build from scripts/resource_tool.c of any Rockchip BSP kernel)
#   - logo.bmp / logo_kernel.bmp: extract from your stock boot.img's "second" section
#     (unpack_bootimg, then resource_tool --unpack); they are Sovol's and not redistributed here
#   - aarch64-linux-gnu-gcc, lz4, mkbootimg, depmod
#
# usage: ./build.sh [config]     ("config" regenerates .config from the Armbian base + sv06ace.config)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$PWD/work}
LINUX_SRC=${LINUX_SRC:-$WORK/linux-6.18}
O=${O:-$WORK/kbuild-6.18}
OUT=${OUT:-$WORK/out}
ARMBIAN_BUILD=${ARMBIAN_BUILD:-$WORK/armbian-build}
RTL8189FS_SRC=${RTL8189FS_SRC:-$WORK/rtl8189fs}
RESOURCE_TOOL=${RESOURCE_TOOL:-$WORK/resource_tool}
LOGOS=${LOGOS:-$WORK/logos}
DTS=$HERE/../dts/rk3308-sovol-sv06-ace.dts
# empty LOCALVERSION: no "-dirty"/"+" suffix from the patched git tree
export ARCH=arm64 CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-} LOCALVERSION=
J=$(nproc)
mkdir -p "$O" "$OUT"

# board DTS into the tree
cp "$DTS" "$LINUX_SRC/arch/arm64/boot/dts/rockchip/"
grep -q rk3308-sovol-sv06-ace "$LINUX_SRC/arch/arm64/boot/dts/rockchip/Makefile" || \
  echo 'dtb-$(CONFIG_ARCH_ROCKCHIP) += rk3308-sovol-sv06-ace.dtb' >> "$LINUX_SRC/arch/arm64/boot/dts/rockchip/Makefile"

if [ "${1:-}" = config ] || [ ! -f "$O/.config" ]; then
  cp "$ARMBIAN_BUILD/config/kernel/linux-rockchip64-current.config" "$O/.config"
  make -C "$LINUX_SRC" O="$O" olddefconfig >/dev/null
  "$LINUX_SRC/scripts/kconfig/merge_config.sh" -m -O "$O" "$O/.config" "$HERE/sv06ace.config" >/dev/null
  make -C "$LINUX_SRC" O="$O" olddefconfig >/dev/null
  # report fragment options that didn't stick
  while IFS= read -r l; do
    case "$l" in CONFIG_*=*) grep -qxF "$l" "$O/.config" || echo "NOT SET: $l (have: $(grep -E "^(# )?${l%%=*}[= ]" "$O/.config"))";; esac
  done < "$HERE/sv06ace.config"
fi
make -C "$LINUX_SRC" O="$O" -j"$J" Image modules rockchip/rk3308-sovol-sv06-ace.dtb 2>&1 | grep -E "error:|Error " || true
KREL=$(make -s -C "$LINUX_SRC" O="$O" kernelrelease)
echo "kernel release: $KREL"

# rtl8189fs (out of tree)
make -C "$RTL8189FS_SRC" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" KSRC="$O" KVER="$KREL" CONFIG_RTW_DEBUG=n -j"$J" modules 2>&1 | grep -E "error:|Error " || true

# modules staging (+ tarball to unpack into / on the printer)
rm -rf "$OUT/modroot"; mkdir -p "$OUT/modroot"
make -C "$LINUX_SRC" O="$O" INSTALL_MOD_PATH="$OUT/modroot" INSTALL_MOD_STRIP=1 modules_install >/dev/null
install -D -m644 "$RTL8189FS_SRC/8189fs.ko" "$OUT/modroot/lib/modules/$KREL/updates/8189fs.ko"
"${CROSS_COMPILE}strip" --strip-debug "$OUT/modroot/lib/modules/$KREL/updates/8189fs.ko"
depmod -b "$OUT/modroot" "$KREL"
rm -f "$OUT/modroot/lib/modules/$KREL"/{build,source}
( cd "$OUT/modroot" && tar --owner=0 --group=0 -czf "$OUT/modules-$KREL.tar.gz" \
    --transform 's,^lib\(/\|$\),usr/lib\1,' lib )
# The tarball holds usr/lib/modules/...: Debian is merged-/usr, and GNU tar extracting a "lib/"
# member at / REPLACES the /lib -> usr/lib symlink with a directory, breaking every program.

# kernel + dtb, and a vendor-U-Boot boot.img: LZ4-frame kernel + Rockchip resource (rk-kernel.dtb + logos)
cp "$O/arch/arm64/boot/Image" "$OUT/Image"
cp "$O/arch/arm64/boot/dts/rockchip/rk3308-sovol-sv06-ace.dtb" "$OUT/rk3308-sovol-sv06-ace.dtb"
cp "$OUT/rk3308-sovol-sv06-ace.dtb" "$OUT/rk-kernel.dtb"
lz4 -9 -f -q "$OUT/Image" "$OUT/Image.lz4"
( cd "$OUT" && rm -f resource.img && cp "$LOGOS"/logo.bmp "$LOGOS"/logo_kernel.bmp . && \
  "$RESOURCE_TOOL" --pack --image=resource.img rk-kernel.dtb logo.bmp logo_kernel.bmp >/dev/null )
mkbootimg --kernel "$OUT/Image.lz4" --second "$OUT/resource.img" --base 0x10000000 \
  --kernel_offset 0x00008000 --second_offset 0x00f00000 --tags_offset 0x00000100 --pagesize 2048 \
  --header_version 0 -o "$OUT/boot-$KREL.img"
SZ=$(stat -c%s "$OUT/Image")
echo "Image: $SZ bytes. Vendor U-Boot (boot_android) decompresses to 0x280000 with the FDT at 0x1f00000,"
echo "so a boot.img kernel must be < $((0x1f00000 - 0x280000)) bytes: $([ "$SZ" -lt $((0x1f00000 - 0x280000)) ] && echo OK || echo TOO BIG)"
ls -l "$OUT/boot-$KREL.img" "$OUT/modules-$KREL.tar.gz"
