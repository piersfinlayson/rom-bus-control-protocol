#!/bin/sh
# run.sh — runs a CMD program on an emulated TRS-80 Model I with an emulated
# One ROM in ROM A's socket and cassette_server.py at the far end of its
# pipe.  See README.md in this directory.
#
# usage: run.sh <model1-rom-dir> <trs80-zip-dir> <cas-dir> [cmd-file]
#
# <model1-rom-dir> holds rom_a_L2_v13.bin and rom_b_L2_v13.bin, or trs80l2.zip,
# <trs80-zip-dir> holds MAME's trs80.zip and <cas-dir> holds the .cas files
# cassette_server.py plays.  There are no defaults.  Without [cmd-file] this
# builds and runs the harness's self-check.
#
# Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>

set -e

here=$(cd "$(dirname "$0")" && pwd)
build="$here/../build"
roms="$build/mame-roms"
python=${PYTHON:-python3}

if [ $# -lt 3 ] || [ $# -gt 4 ]; then
    echo "usage: $0 <model1-rom-dir> <trs80-zip-dir> <cas-dir> [cmd-file]" >&2
    exit 1
fi
rom_dir=$1 zip_dir=$2 cas_dir=$3 cmd=$4

# MAME's Level II sets: v1.3 is -bios rsl2, v1.2 is -bios level2.
case ${TRS80_LEVEL2:-1.3} in
    1.3) v=v13 bios=rsl2 z1=rom-a_alt.z1 z2=rom-b_alt.z2 z3=rom-c_alt.z3
         crcs="be46faf5 6c791c2d 55b3ad13" ;;
    1.2) v=v12 bios=level2 z1=rom-a.z1 z2=rom-b.z2 z3=rom-c.z3
         crcs="37c59db2 05818718 306e5d66" ;;
    *)   echo "TRS80_LEVEL2 must be 1.3 or 1.2" >&2; exit 1 ;;
esac

# ROM A and ROM B, or MAME's trs80l2.zip, which holds both versions' ROMs.
mame_set=
if [ ! -f "$rom_dir/rom_a_L2_$v.bin" ] && [ ! -f "$rom_dir/rom_b_L2_$v.bin" ] &&
   [ -f "$rom_dir/trs80l2.zip" ]; then
    mame_set=$rom_dir/trs80l2.zip
    set -- "$zip_dir/trs80.zip"
else
    set -- "$rom_dir/rom_a_L2_$v.bin" "$rom_dir/rom_b_L2_$v.bin" "$zip_dir/trs80.zip"
fi
missing=
for f in "$@"; do
    [ -f "$f" ] || missing="$missing $f"
done
[ -d "$cas_dir" ] || missing="$missing $cas_dir"
if [ -n "$missing" ]; then
    echo "missing:$missing" >&2
    echo "see README.md in this directory for where these come from" >&2
    exit 1
fi
set -- "$cas_dir"/*.cas
[ -f "$1" ] || { echo "$cas_dir doesn't contain a .cas file" >&2; exit 1; }

command -v mame >/dev/null || { echo "mame is not installed" >&2; exit 1; }
command -v unzip >/dev/null || { echo "unzip is not installed" >&2; exit 1; }
"$python" -c 'import serial' 2>/dev/null ||
    { echo "$python doesn't have pyserial — set PYTHON to one that does" >&2; exit 1; }

mkdir -p "$build"
if [ -z "$cmd" ]; then
    zmac=${ZMAC:-zmac}
    command -v "$zmac" >/dev/null ||
        { echo "zmac is not installed — set ZMAC to its path" >&2; exit 1; }
    "$zmac" --oo cmd --od "$build" "$here/selfcheck.z" >/dev/null
    cmd="$build/selfcheck.cmd"
    : "${TRS80_TEST:=$here/selfcheck.lua}"
fi
[ -f "$cmd" ] || { echo "$cmd not found" >&2; exit 1; }
cmd=$(cd "$(dirname "$cmd")" && pwd)/$(basename "$cmd")

# MAME's set is three 4KB ROMs.  The Model I's are ROM A, 8KB, and ROM B,
# whose first 4KB is used.
set=$roms/trs80l2
rm -rf "$roms"
mkdir -p "$set"
if [ -n "$mame_set" ]; then
    unzip -q -o -d "$set" "$mame_set" "$z1" "$z2" "$z3" ||
        { echo "$mame_set doesn't contain $z1, $z2 and $z3" >&2; exit 1; }
else
    dd if="$rom_dir/rom_a_L2_$v.bin" of="$set/$z1" bs=4096 count=1 2>/dev/null
    dd if="$rom_dir/rom_a_L2_$v.bin" of="$set/$z2" bs=4096 skip=1 count=1 2>/dev/null
    dd if="$rom_dir/rom_b_L2_$v.bin" of="$set/$z3" bs=4096 count=1 2>/dev/null
fi
unzip -q -o -d "$set" "$zip_dir/trs80.zip" mcm6670p.z29 ||
    { echo "$zip_dir/trs80.zip doesn't contain mcm6670p.z29" >&2; exit 1; }
"$python" - "$set" "${TRS80_LEVEL2:-1.3}" "$z1" "$z2" "$z3" $crcs <<'EOF'
import os, sys, zlib
want = dict(zip(sys.argv[3:6], (int(c, 16) for c in sys.argv[6:9])))
want["mcm6670p.z29"] = 0x0033f2b9
bad = []
for name, crc in want.items():
    with open(os.path.join(sys.argv[1], name), "rb") as f:
        got = zlib.crc32(f.read())
    if got != crc:
        bad.append("%s CRC %08x, wanted %08x" % (name, got, crc))
if bad:
    sys.exit("these aren't Level II v%s:\n  " % sys.argv[2] + "\n  ".join(bad))
EOF

port=$("$python" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
saves="$build/cassette-saves"
rm -rf "$saves"
mkdir -p "$saves"
log="$build/trs80.log"
server_log="$build/cassette_server.log"
ready="$build/cassette_server.ready"
rm -f "$ready"

throttle=-nothrottle
[ -z "$TRS80_REAL_TIME" ] || throttle=

mame_pid= server_pid=
cleanup() {
    for pid in $server_pid $mame_pid; do
        kill "$pid" 2>/dev/null || true
    done
}
trap cleanup EXIT INT TERM

# On macOS -video none doesn't stop SDL bringing the real video subsystem up,
# and that pulls the desktop across to a new Space.  SDL_VIDEODRIVER=dummy
# stops that.
#
# The Lua script ends the run.  A status line from MAME means it died, most
# likely of SIGPIPE when cassette_server.py went away first.
{
    SDL_VIDEODRIVER=dummy TRS80_HERE="$here" TRS80_PORT="$port" TRS80_CMD="$cmd" \
    TRS80_TEST="$TRS80_TEST" TRS80_CASSETTE="$(printf '%s\n' "$@")" TRS80_SAVES="$saves" \
    TRS80_READY="$ready" \
    mame trs80l2 -bios "$bios" -rompath "$roms" \
         -video none -sound none -skip_gameinfo $throttle \
         -cfg_directory "$build/mame-cfg" -nvram_directory "$build/mame-nvram" \
         -snapshot_directory "$build" \
         -autoboot_script "$here/trs80.lua" 2>&1
    status=$?
    [ $status -eq 0 ] || echo "mame exited with status $status"
} | tee "$log" &
mame_pid=$!

# cassette_server.py connects to MAME, which listens once trs80.lua is running.
# A cassette_server.py started before then fails, so it is started until one
# stays up or the run is over.  The emulated One ROM doesn't write to the socket
# until $ready exists.
tries=0
while :; do
    "$python" "$here/../../server/cassette_server.py" --save "$saves" \
        "socket://127.0.0.1:$port" "$@" 2>"$server_log" &
    server_pid=$!
    sleep 1
    if kill -0 "$server_pid" 2>/dev/null; then
        : >"$ready"
        break
    fi
    kill -0 "$mame_pid" 2>/dev/null || break
    tries=$((tries + 1))
    if [ $tries -ge 30 ]; then
        echo "cassette_server.py didn't connect:" >&2
        cat "$server_log" >&2
        exit 1
    fi
done

wait "$mame_pid" || true
mame_pid=
sed 's/^/[cassette_server.py] /' "$server_log"
grep -q '^\[trs80\] PASS$' "$log"
