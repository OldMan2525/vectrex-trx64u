// Vectrex core: the compositor. Written for TRX64U-MultiCore. It makes the picture the frame writer (vectrex_pixw.v) puts into the DDR2: FW x FH = 424 x 540
// RGB565, shown by the host 2 x (848 x 1080). The geometry is that of upstream's 1080p raster (vectrex_beam_adapter.sv, Normal orientation): the
// overlay artwork (an .art file's 1080p plane, 846 x 1080 at x 257 of 1360) is the whole frame at half size (423 x 540), the beam's calibrated view
// (810 x 1080 at artwork x 18) is 405 x 540 at frame x 9: the 240 x 320 beam raster (vectrex_vfb.v) scaled 27/16 = 1.6875 (nearest).
//
// Every output pixel (one per 2 sys_clk; 440 x 544 slots with the blanking, about 67 frames/s):
//   I    = the beam raster's pixel (0..15) at the scaled position, 0 outside the beam window
//   idx  = the overlay's palette index of this pixel (the line the frame writer fetched from the DDR2, ov_*), 0 when the overlay is off
//   pal[idx] = {gain RGB565, base RGB565} (a 256-entry RAM the app writes; entry 0 at power-up: no base, the phosphor colour as gain)
//   out  = base + gain * G(I) / 32 per channel, saturating, G = 32 (I / 15)^0.8 (the phosphor's gamma)
// so a clear pixel shows the beam in the phosphor colour, a filter tints it (gain = the filter colour) and shows a faint print (base), and opaque
// artwork shows the print only (gain 0). The app derives base and gain from the .art palette's RGBA (coreapp/cores/vectrex.cc).
// Decay: each raster pixel is read once or twice a frame (1.6875); the LAST read of it writes it back decayed (persistence: 0 short .. 3 long),
// so it decays exactly once a frame. Port B of the raster: even clocks read the pixel, odd clocks write the previous one back.
// Overlay lines: at the start of output line y the frame writer is asked for line y + 1 (and for line 0 at the last blank line); it reads the
// line (424 indices, 27 words) from the DDR2 into ovbuf half (line & 1) before the line is needed.
`timescale 1ns / 1ps
module vectrex_comp #(
    parameter integer FW = 424,
    parameter integer FH = 540,
    parameter integer HB = 16,
    parameter integer VB = 4,
    parameter integer BX0 = 9,             // beam window: x 9 .. 413 (405 pixels)
    parameter integer BW = 405
) (
    input  wire        clk,
    input  wire [1:0]  persist,
    input  wire        ov_on,              // the overlay's indices are used (else every pixel is entry 0)
    // the beam raster's port B
    output wire [8:0]  b_row,
    output wire [7:0]  b_col,
    output wire        b_we,
    output wire [3:0]  b_wd,
    input  wire [3:0]  b_q,
    // the palette's load port (the app, through the window), byte address = entry * 4 + lane (lane 0/1 base lo/hi, 2/3 gain lo/hi)
    input  wire        pal_we,
    input  wire [9:0]  pal_wa,
    input  wire [7:0]  pal_wd,
    output reg  [7:0]  pal_rq = 8'd0,
    // overlay lines: requests to the frame writer's DDR2 side, the line words it writes back (ui_clk)
    output reg         ov_req_tgl = 1'b0,
    output reg  [9:0]  ov_req_line = 10'd0,
    input  wire        ov_wclk,
    input  wire        ov_we,
    input  wire [5:0]  ov_wa,              // {half, word}
    input  wire [127:0] ov_wd,
    // the picture
    output reg         ce_pix = 1'b0,
    output reg  [15:0] rgb = 16'h0000,
    output reg         hblank = 1'b1,
    output reg         vblank = 1'b1
);
    // ------------------------------------------------------------------ timing
    reg        ph = 1'b0;
    reg  [9:0] fx = 10'd0, fy = 10'd0;
    reg  [8:0] ry = 9'd0;
    reg  [7:0] rx = 8'd0;
    reg  [5:0] ay = 6'd0, ax = 6'd0;           // the 16/27 accumulators (0..26, + 16 needs 6 bits)
    wire       vis_y = fy < FH;
    wire       in_beam = vis_y && fx >= BX0 && fx < BX0 + BW;
    wire       last_x = ax + 6'd16 >= 6'd27;
    wire       last_y = ay + 6'd16 >= 6'd27;

    // port B: even clock (ph 0) reads this pixel, odd clock (ph 1) writes the previous one back
    reg  [8:0] wa_r = 9'd0; reg [7:0] wa_c = 8'd0;
    reg        wpend = 1'b0;
    reg  [3:0] wdreg = 4'd0;
    assign b_row = ph ? wa_r : ry;
    assign b_col = ph ? wa_c : rx;
    assign b_we  = ph && wpend;
    assign b_wd  = wdreg;

    function [3:0] decay(input [3:0] v, input [1:0] p);
        reg [3:0] d;
        begin
            case (p)
                2'd0: d = 4'd8;
                2'd1: d = 4'd4;
                2'd2: d = 4'd2;
                default: d = 4'd1;
            endcase
            decay = (v > d) ? v - d : 4'd0;
        end
    endfunction

    // the overlay line buffer: two lines of 32 words (27 used)
    (* ram_style = "distributed" *) reg [127:0] ovbuf [0:63];   // small: LUT RAM (block RAM is nearly full in the flat build)
    always @(posedge ov_wclk) if (ov_we) ovbuf[ov_wa] <= ov_wd;
    reg [127:0] ovw = 128'd0;

    // stage 1 (captured at the odd clock): this pixel's beam value, overlay index, flags
    reg        s1 = 1'b0, s1_hb = 1'b1, s1_vb = 1'b1;
    reg  [3:0] s1_i = 4'd0;
    reg  [7:0] s1_idx = 8'd0;

    always @(posedge clk) begin
        ph <= ~ph;
        s1 <= 1'b0;
        if (!ph) begin
            ovw <= ovbuf[{fy[0], fx[8:4]}];
        end else begin
            // pixel (fx, fy): b_q holds the raster's value read on the even clock
            s1     <= 1'b1;
            s1_i   <= in_beam ? b_q : 4'd0;
            s1_idx <= (ov_on && vis_y && fx < FW) ? ovw[{fx[3:0], 3'b000} +: 8] : 8'd0;
            s1_hb  <= !(fx < FW);
            s1_vb  <= !vis_y;
            wa_r   <= ry; wa_c <= rx;
            wdreg  <= decay(b_q, persist);
            wpend  <= in_beam && last_x && last_y;
            // the next pixel
            if (fx == 10'd0) begin
                if (fy < FH - 1) begin ov_req_line <= fy + 10'd1; ov_req_tgl <= ~ov_req_tgl; end
                else if (fy == FH + VB - 1) begin ov_req_line <= 10'd0; ov_req_tgl <= ~ov_req_tgl; end
            end
            if (in_beam) begin
                if (last_x) begin ax <= ax + 6'd16 - 6'd27; rx <= rx + 8'd1; end
                else ax <= ax + 6'd16;
            end
            if (fx == FW + HB - 1) begin
                fx <= 10'd0; ax <= 6'd0; rx <= 8'd0;
                if (fy == FH + VB - 1) begin
                    fy <= 10'd0; ay <= 6'd0; ry <= 9'd0;
                end else begin
                    fy <= fy + 10'd1;
                    if (vis_y) begin
                        if (last_y) begin ay <= ay + 6'd16 - 6'd27; ry <= ry + 9'd1; end
                        else ay <= ay + 6'd16;
                    end
                end
            end else fx <= fx + 10'd1;
        end
    end

    // ------------------------------------------------------------------ the palette: four byte lanes of 256 entries
    (* ram_style = "distributed" *) reg [7:0] pl0 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pl1 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pl2 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pl3 [0:255];
    integer k;
    initial begin
        for (k = 0; k < 256; k = k + 1) begin pl0[k] = 8'h00; pl1[k] = 8'h00; pl2[k] = 8'h00; pl3[k] = 8'h00; end
        pl2[0] = 8'hBF; pl3[0] = 8'hEF;        // entry 0: gain 0xEFBF (R 29, G 61, B 31: the phosphor of the first release)
    end
    wire [7:0] pe = pal_wa[9:2];
    always @(posedge clk) begin
        if (pal_we) case (pal_wa[1:0])
            2'd0: pl0[pe] <= pal_wd;
            2'd1: pl1[pe] <= pal_wd;
            2'd2: pl2[pe] <= pal_wd;
            default: pl3[pe] <= pal_wd;
        endcase
        case (pal_wa[1:0])
            2'd0: pal_rq <= pl0[pe];
            2'd1: pal_rq <= pl1[pe];
            2'd2: pal_rq <= pl2[pe];
            default: pal_rq <= pl3[pe];
        endcase
    end
    reg [15:0] base_q = 16'd0, gain_q = 16'd0;
    always @(posedge clk) begin
        base_q <= {pl1[s1_idx], pl0[s1_idx]};
        gain_q <= {pl3[s1_idx], pl2[s1_idx]};
    end

    // ------------------------------------------------------------------ stage 2 (palette read) and 3 (blend)
    function [5:0] gam(input [3:0] i);
        case (i)
            4'd0: gam = 6'd0;   4'd1: gam = 6'd4;   4'd2: gam = 6'd6;   4'd3: gam = 6'd9;
            4'd4: gam = 6'd11;  4'd5: gam = 6'd13;  4'd6: gam = 6'd15;  4'd7: gam = 6'd17;
            4'd8: gam = 6'd19;  4'd9: gam = 6'd21;  4'd10: gam = 6'd23; 4'd11: gam = 6'd25;
            4'd12: gam = 6'd27; 4'd13: gam = 6'd29; 4'd14: gam = 6'd30; default: gam = 6'd32;
        endcase
    endfunction
    reg        s2 = 1'b0, s2_hb = 1'b1, s2_vb = 1'b1;
    reg  [5:0] s2_g = 6'd0;
    always @(posedge clk) begin
        s2 <= s1; s2_hb <= s1_hb; s2_vb <= s1_vb; s2_g <= gam(s1_i);
    end
    wire [11:0] mr = gain_q[15:11] * s2_g;
    wire [11:0] mg = gain_q[10:5]  * s2_g;
    wire [11:0] mb = gain_q[4:0]   * s2_g;
    wire [6:0]  r7 = base_q[15:11] + mr[10:5];
    wire [7:0]  g8 = base_q[10:5]  + mg[11:5];
    wire [6:0]  b7 = base_q[4:0]   + mb[10:5];
    always @(posedge clk) begin
        ce_pix <= s2;
        if (s2) begin
            rgb <= { (r7 > 7'd31) ? 5'd31 : r7[4:0], (g8 > 8'd63) ? 6'd63 : g8[5:0], (b7 > 7'd31) ? 5'd31 : b7[4:0] };
            hblank <= s2_hb;
            vblank <= s2_vb;
        end
    end
endmodule
