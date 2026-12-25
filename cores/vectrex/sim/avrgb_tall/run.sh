#!/bin/sh
# Tall-picture bench: sh run.sh <tree> <av_rgb.v to test> [only]   e.g. sh run.sh <tree> <tree>/cores/vectrex/mono/host/av_rgb.v 13
# only: 13 / 14 = the 848x1080 phase, 15 / 16 = the 424x540 phase (50 / 60 Hz, HDMI side on), 17 .. 19 = side bars (PX_AVOPT b1), 20 = both outputs at 848x1080,
#       none = all phases 1 .. 20 (long).  Alex's files in <tree> are only read; pix_layer.v is the Vectrex copy beside the av_rgb.v under test (it has PX_AVOPT).
set -e
here=$(cd "$(dirname "$0")" && pwd)
tree=$1; avr=$2; only=$3
D=$tree/host
pxl=$(dirname "$avr")/pix_layer.v
out=${OUT:-/tmp/avrgb_tall}
mkdir -p "$out"
python3 "$here/mk_tb.py" "$tree" "$out/tb_tall.v"
nice -n 15 iverilog -g2012 -o "$out/tb.vvp" -s tb "$out/tb_tall.v" "$avr" "$D/../cores/common/av_port.v" "$pxl" "$(dirname "$avr")/ddr2_port.v" "$D/sim/mig_ui_model.v"
nice -n 15 vvp -n "$out/tb.vvp" ${only:+"+only=$only"} | grep -v "finish\|^\[" 
