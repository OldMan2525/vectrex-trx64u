// Vectrex core: the beam into a raster. Written for TRX64U-MultiCore (a much simpler stand-in for Vectrex_MiSTer's vectrex_beam_adapter + videodr0me_fb,
// which need SDRAM and far more logic than the partition has).
//
// Plotter (every 12 MHz beam sample, beam_ce): the beam position (the integrators, +-524287) is mapped as upstream's 'Normal' orientation does it:
// beam X is the vertical axis, beam Y the horizontal one; the calibrated view X -180000..180000, Y -135000..135000 (vectrex_beam_adapter.sv) becomes
// W x H = 240 x 320 pixels (3:4 portrait). A visible sample (beam_on, Z above the cut-off 24) writes its intensity (0..15) into the pixel.
// Frame buffer: 4 bits a pixel in H/64 = 5 banks of 64 rows x 256 columns (16K x 4 = 2 RAMB36 each; one 17-bit array would cost 14), true dual port:
// port A the plotter, port B the compositor.
// Port B belongs to the compositor (vectrex_comp.v): it reads every pixel once a frame and writes it back decayed (phosphor persistence).
// flip_v / flip_h mirror the picture (the orientation on real hardware is unverified).
`timescale 1ns / 1ps
module vectrex_vfb #(
    parameter integer W = 240,
    parameter integer H = 320,
    parameter integer SCALE = 3728,          // pixels = (pos + offset) * SCALE >> 22: 360000 * 3728 / 2^22 = 320, 270000 * 3728 / 2^22 = 240
    parameter integer OFS_X = 180000,
    parameter integer OFS_Y = 135000,
    parameter integer Z_CUT = 24
) (
    input  wire               clk,
    input  wire               beam_ce,
    input  wire signed [19:0] beam_x,
    input  wire signed [19:0] beam_y,
    input  wire        [7:0]  beam_z,
    input  wire               beam_on,
    input  wire               flip_v,
    input  wire               flip_h,
    input  wire        [8:0]  b_row,             // port B (the compositor): one address a clock, read (b_q one clock later) or write
    input  wire        [7:0]  b_col,
    input  wire               b_we,
    input  wire        [3:0]  b_wd,
    output wire        [3:0]  b_q,
    output reg         [15:0] plots = 16'd0      // visible samples written (diagnostics, wraps)
);
    localparam integer NB = (H + 63) / 64;

    // ------------------------------------------------------------------ plotter, three stages
    reg               s1 = 1'b0, s2 = 1'b0, s3 = 1'b0;
    reg signed [20:0] pv = 21'sd0, ph = 21'sd0;          // vertical (beam X), horizontal (beam Y) with the offset added
    reg        [3:0]  iz1 = 4'd0, iz2 = 4'd0, iz3 = 4'd0;
    reg signed [35:0] mv = 36'sd0, mh = 36'sd0;
    reg        [8:0]  row = 9'd0;
    reg        [7:0]  colp = 8'd0;
    wire       [6:0]  zx = (beam_z[6:0] > Z_CUT) ? beam_z[6:0] - Z_CUT : 7'd0;
    wire       [6:0]  zi = (zx >> 2) + 7'd2;
    wire       [13:0] mv_row = mv[35:22];
    wire       [13:0] mh_col = mh[35:22];
    always @(posedge clk) begin
        s1 <= 1'b0; s2 <= 1'b0; s3 <= 1'b0;
        if (beam_ce && beam_on && !beam_z[7] && zx != 7'd0) begin
            pv  <= $signed({beam_x[19], beam_x}) + OFS_X;
            ph  <= $signed({beam_y[19], beam_y}) + OFS_Y;
            iz1 <= (zi > 7'd15) ? 4'd15 : zi[3:0];
            s1  <= 1'b1;
        end
        if (s1) begin
            mv <= pv * $signed(SCALE);
            mh <= ph * $signed(SCALE);
            iz2 <= iz1;
            s2 <= !pv[20] && !ph[20];
        end
        if (s2) begin
            if (mv_row < H && mh_col < W) begin
                row  <= flip_v ? (H - 1 - mv_row[8:0]) : mv_row[8:0];
                colp <= flip_h ? (W - 1 - mh_col[7:0]) : mh_col[7:0];
                iz3  <= iz2;
                s3   <= 1'b1;
                plots <= plots + 16'd1;
            end
        end
    end

    // ------------------------------------------------------------------ the banks
    wire [3:0] q [0:NB-1];
    genvar b;
    generate for (b = 0; b < NB; b = b + 1) begin : bank
        (* ram_style = "block" *) reg [3:0] mem [0:16383];
        integer i;
        initial for (i = 0; i < 16384; i = i + 1) mem[i] = 4'd0;     // block RAM powers up as 0; this says so to the simulator
        reg [3:0] qa = 4'd0, qb = 4'd0;
        wire wa = s3 && row[8:6] == b;
        wire wbk = b_we && b_row[8:6] == b;
        always @(posedge clk) begin
            if (wa) mem[{row[5:0], colp}] <= iz3;
        end
        always @(posedge clk) begin
            if (wbk) mem[{b_row[5:0], b_col}] <= b_wd;
            qb <= mem[{b_row[5:0], b_col}];
        end
        assign q[b] = qb;
    end endgenerate
    reg [2:0] rbank = 3'd0;
    always @(posedge clk) rbank <= b_row[8:6];
    assign b_q = (rbank < NB) ? q[rbank] : 4'd0;
endmodule
