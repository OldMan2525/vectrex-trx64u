// Vectrex core: a simple dual-port RAM in Vivado's block RAM template (one write port, one registered read port, one clock, each in its own
// always block), so it is block RAM and not LUTs. Written for TRX64U-MultiCore.
`timescale 1ns / 1ps
module vectrex_sdpram #(
    parameter integer W = 8,
    parameter integer A = 12
) (
    input  wire         clk,
    input  wire         we,
    input  wire [A-1:0] wa,
    input  wire [W-1:0] wd,
    input  wire [A-1:0] ra,
    output reg  [W-1:0] q = {W{1'b0}}
);
    (* ram_style = "block" *) reg [W-1:0] mem [0:(1 << A) - 1];
    integer i;
    initial for (i = 0; i < (1 << A); i = i + 1) mem[i] = {W{1'b0}};
    always @(posedge clk) if (we) mem[wa] <= wd;
    always @(posedge clk) q <= mem[ra];
endmodule
