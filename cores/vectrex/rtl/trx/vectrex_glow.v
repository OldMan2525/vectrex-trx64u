// Vectrex core, smooth vectors: bloom and halo. Written for TRX64U-MultiCore; runs on ui_clk beside vectrex_smooth.v, which feeds it and asks it.
//
// The glow comes from a picture of 8 x 8 pixel cells (106 x 135), a cell holding its pixels' sum / 16 (the band memories' intensities as 'out'
// reads them: 255 is a cell full of light at a quarter of full, a line through a cell about 190). The map is written while 'out' streams a band
// (row = band) and read ahead of it, so the rows below the band are the last frame's: a glow lags one frame below the beam, which the eye does
// not see at 50 Hz.
//   H   a map row is blurred across: bloom [1 2 1], halo [1 2 3 4 4 4 3 2 1]; into a ring of 16 rows (one block RAM).
//   V   a row of the ring blurred down the same way, bloom and halo scaled by the settings (Off, Low, High, Max) and added: the glow row, into a
//       ring of 4 rows (LUT RAM).
//   VL  for each output line, the two glow rows around it mixed by its distance to the cells' centres: the line's 106 values (two lines: LUT RAM).
//   out per pixel the line's two cells around it mixed by the distance (bilinear), one clock after its pair is asked for (gl0, gl1).
// Every stage waits for the one before (done counters) and for room in its ring; 'out' starts a line only when its VL line is done (vl_done).
`timescale 1ns / 1ps
module vectrex_glow #(
    parameter integer NC = 106,                 // cells a row
    parameter integer NR = 135,                 // rows (bands)
    parameter integer NL = 1080                 // lines
) (
    input  wire         clk,
    input  wire         start,                  // a frame starts: all counters to 0
    input  wire [3:0]   mode,                   // b1:0 bloom, b3:2 halo: 0 off, 1 low, 2 high, 3 max (stable for the frame)
    // the cells: 'out's pairs as they come out of the band memory
    input  wire         a_v,
    input  wire [7:0]   a_band,
    input  wire [2:0]   a_line,
    input  wire [8:0]   a_pair,
    input  wire [7:0]   a_q0,
    input  wire [7:0]   a_q1,
    // the lookup: pair l_pair of line l_line (one clock before 'out' issues it), the answer two clocks later (the clock after the issue)
    input  wire [10:0]  l_line,
    input  wire [8:0]   l_pair,
    output reg  [7:0]   gl0 = 8'd0,
    output reg  [7:0]   gl1 = 8'd0,
    input  wire [10:0]  o_done,                 // lines 'out' has read
    output reg  [10:0]  vl_done = 11'd0         // lines whose VL values are there
);
    // ------------------------------------------------------------------ the cells: sum a cell's 8 x 8 into the map
    reg         s1_v = 1'b0;
    reg  [6:0]  s1_c = 7'd0;
    reg  [10:0] s1_val = 11'd0, cs = 11'd0;
    reg  [2:0]  s1_line = 3'd0;
    reg  [7:0]  s1_band = 8'd0;
    wire [8:0]  ps = a_q0 + a_q1;
    always @(posedge clk) begin
        s1_v <= 1'b0;
        if (a_v) begin
            cs <= (a_pair[1:0] == 2'd0) ? {2'd0, ps} : cs + {2'd0, ps};
            if (a_pair[1:0] == 2'd3) begin
                s1_v <= 1'b1; s1_c <= a_pair[8:2]; s1_val <= cs + {2'd0, ps}; s1_line <= a_line; s1_band <= a_band;
            end
        end
    end
    (* ram_style = "distributed" *) reg [13:0] acc [0:127];
    integer ii;
    initial for (ii = 0; ii < 128; ii = ii + 1) acc[ii] = 14'd0;
    wire [13:0] acc_n = (s1_line == 3'd0 ? 14'd0 : acc[s1_c]) + {3'd0, s1_val};
    reg         aw_en = 1'b0;
    reg  [13:0] aw_addr = 14'd0;
    reg  [7:0]  aw_d = 8'd0;
    always @(posedge clk) begin
        aw_en <= 1'b0;
        if (s1_v) begin
            acc[s1_c] <= acc_n;
            if (s1_line == 3'd7) begin
                aw_en <= 1'b1;
                aw_addr <= {s1_band, 6'd0} + {1'b0, s1_band, 5'd0} + {3'd0, s1_band, 3'd0} + {5'd0, s1_band, 1'b0} + {7'd0, s1_c};   // band x 106 + cell
                aw_d <= acc_n[13:12] != 2'd0 ? 8'd255 : acc_n[11:4];
            end
        end
    end
    wire [13:0] h_ra;
    wire [7:0]  h_q;
    vectrex_sdpram #(.W(8), .A(14)) amap (.clk(clk), .we(aw_en), .wa(aw_addr), .wd(aw_d), .ra(h_ra), .q(h_q));

    // ------------------------------------------------------------------ H: a map row blurred across, into the ring
    reg  [7:0]  h_done = 8'd0, v_done = 8'd0;     // rows finished (their last value written)
    reg  [7:0]  h_next = 8'd0, v_next = 8'd0;     // rows started
    reg  [10:0] l_next = 11'd0;
    reg         h_act = 1'b0;
    reg  [7:0]  h_row = 8'd0;
    reg  [6:0]  h_i = 7'd0;                      // the column read (0 .. 109; past 105: zero)
    reg  [13:0] h_base = 14'd0;
    assign h_ra = h_base + {7'd0, h_i};
    reg         hp_v = 1'b0, hp_z = 1'b0, hp_last = 1'b0, hp_first = 1'b0;
    reg  [6:0]  hp_i = 7'd0;
    reg  [3:0]  hp_r = 4'd0;
    reg  [7:0]  w0 = 0, w1 = 0, w2 = 0, w3 = 0, w4 = 0, w5 = 0, w6 = 0, w7 = 0, w8 = 0;   // columns i - 8 .. i
    reg         h3_v = 1'b0, h3_last = 1'b0, h4_v = 1'b0, h4_last = 1'b0;
    reg  [6:0]  h3_c = 7'd0, h4_c = 7'd0;
    reg  [3:0]  h3_r = 4'd0, h4_r = 4'd0;
    reg  [8:0]  sa = 0, sb = 0, sc = 0;
    reg  [9:0]  sd = 0, hb3 = 0;
    always @(posedge clk) begin
        // issue
        hp_v <= 1'b0; hp_last <= 1'b0; hp_first <= 1'b0;
        if (!h_act) begin
            if (h_next < NR && h_next < v_done + 8'd12) begin
                h_act <= 1'b1; h_row <= h_next; h_i <= 7'd0; h_next <= h_next + 8'd1;
                h_base <= {h_next, 6'd0} + {1'b0, h_next, 5'd0} + {3'd0, h_next, 3'd0} + {5'd0, h_next, 1'b0};
            end
        end else begin
            hp_v <= 1'b1; hp_z <= h_i >= NC; hp_i <= h_i; hp_r <= h_row[3:0];
            hp_first <= h_i == 7'd0; hp_last <= h_i == NC + 3;
            h_i <= h_i + 7'd1;
            if (h_i == NC + 3) h_act <= 1'b0;
        end
        // the data: shift in
        h3_v <= 1'b0; h3_last <= 1'b0;
        if (hp_v) begin
            if (hp_first) begin {w0, w1, w2, w3, w4, w5, w6, w7} <= 64'd0; end
            else begin w0 <= w1; w1 <= w2; w2 <= w3; w3 <= w4; w4 <= w5; w5 <= w6; w6 <= w7; w7 <= w8; end
            w8 <= hp_z ? 8'd0 : h_q;
            if (hp_i >= 7'd4) begin h3_v <= 1'b1; h3_c <= hp_i - 7'd4; h3_r <= hp_r; h3_last <= hp_last; end
        end
        // the column's sums (w4 is the column)
        h4_v <= h3_v; h4_c <= h3_c; h4_r <= h3_r; h4_last <= h3_last;
        sa <= w0 + w8; sb <= w1 + w7; sc <= w2 + w6; sd <= w3 + w4 + w5;
        hb3 <= w3 + {w4, 1'b0} + w5;
        if (start) begin h_act <= 1'b0; h_next <= 8'd0; end
    end
    wire [12:0] hh4 = sa + {sb, 1'b0} + sc + {sc, 1'b0} + {sd, 2'b00};
    wire        hw_en = h4_v;
    wire [10:0] hw_a = {h4_r, h4_c};
    wire [17:0] hw_dd = {hb3[9:1], hh4[12:4]};
    always @(posedge clk) begin
        if (start) h_done <= 8'd0;
        else if (h4_v && h4_last) h_done <= h_done + 8'd1;
    end
    wire [10:0] v_ra;
    wire [17:0] v_q;
    vectrex_sdpram #(.W(18), .A(11)) hring (.clk(clk), .we(hw_en), .wa(hw_a), .wd(hw_dd), .ra(v_ra), .q(v_q));

    // ------------------------------------------------------------------ V: down the ring, the settings' mix: the glow row
    function [8:0] kb(input [1:0] m); kb = m == 2'd0 ? 9'd0 : m == 2'd1 ? 9'd64 : m == 2'd2 ? 9'd128 : 9'd192; endfunction
    function [9:0] kh(input [1:0] m); kh = m == 2'd0 ? 10'd0 : m == 2'd1 ? 10'd128 : m == 2'd2 ? 10'd256 : 10'd384; endfunction
    reg         v_act = 1'b0;
    reg  [7:0]  v_row = 8'd0;
    reg  [6:0]  v_c = 7'd0;
    reg  [3:0]  v_k = 4'd0;
    wire [8:0]  v_src = {1'b0, v_row} + {5'd0, v_k} - 9'd4;          // the ring row read (signed: 9 bits)
    assign v_ra = {v_src[3:0], v_c};
    wire [7:0]  vl_band = vl_done[10:3];
    reg         vp_v = 1'b0, vp_ok = 1'b0, vp_last = 1'b0, vp_end = 1'b0;
    reg  [3:0]  vp_k = 4'd0;
    reg  [6:0]  vp_c = 7'd0;
    reg  [1:0]  vp_r = 2'd0;
    always @(posedge clk) begin
        vp_v <= 1'b0; vp_last <= 1'b0; vp_end <= 1'b0;
        if (!v_act) begin
            if (v_next < NR && (h_done >= v_next + 8'd5 || h_done == NR) && v_next < vl_band + 8'd3) begin
                v_act <= 1'b1; v_row <= v_next; v_c <= 7'd0; v_k <= 4'd0; v_next <= v_next + 8'd1;
            end
        end else begin
            vp_v <= 1'b1; vp_k <= v_k; vp_c <= v_c; vp_r <= v_row[1:0];
            vp_ok <= !v_src[8] && v_src < NR;
            vp_last <= v_k == 4'd8; vp_end <= v_k == 4'd8 && v_c == NC - 1;
            v_k <= v_k + 4'd1;
            if (v_k == 4'd8) begin
                v_k <= 4'd0; v_c <= v_c + 7'd1;
                if (v_c == NC - 1) v_act <= 1'b0;
            end
        end
        if (start) begin v_act <= 1'b0; v_next <= 8'd0; end
    end
    // the data: weighted sums
    wire [8:0]  qb = vp_ok ? v_q[17:9] : 9'd0, qh = vp_ok ? v_q[8:0] : 9'd0;
    wire [2:0]  wh = (vp_k == 4'd0 || vp_k == 4'd8) ? 3'd1 : (vp_k == 4'd1 || vp_k == 4'd7) ? 3'd2 : (vp_k == 4'd2 || vp_k == 4'd6) ? 3'd3 : 3'd4;
    wire [1:0]  wb = vp_k == 4'd4 ? 2'd2 : (vp_k == 4'd3 || vp_k == 4'd5) ? 2'd1 : 2'd0;
    reg  [10:0] ab = 11'd0;
    reg  [13:0] ah = 14'd0;
    wire [10:0] ab_n = (vp_k == 4'd0 ? 11'd0 : ab) + qb * wb;
    wire [13:0] ah_n = (vp_k == 4'd0 ? 14'd0 : ah) + qh * wh;
    reg         f1_v = 1'b0, f1_end = 1'b0, f2_v = 1'b0, f2_end = 1'b0, f3_v = 1'b0, f3_end = 1'b0;
    reg  [6:0]  f1_c = 0, f2_c = 0, f3_c = 0;
    reg  [1:0]  f1_r = 0, f2_r = 0, f3_r = 0;
    reg  [7:0]  bn = 8'd0;
    reg  [22:0] hn_m = 23'd0;
    reg  [16:0] pb = 17'd0;
    reg  [17:0] ph = 18'd0;
    reg  [7:0]  gw = 8'd0;
    always @(posedge clk) begin
        if (vp_v) begin ab <= ab_n; ah <= ah_n; end
        f1_v <= vp_v && vp_last; f1_end <= vp_end; f1_c <= vp_c; f1_r <= vp_r;
        // f1: normalise: bloom / 8 (<= 255), halo / 36 (x 455 >> 14)
        f2_v <= f1_v; f2_end <= f1_end; f2_c <= f1_c; f2_r <= f1_r;
        bn <= ab[10:3]; hn_m <= ah * 9'd455;
        // f2: the settings' weights (/ 256)
        f3_v <= f2_v; f3_end <= f2_end; f3_c <= f2_c; f3_r <= f2_r;
        pb <= bn * kb(mode[1:0]);
        ph <= (hn_m[22:14] > 9'd255 ? 8'd255 : hn_m[21:14]) * kh(mode[3:2]);
    end
    wire [18:0] gsum = {2'd0, pb} + {1'b0, ph};
    wire [7:0]  g_new = gsum[18:16] != 3'd0 ? 8'd255 : gsum[15:8];
    (* ram_style = "distributed" *) reg [7:0] brow [0:511];
    initial for (ii = 0; ii < 512; ii = ii + 1) brow[ii] = 8'd0;
    always @(posedge clk) begin
        if (f3_v) brow[{f3_r, f3_c}] <= g_new;
        if (start) v_done <= 8'd0;
        else if (f3_v && f3_end) v_done <= v_done + 8'd1;
    end

    // ------------------------------------------------------------------ VL: a line's values, between the glow rows above and below it
    reg         l_act = 1'b0;
    reg  [10:0] l_L = 11'd0;
    reg  [6:0]  l_c = 7'd0;
    wire [7:0]  lb = l_next[10:3];
    wire [2:0]  lj = l_L[2:0];
    wire [7:0]  l_band = l_L[10:3];
    // lines 0 - 3 of a band: rows band - 1 and band, weight of band (2j + 9) / 16; lines 4 - 7: rows band and band + 1, weight (2j - 7) / 16
    wire [8:0]  ra = lj[2] ? {1'b0, l_band} : {1'b0, l_band} - 9'd1;
    wire [8:0]  rb = ra + 9'd1;
    wire [4:0]  lw = lj[2] ? {lj, 1'b0} - 5'd7 : {lj, 1'b0} + 5'd9;
    wire        ra_ok = !ra[8], rb_ok = rb < NR;
    reg         l1_v = 1'b0, l1_end = 1'b0;
    reg  [6:0]  l1_c = 7'd0;
    reg         l1_par = 1'b0;
    reg  [7:0]  l1_a = 8'd0, l1_b = 8'd0;
    reg  [4:0]  l1_w = 5'd0;
    always @(posedge clk) begin
        l1_v <= 1'b0; l1_end <= 1'b0;
        if (!l_act) begin
            if (l_next < NL && (v_done >= lb + 8'd2 || v_done == NR) && l_next < o_done + 11'd2) begin
                l_act <= 1'b1; l_L <= l_next; l_c <= 7'd0; l_next <= l_next + 11'd1;
            end
        end else begin
            l1_v <= 1'b1; l1_c <= l_c; l1_par <= l_L[0]; l1_w <= lw;
            l1_a <= ra_ok ? brow[{ra[1:0], l_c}] : 8'd0;
            l1_b <= rb_ok ? brow[{rb[1:0], l_c}] : 8'd0;
            l1_end <= l_c == NC - 1;
            l_c <= l_c + 7'd1;
            if (l_c == NC - 1) l_act <= 1'b0;
        end
        if (start) begin l_act <= 1'b0; l_next <= 11'd0; end
    end
    wire [12:0] lmix_w = l1_a * (5'd16 - l1_w) + l1_b * l1_w;
    reg  [7:0]  lmix = 8'd0;
    reg         l2_v = 1'b0, l2_end = 1'b0, l2_par = 1'b0;
    reg  [6:0]  l2_c = 7'd0;
    always @(posedge clk) begin
        l2_v <= l1_v; l2_end <= l1_end; l2_par <= l1_par; l2_c <= l1_c; lmix <= lmix_w[11:4];
    end
    (* ram_style = "distributed" *) reg [7:0] vle [0:127];   // {line & 1, cell / 2}: even cells
    (* ram_style = "distributed" *) reg [7:0] vlo [0:127];   // odd cells
    initial for (ii = 0; ii < 128; ii = ii + 1) begin vle[ii] = 8'd0; vlo[ii] = 8'd0; end
    always @(posedge clk) begin
        if (l2_v) begin
            if (l2_c[0]) vlo[{l2_par, l2_c[6:1]}] <= lmix;
            else         vle[{l2_par, l2_c[6:1]}] <= lmix;
        end
        if (start) vl_done <= 11'd0;
        else if (l2_v && l2_end) vl_done <= vl_done + 11'd1;
    end

    // ------------------------------------------------------------------ the lookup: the pair's two pixels between the cells around them
    wire [6:0]  lc = l_pair[8:2];
    wire [7:0]  li = l_pair[1] ? {1'b0, lc} : {1'b0, lc} - 8'd1;     // the left cell (-1 at the left edge)
    wire        lpar = l_line[0];
    wire [7:0]  ve_l = vle[{lpar, li[6:1]}], vo_l = vlo[{lpar, li[6:1]}];
    wire [7:0]  ve_r = vle[{lpar, li[6:1] + 6'd1}];
    wire [7:0]  cl = li[7] ? 8'd0 : li[0] ? vo_l : ve_l;
    wire [7:0]  cr = li[7] ? vle[{lpar, 6'd0}] : li[0] ? ve_r : vo_l;
    // weight of the right cell for pixel 2 x pair + p: k = 2 (pair & 3) + p; k < 4: 2k + 9, else 2k - 7 (sixteenths)
    wire [4:0]  lw0 = l_pair[1] ? {l_pair[0], 2'b00} - 5'd7 + 5'd8 : {l_pair[0], 2'b00} + 5'd9;
    wire [4:0]  lw1 = lw0 + 5'd2;
    reg  [7:0]  cl_r = 8'd0, cr_r = 8'd0;
    reg  [4:0]  lw0_r = 5'd0, lw1_r = 5'd0;
    wire [12:0] g0m = cl_r * (5'd16 - lw0_r) + cr_r * lw0_r;
    wire [12:0] g1m = cl_r * (5'd16 - lw1_r) + cr_r * lw1_r;
    always @(posedge clk) begin
        cl_r <= cl; cr_r <= cr; lw0_r <= lw0; lw1_r <= lw1;
        gl0 <= mode == 4'd0 ? 8'd0 : g0m[11:4];
        gl1 <= mode == 4'd0 ? 8'd0 : g1m[11:4];
    end
endmodule
