#!/bin/sh
# Vectrex core bench (iverilog): vectrex_core with a stub of the machine (sim/stub_vectrex.v): the register block, the BIOS and cartridge loads through
# the host's ROM aperture behaviour and their read-back, the beam into the raster, the frame writer into a DDR2 model. Run from the repository root.
set -e
D=cores/vectrex
T=$(mktemp -d)
iverilog -g2012 -o "$T/tb" $D/sim/stub_vectrex.v $D/sim/tb_core.v $D/rtl/trx/vectrex_core.v $D/rtl/trx/vectrex_win.v $D/rtl/trx/vectrex_regs.v \
    $D/rtl/trx/vectrex_keys.v $D/rtl/trx/vectrex_nco.v $D/rtl/trx/vectrex_vfb.v $D/rtl/trx/vectrex_comp.v $D/rtl/trx/vectrex_pixw.v \
    $D/rtl/trx/vectrex_strokes.v $D/rtl/trx/vectrex_smooth.v $D/rtl/trx/vectrex_glow.v $D/rtl/trx/vectrex_sdpram.v
(cd "$T" && vvp -n tb) | tee "$T/log"
rm -rf "$T"
