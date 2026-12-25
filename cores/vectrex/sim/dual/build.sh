#!/bin/sh
# [BENCH=tb_dots] sh build.sh <host dir (cores/vectrex/mono/host)> <tree> <out> [-DOLD]   builds the bench with verilator (5.x) into <out>/<bench> (tb_dual, or tb_dots: every rendered pixel)
set -e
here=$(cd "$(dirname "$0")" && pwd); D=$1; tree=$2; out=$3; shift 3
B=${BENCH:-tb_dual}
mkdir -p "$out"; python3 "$here/mk_lean.py" "$D/ddr2_lean.v" "$out/lean_sim.v"
R=$here/../../rtl/trx
verilator --binary --timing -O3 -j 2 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-WIDTH -CFLAGS "-O2" --top-module $B --Mdir "$out/obj" -o ../$B "$@" \
  "$here/$B.v" "$out/lean_sim.v" "$D/ddr2_port.v" "$D/pix_layer.v" "$D/av_rgb.v" "$tree/cores/common/av_port.v" \
  "$R/vectrex_strokes.v" "$R/vectrex_smooth.v" "$R/vectrex_glow.v" "$R/vectrex_sdpram.v" > "$out/build.log" 2>&1 || { grep -m20 -E '%Error|error' "$out/build.log"; exit 1; }
