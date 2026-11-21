// Vectrex core: the 24 MHz machine clock enable from the host's sys_clk. Written for TRX64U-MultiCore (pattern of cores/ti99/rtl/trx/clkgen_nco.v).
// The machine (Vectrex_MiSTer's vectrex.vhd) was written for a 24 MHz clock; here it runs on sys_clk, which follows the System Mode (host/mode_ctl.v):
//     vmode 0 PAL 31,527,778 Hz   1 NTSC 32,725,694 Hz   2 PAL-60 32,765,152 Hz   3 NTSC-50 31,584,821 Hz
// A 32-bit phase accumulator with increment round(24 MHz * 2^32 / clk_hz) chosen by vmode gives the exact average rate in every mode; the enable
// jitters by one sys_clk (the machine only uses clock + enables). The CPU's 1.5 MHz E clock, the 12 MHz beam sample and the PSG all derive from it.
`timescale 1ns / 1ps
module vectrex_nco #(
    parameter integer F_HZ     = 24000000,
    parameter integer CLK_HZ_0 = 31527778,
    parameter integer CLK_HZ_1 = 32725694,
    parameter integer CLK_HZ_2 = 32765152,
    parameter integer CLK_HZ_3 = 31584821
) (
    input  wire       clk,
    input  wire [1:0] vmode,
    output reg        ce = 1'b0
);
    function [31:0] inc(input [63:0] f, input [63:0] c);
        reg [63:0] r;
        begin
            r = ((f << 32) + (c >> 1)) / c;
            inc = r[31:0];
        end
    endfunction
    localparam [31:0] I0 = inc(F_HZ, CLK_HZ_0), I1 = inc(F_HZ, CLK_HZ_1), I2 = inc(F_HZ, CLK_HZ_2), I3 = inc(F_HZ, CLK_HZ_3);
    reg [31:0] i_q = I0;
    reg [31:0] acc = 32'd0;
    wire [32:0] s = {1'b0, acc} + {1'b0, i_q};
    always @(posedge clk) begin
        case (vmode)
            2'd0: i_q <= I0;
            2'd1: i_q <= I1;
            2'd2: i_q <= I2;
            default: i_q <= I3;
        endcase
        acc <= s[31:0];
        ce  <= s[32];
    end
endmodule
