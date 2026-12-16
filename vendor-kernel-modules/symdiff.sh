#!/bin/bash
# Compare built System.map text symbols with the printer's live kernel symbols.
# Usage: symdiff.sh <builddir>
# Needs $LIVE_SYMS: text symbols of the stock kernel, made on the printer with
#   sudo awk '$2 ~ /^[tTwW]$/ && $3 !~ /\[/ {print $3}' /proc/kallsyms | LC_ALL=C sort -u > live.syms
export LC_ALL=C
LIVE_SYMS=${LIVE_SYMS:-$PWD/live.syms}
S=$(mktemp -d)
awk '$2 ~ /^[tTwW]$/ {print $3}' "$1/System.map" | grep -v '^\$' | sort -u > $S/build.syms
comm -23 "$LIVE_SYMS" $S/build.syms > $S/only-live
comm -13 "$LIVE_SYMS" $S/build.syms > $S/only-build
echo "only-live: $(wc -l < $S/only-live)  only-build: $(wc -l < $S/only-build)   (lists in $S)"
