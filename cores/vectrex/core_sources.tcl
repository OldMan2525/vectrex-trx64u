# Layer-2 synthesis of the Vectrex core, out of context (the core owns its recipe).
# Sourced from host/ (Vivado's working directory) by host/core.tcl (core stage). Needs $part and $bdir; sets l2_dcp.
# Read: Vectrex_MiSTer's machine as changed here (rtl/src, VHDL-2008 and Verilog, see rtl/NOTICE; its cartridge is replaced by
# rtl/trx/vectrex_cartridge.vhd), our glue (rtl/trx) and the partition's edge (layer2_vectrex.v). No 1541, no IEC bus.
set vx ../cores/vectrex
set l2_dcp [file join $bdir layer2_vectrex_ooc.dcp]
create_project -in_memory -part $part
set_property target_language Verilog [current_project]
read_vhdl -vhdl2008 [list $vx/rtl/src/via6522.vhd $vx/rtl/src/vectrex_analog_frontend.vhd $vx/rtl/trx/vectrex_cartridge.vhd $vx/rtl/src/vectrex.vhd]
# upstream's Verilog as SystemVerilog, as Quartus reads it for MiSTer (mc6809is.v declares regs inside unnamed blocks)
read_verilog -sv [concat [glob $vx/rtl/src/*.v] [glob $vx/rtl/src/jt49/*.v]]
read_verilog [concat [glob $vx/rtl/trx/*.v] [list $vx/layer2_vectrex.v]]
synth_design -top layer2_vectrex -part $part -mode out_of_context
write_checkpoint -force $l2_dcp
report_utilization -file $bdir/utilization_vectrex_synth.rpt
report_utilization -hierarchical -hierarchical_depth 3 -file $bdir/utilization_vectrex_hier_synth.rpt
set fh [open $bdir/utilization_vectrex_synth.rpt]
foreach ln [split [read $fh] "\n"] {
  if {[regexp {^\| (Slice LUTs\*?|Slice Registers|Block RAM Tile|RAMB36|RAMB18|DSPs) } $ln]} { puts "=== vectrex synth $ln" }
}
close $fh
close_project
puts "=== Vectrex module synthesized out of context ($l2_dcp)"
