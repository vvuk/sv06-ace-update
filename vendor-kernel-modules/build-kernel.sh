#!/bin/bash
# Build the reconstructed Sovol 5.10.160 kernel config (Armbian linux-rockchip rk-5.10-rkr6 + ARM GNU 10.3-2021.07).
# Needs: armbian/linux-rockchip branch rk-5.10-rkr6 in $SRC, ARM GNU 10.3-2021.07 toolchain in $TOOLCHAIN,
# and the live printer's /proc/kallsyms (as root) in $KALLSYMS for symdiff.sh.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$PWD/work}
SRC=${SRC:-$WORK/linux-rk-5.10-rkr6}
O=${O:-$WORK/kbuild-rkr6}
TOOLCHAIN=${TOOLCHAIN:-$WORK/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu}
export ARCH=arm64 CROSS_COMPILE=$TOOLCHAIN/bin/aarch64-none-linux-gnu-
cd "$SRC"; mkdir -p "$O"
scripts/kconfig/merge_config.sh -m -O "$O" arch/arm64/configs/rk3308_linux_defconfig "$HERE/sovol-recon.config" >/dev/null
make -s O="$O" olddefconfig
make -s O="$O" -j"$(nproc)" Image modules "$@" 2>&1 | grep -E 'Error|error:' || true
"$HERE/symdiff.sh" "$O"
