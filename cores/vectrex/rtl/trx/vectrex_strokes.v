// Vectrex core, smooth vectors: the beam into lists of strokes. Written for TRX64U-MultiCore.
//
// Every 12 MHz beam sample (beam_ce) is mapped to the 848 x 1080 smooth picture in 1/8 pixel (upstream's 1080p geometry, vectrex_beam_adapter.sv,
// Normal orientation: beam X is the row, beam Y the column; the calibrated view X +-180000, Y +-135000 is 1080 x 810 pixels at column 18):
//     row8 = (beam_x + 180000) * 12582 >> 19        0 .. 8639
//     col8 = (beam_y + 135000) * 12582 >> 19 + 144   144 .. 6623
// Visible samples (beam on, Z above the cut-off 24) are joined into strokes. While the Vectrex draws a line its integrators move by the same
// amount every sample (vectrex_analog_frontend.vhd: x += REF - Y, y += DAC - REF while RAMP is on), so a stroke grows while the step from sample
// to sample (in the integrators' own units) stays the stroke's first step, within 2 + 1/32 of it (rounding of the integrators), and Z stays
// within 3. A corner, a beam that stops (a dot) or starts moving, or a change of brightness ends the stroke at its last point, and the next one
// starts there (no gaps at the corners). A circle drawn as many short sides is as many strokes; a stroke of one place is a dot. A record (72 bits):  {n[8:0] samples (saturating), z[6:0], y1[13:0], x1[13:0], y0[13:0], x0[13:0]}.
//
// Frames: the BIOS's Wait_Recal loads Timer 2 once per frame (50 Hz). A load of 0x2000 or more (5.5 ms), at least 10 ms after the last frame end,
// ends the frame; without one for 40 ms the frame ends anyway. At a frame end the open stroke is written and the lists turn: three lists of
// 1024 strokes (rec, cur, prev). The list being written becomes 'cur', the old 'cur' becomes 'prev', the old 'prev' is written next. The smooth
// renderer (vectrex_smooth.v) is told by a toggle (frame_tgl, with the list numbers and counts) and draws cur and prev; it has 20 ms before the
// list it reads as prev is written again. More than 1024 strokes in a frame: the rest are dropped and counted (dropped).
`timescale 1ns / 1ps
module vectrex_strokes #(
    parameter integer N     = 1024,
    parameter integer Z_CUT = 24
) (
    input  wire               clk,
    input  wire               beam_ce,
    input  wire signed [19:0] beam_x,
    input  wire signed [19:0] beam_y,
    input  wire        [7:0]  beam_z,
    input  wire               beam_on,
    input  wire               t2_reload,
    input  wire        [15:0] t2_period,
    input  wire               flip_v,
    input  wire               flip_h,
    // the lists, read by the renderer (rclk)
    input  wire               rclk,
    input  wire        [1:0]  r_list,
    input  wire        [9:0]  r_idx,
    output reg         [71:0] r_q,
    // a frame is ready: toggle, with cur / prev and their stroke counts (stable while the toggle is new)
    output reg                frame_tgl = 1'b0,
    output reg         [1:0]  cur_list = 2'd0,
    output reg         [1:0]  prev_list = 2'd2,
    output reg         [10:0] cur_n = 11'd0,
    output reg         [10:0] prev_n = 11'd0,
    output reg         [15:0] dropped = 16'd0,
    output reg         [15:0] frames = 16'd0
);
    // ------------------------------------------------------------------ 1. the sample in picture coordinates (1/8 pixel)
    reg               s0 = 1'b0, s1 = 1'b0;
    reg signed [20:0] hx = 21'sd0, hy = 21'sd0;
    reg               v0 = 1'b0, v1 = 1'b0;
    reg        [6:0]  z0 = 7'd0, z1 = 7'd0;
    reg signed [19:0] rx0 = 20'sd0, ry0 = 20'sd0, rx1 = 20'sd0, ry1 = 20'sd0;   // the raw integrators
    reg signed [35:0] mx = 36'sd0, my = 36'sd0;
    always @(posedge clk) begin
        s0 <= beam_ce;
        if (beam_ce) begin
            hx <= $signed({beam_x[19], beam_x}) + 21'sd180000;
            hy <= $signed({beam_y[19], beam_y}) + 21'sd135000;
            v0 <= beam_on && !beam_z[7] && beam_z[6:0] > Z_CUT;
            z0 <= beam_z[6:0];
            rx0 <= beam_x; ry0 <= beam_y;
        end
        s1 <= s0;
        if (s0) begin
            mx <= hx * $signed(36'sd12582);
            my <= hy * $signed(36'sd12582);
            v1 <= v0;
            z1 <= z0;
            rx1 <= rx0; ry1 <= ry0;
        end
    end
    // clamp into the picture (a beam outside it is drawn at the edge, as upstream clips)
    wire signed [16:0] r8s = mx[35:19];
    wire signed [16:0] c8s = my[35:19];
    wire [13:0] r8c = r8s < 0 ? 14'd0 : r8s > 17'sd8639 ? 14'd8639 : r8s[13:0];
    wire [13:0] c8c = c8s < 0 ? 14'd144 : c8s > 17'sd6479 ? 14'd6623 : c8s[13:0] + 14'd144;
    wire [13:0] r8 = flip_v ? 14'd8639 - r8c : r8c;
    wire [13:0] c8 = flip_h ? 14'd6767 - c8c : c8c;

    // a small queue: the builder takes 2 clocks a point, the samples come at most every 2 (12 of 32 MHz on average)
    reg [75:0] q [0:3];
    reg [1:0]  qw = 2'd0, qr = 2'd0;
    always @(posedge clk) if (s1) begin q[qw] <= {ry1, rx1, v1, z1, r8, c8}; qw <= qw + 2'd1; end
    wire       q_has = qw != qr;
    wire [75:0] qh = q[qr];

    // ------------------------------------------------------------------ 2. frame ends
    reg  [20:0] since = 21'd0;                   // sys_clk since the last frame end (saturating)
    localparam [20:0] T_MIN = 21'd320000;        // 10 ms at 32 MHz
    localparam [20:0] T_MAX = 21'd1280000;       // 40 ms
    reg         fend_req = 1'b0;
    reg         fend_ack = 1'b0;
    always @(posedge clk) begin
        if (since != 21'h1FFFFF) since <= since + 21'd1;
        if ((t2_reload && t2_period >= 16'h2000 && since >= T_MIN) || since >= T_MAX) fend_req <= 1'b1;
        if (fend_ack) begin fend_req <= 1'b0; since <= 21'd0; end
    end

    // ------------------------------------------------------------------ 3. the builder
    reg         open = 1'b0;
    reg  [13:0] x0 = 14'd0, y0 = 14'd0, xl = 14'd0, yl = 14'd0;
    reg  [6:0]  zc = 7'd0;
    reg  [8:0]  n = 9'd0;
    reg  [1:0]  rec_list = 2'd1;
    reg  [10:0] rec_n = 11'd0;
    reg signed [19:0] lrx = 20'sd0, lry = 20'sd0;   // the last point's integrators
    reg signed [20:0] sx = 21'sd0, sy = 21'sd0;     // the stroke's step
    reg         have_step = 1'b0;
    // point under work
    reg         ph = 1'b0;                       // 0: take a point (A), 1: decide (B)
    reg         pv = 1'b0;
    reg  [6:0]  pz = 7'd0;
    reg  [13:0] px = 14'd0, py = 14'd0;
    reg signed [20:0] tx = 21'sd0, ty = 21'sd0;     // this point's step
    reg         off = 1'b0;                      // it is not the stroke's step
    wire signed [20:0] nx = $signed({qh[55], qh[55:36]}) - $signed({lrx[19], lrx});
    wire signed [20:0] ny = $signed({qh[75], qh[75:56]}) - $signed({lry[19], lry});
    wire signed [20:0] ex = nx - sx, ey = ny - sy;
    wire [20:0] aex = ex[20] ? -ex : ex, aey = ey[20] ? -ey : ey;
    wire [20:0] asx = sx[20] ? -sx : sx, asy = sy[20] ? -sy : sy;
    wire [20:0] tol = 21'd2 + ((asx > asy ? asx : asy) >> 5);
    wire        zjump = (pz > zc ? pz - zc : zc - pz) > 7'd3;

    // the write port of the lists
    reg         we = 1'b0;
    reg  [71:0] wd = 72'd0;
    reg  [9:0]  wi = 10'd0;
    reg  [1:0]  wl = 2'd0;
    task emit(input [13:0] ax, input [13:0] ay, input [13:0] bx, input [13:0] by, input [6:0] z, input [8:0] cnt);
        begin
            if (rec_n < N) begin
                we <= 1'b1; wl <= rec_list; wi <= rec_n[9:0]; wd <= {cnt, z, by, bx, ay, ax};
                rec_n <= rec_n + 11'd1;
            end else if (dropped != 16'hFFFF) dropped <= dropped + 16'd1;
        end
    endtask

    always @(posedge clk) begin
        we <= 1'b0;
        fend_ack <= 1'b0;
        if (!ph) begin
            if (fend_req && !fend_ack) begin
                // frame end: write the open stroke, turn the lists
                if (open) emit(x0, y0, xl, yl, zc, n);
                open <= 1'b0;
                fend_ack <= 1'b1;
            end else if (fend_ack) begin
                // (the clock after: rec_n holds the last count)
                prev_list <= cur_list; prev_n <= cur_n;
                cur_list  <= rec_list; cur_n  <= rec_n;
                rec_list  <= prev_list; rec_n <= 11'd0;
                frame_tgl <= ~frame_tgl;
                frames    <= frames + 16'd1;
            end else if (q_has) begin
                // A: the point against the open stroke
                qr <= qr + 2'd1;
                pv <= qh[35]; pz <= qh[34:28]; py <= qh[27:14]; px <= qh[13:0];
                tx <= nx; ty <= ny;
                off <= have_step && (aex > tol || aey > tol);
                lrx <= qh[55:36]; lry <= qh[75:56];
                ph <= 1'b1;
            end
        end else begin
            // B: decide
            ph <= 1'b0;
            if (!open) begin
                if (pv) begin open <= 1'b1; x0 <= px; y0 <= py; xl <= px; yl <= py; zc <= pz; n <= 9'd1; have_step <= 1'b0; end
            end else if (!pv) begin
                emit(x0, y0, xl, yl, zc, n);
                open <= 1'b0;
            end else if (zjump || off) begin
                // the stroke ends at its last point, the next starts there with this step
                emit(x0, y0, xl, yl, zc, n);
                x0 <= xl; y0 <= yl; xl <= px; yl <= py; zc <= pz; n <= 9'd1;
                sx <= tx; sy <= ty; have_step <= 1'b1;
            end else begin
                xl <= px; yl <= py;
                if (!have_step) begin sx <= tx; sy <= ty; have_step <= 1'b1; end
                if (n != 9'h1FF) n <= n + 9'd1;
            end
        end
    end

    // ------------------------------------------------------------------ the three lists (written here, read by the renderer)
    // RAM placement is explicit (the flat build's block RAM is nearly full; Vivado otherwise builds memories it cannot fit out of LUTs)
    (* ram_style = "block" *) reg [71:0] l0 [0:N-1];
    (* ram_style = "block" *) reg [71:0] l1 [0:N-1];
    (* ram_style = "block" *) reg [71:0] l2 [0:N-1];
    always @(posedge clk) if (we) case (wl)
        2'd0: l0[wi] <= wd;
        2'd1: l1[wi] <= wd;
        default: l2[wi] <= wd;
    endcase
    reg [71:0] q0 = 72'd0, q1 = 72'd0, q2 = 72'd0;
    reg [1:0]  rl = 2'd0;
    always @(posedge rclk) begin
        q0 <= l0[r_idx]; q1 <= l1[r_idx]; q2 <= l2[r_idx];
        rl <= r_list;
    end
    always @* case (rl)
        2'd0: r_q = q0;
        2'd1: r_q = q1;
        default: r_q = q2;
    endcase
endmodule
