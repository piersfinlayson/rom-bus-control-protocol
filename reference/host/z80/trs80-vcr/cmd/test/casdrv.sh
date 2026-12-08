#!/bin/sh
# casdrv.sh — builds CASDRV/CMD and runs casdrv.lua against it with run.sh, on
# each Level II version and RAM size.  See README.md in this directory.
#
# usage: casdrv.sh <model1-rom-dir> <trs80-zip-dir> <skipped.cas> <wanted.cas> <basic.cas>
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
export RBCP_LOG_LINES=${RBCP_LOG_LINES-400}
export RBCP_FAULTS=${RBCP_FAULTS-04:03:300:F,04:02:300:F,04:02:300:I,00:04:100:I}

# run.sh joins a directory's .cas files in name order.
cassette="$build/casdrv-cassette"
rm -rf "$cassette"
mkdir -p "$cassette"
n=1
for f in "$@"; do
    cp "$f" "$cassette/$n-$(basename "$f")"
    n=$((n + 1))
done

failed=
for run in ${CASDRV_RUNS:-1.3:48 1.3:32 1.3:16 1.2:48 1.2:16}; do
    level2=${run%:*} ram=${run#*:}
    seed=${RBCP_SEED:-$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')}
    echo "=== Level II v$level2, ${ram}KB, RBCP_SEED=$seed"
    out="$build/casdrv-$level2-$ram.log"
    rm -f "$build/trs80.log" "$out"
    if TRS80_LEVEL2=$level2 TRS80_RAM=$ram TRS80_TEST="$here/casdrv.lua" RBCP_SEED=$seed \
        "$here/run.sh" "$rom_dir" "$zip_dir" "$cassette" "$build/casdrv.cmd" \
        >"$out" 2>&1; then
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
