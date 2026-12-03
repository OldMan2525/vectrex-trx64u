#!/bin/sh
# Vectrex smooth vectors: the stroke recorder (vectrex_strokes.v) against a beam model (tb_strokes.v). Run from the repository root.
set -e
D=cores/vectrex
T=$(mktemp -d)
iverilog -g2012 -o "$T/tb" $D/sim/tb_strokes.v $D/rtl/trx/vectrex_strokes.v
(cd "$T" && vvp -n tb) | tee "$T/log"
grep -q "tb_strokes: PASS" "$T/log"
rm -rf "$T"
