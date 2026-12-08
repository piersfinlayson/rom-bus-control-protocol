#!/bin/sh
# images.sh — builds the patches and runs images.lua with run.sh, on each
# Level II version and RAM size.  See README.md in this directory.
#
# usage: images.sh <model1-rom-dir> <trs80-zip-dir> <skipped.cas> <wanted.cas> <basic.cas>
#
# The cassette is the three files in that order: a SYSTEM file that SYSTEM skips,
# the SYSTEM file it loads, and a BASIC file.
#
# Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>

set -e

here=$(cd "$(dirname "$0")" && pwd)
build="$here/../build"

if [ $# -ne 5 ]; then
    echo "usage: $0 <model1-rom-dir> <trs80-zip-dir> <skipped.cas> <wanted.cas> <basic.cas>" >&2
    exit 1
fi
rom_dir=$1 zip_dir=$2
shift 2
for f in "$@"; do
    [ -f "$f" ] || { echo "$f not found" >&2; exit 1; }
done

make -C "$here/.." ${ZMAC:+ZMAC="$ZMAC"} >/dev/null

# The emulated One ROM's log lines and faults.  Set either empty to turn it off.
# The faults are casdrv.sh's, plus faults in image 1's and the driver's own
# commands.
export RBCP_LOG_LINES=${RBCP_LOG_LINES-400}
export RBCP_FAULTS=${RBCP_FAULTS-04:03:300:F,04:02:300:F,04:02:300:I,00:04:100:I,01:09:10:F,01:07:10:F,02:02:2:F,02:01:5:F,02:01:5:I,00:04:5:I,02:00:20:I,00:01:50:I}

# run.sh joins a directory's .cas files in name order.
cassette="$build/images-cassette"
rm -rf "$cassette"
mkdir -p "$cassette"
n=1
for f in "$@"; do
    cp "$f" "$cassette/$n-$(basename "$f")"
    n=$((n + 1))
done

# Each run is version:RAM KB:microseconds the device misses reads for after
# each command outside command-response mode.
failed=
for run in ${IMAGES_RUNS:-1.3:48:0 1.3:16:0 1.2:48:0 1.2:16:0 1.3:48:1500}; do
    level2=${run%%:*} rest=${run#*:}
    ram=${rest%%:*} miss=${rest#*:}
    seed=${RBCP_SEED:-$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')}
    echo "=== Level II v$level2, ${ram}KB, RBCP_MISS_US=$miss, RBCP_SEED=$seed"
    out="$build/images-$level2-$ram-$miss.log"
    rm -f "$build/trs80.log" "$out"
    if TRS80_LEVEL2=$level2 TRS80_RAM=$ram TRS80_TEST="$here/images.lua" \
        RBCP_MISS_US=$miss RBCP_SEED=$seed \
        "$here/run.sh" "$rom_dir" "$zip_dir" "$cassette" >"$out" 2>&1; then
        :
    else
        failed="$failed $run"
    fi
    grep -v '^\[dev\]' "$out" || true
done

if [ -n "$failed" ]; then
    echo "FAILED:$failed"
    exit 1
fi
echo "PASSED"
