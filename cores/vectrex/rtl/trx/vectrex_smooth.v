// Vectrex core, smooth vectors: the stroke lists (vectrex_strokes.v) drawn anti-aliased into the 848 x 1080 picture, with the overlay, into the DDR2.
// Written for TRX64U-MultiCore. Everything here runs on ui_clk (the DDR2's 75 MHz), so the picture's writes and the overlay's reads need no crossing.
//
// A frame starts when the recorder turns its lists (frame_tgl, 50 Hz) and the last frame is done; it draws 'cur' at full intensity and 'prev'
// at the persistence weight (0, 1/4, 1/2, 3/4: the Phosphor decay setting), into buffer latest + 1 of four (fb_base + n x fb_stride, RGB565,
// 848 x 1080, 1696 bytes a row), then reports it (latest, seq, done_tgl). The picture is made in 135 bands of 8 lines, two band memories
// (848 x 8 intensities each, 2 lanes of 4K x 8: even and odd columns) taking turns:
//   raster  band k: every stroke of both lists whose rows (+- 2.5 pixels) meet the band is drawn into it. A line steps along its longer axis,
//           one pixel a step on that axis and four across it, each pixel max(old, I x profile(distance)) with the distance measured across the
//           line (the step distance x cos of its angle): a Gaussian beam of sigma 0.6 pixel. A dot (a stroke of length 0) is a spot of up to
//           7 x 7 pixels, brighter and wider the longer the beam stood (as on the tube). Slopes come from an iterative divider (minor << 16 / major), and for lines flatter than 45 degrees the
//           band's first and last column from a second one (major << 8 / minor).
//   out     band k - 1: two pixels a clock: intensity -> gamma -> the compositor's palette entry of the overlay index (base + gain x G / 256, as
//           vectrex_comp.v), the band memory cleared behind the read; 8 pixels a 128-bit word into a FIFO of 128 words, a line started only with
//           room for all 106 of its words. The overlay's line (848 indices, 53 words at ov_base + line x 1024) is read from the DDR2 ahead.
// The DDR2: overlay reads go before frame writes; reads come back in order with e_rd_valid on c_rd_data.
// Bloom and halo (vectrex_glow.v): a glow from a map of 8 x 8 pixel cells, added to each pixel's intensity before the gamma in 'out'.
`timescale 1ns / 1ps
module vectrex_smooth #(
    parameter integer FW = 848,
    parameter integer FH = 1080,
    parameter integer NB = 135,                 // bands of 8 lines
    parameter [31:0] OV_BASE = 32'h01200000     // the overlay's full-size index plane, 1024 bytes a line (the app's window + 0x200000)
) (
    input  wire         clk,                    // ui_clk
    input  wire         rst,
    input  wire         enable,                 // smooth vectors on (async: synchronised here)
    input  wire [1:0]   persist,
    input  wire         ov_on,
    input  wire [3:0]   glow,                   // b1:0 bloom, b3:2 halo: 0 off, 1 low, 2 high, 3 max
    input  wire [31:0]  fb_base,                // quasi static (the app writes them before it turns smooth on)
    input  wire [31:0]  fb_stride,
    // the recorder (sys_clk: a toggle and data that is stable while it is new)
    input  wire         frame_tgl,
    input  wire [1:0]   cur_list,
    input  wire [1:0]   prev_list,
    input  wire [10:0]  cur_n,
    input  wire [10:0]  prev_n,
    output reg  [1:0]   r_list = 2'd0,
    output reg  [9:0]   r_idx = 10'd0,
    input  wire [71:0]  r_q,
    // the palette's load port (sys_clk; the same bytes vectrex_comp.v gets)
    input  wire         pal_clk,
    input  wire         pal_we,
    input  wire [9:0]   pal_wa,
    input  wire [7:0]   pal_wd,
    // the frames
    output reg  [7:0]   latest = 8'h00,          // b7 valid, b1:0 the buffer
    output reg  [7:0]   seq = 8'h00,
    output reg          done_tgl = 1'b0,
    output reg  [15:0]  render_t = 16'd0,       // the last frame's time in units of 1024 ui_clk (13.7 us)
    // the DDR2 port
    output reg  [26:0]  e_addr = 27'd0,
    output reg  [2:0]   e_cmd = 3'b000,
    output reg          e_en = 1'b0,
    input  wire         e_rdy,
    output reg  [127:0] e_wdf_data = 128'd0,
    output wire [15:0]  e_wdf_mask,
    output wire         e_wdf_wren,
    input  wire         e_rd_valid,
    input  wire [127:0] c_rd_data
);

    // ------------------------------------------------------------------ tables
    function [8:0] gam(input [7:0] i);
        case (i)
            8'd0: gam = 9'd0; 8'd1: gam = 9'd3; 8'd2: gam = 9'd5; 8'd3: gam = 9'd7; 8'd4: gam = 9'd9; 8'd5: gam = 9'd11; 8'd6: gam = 9'd13; 8'd7: gam = 9'd14;
            8'd8: gam = 9'd16; 8'd9: gam = 9'd18; 8'd10: gam = 9'd19; 8'd11: gam = 9'd21; 8'd12: gam = 9'd22; 8'd13: gam = 9'd24; 8'd14: gam = 9'd25; 8'd15: gam = 9'd27;
            8'd16: gam = 9'd28; 8'd17: gam = 9'd29; 8'd18: gam = 9'd31; 8'd19: gam = 9'd32; 8'd20: gam = 9'd33; 8'd21: gam = 9'd35; 8'd22: gam = 9'd36; 8'd23: gam = 9'd37;
            8'd24: gam = 9'd39; 8'd25: gam = 9'd40; 8'd26: gam = 9'd41; 8'd27: gam = 9'd42; 8'd28: gam = 9'd44; 8'd29: gam = 9'd45; 8'd30: gam = 9'd46; 8'd31: gam = 9'd47;
            8'd32: gam = 9'd49; 8'd33: gam = 9'd50; 8'd34: gam = 9'd51; 8'd35: gam = 9'd52; 8'd36: gam = 9'd53; 8'd37: gam = 9'd55; 8'd38: gam = 9'd56; 8'd39: gam = 9'd57;
            8'd40: gam = 9'd58; 8'd41: gam = 9'd59; 8'd42: gam = 9'd60; 8'd43: gam = 9'd62; 8'd44: gam = 9'd63; 8'd45: gam = 9'd64; 8'd46: gam = 9'd65; 8'd47: gam = 9'd66;
            8'd48: gam = 9'd67; 8'd49: gam = 9'd68; 8'd50: gam = 9'd70; 8'd51: gam = 9'd71; 8'd52: gam = 9'd72; 8'd53: gam = 9'd73; 8'd54: gam = 9'd74; 8'd55: gam = 9'd75;
            8'd56: gam = 9'd76; 8'd57: gam = 9'd77; 8'd58: gam = 9'd78; 8'd59: gam = 9'd79; 8'd60: gam = 9'd80; 8'd61: gam = 9'd82; 8'd62: gam = 9'd83; 8'd63: gam = 9'd84;
            8'd64: gam = 9'd85; 8'd65: gam = 9'd86; 8'd66: gam = 9'd87; 8'd67: gam = 9'd88; 8'd68: gam = 9'd89; 8'd69: gam = 9'd90; 8'd70: gam = 9'd91; 8'd71: gam = 9'd92;
            8'd72: gam = 9'd93; 8'd73: gam = 9'd94; 8'd74: gam = 9'd95; 8'd75: gam = 9'd96; 8'd76: gam = 9'd97; 8'd77: gam = 9'd98; 8'd78: gam = 9'd99; 8'd79: gam = 9'd100;
            8'd80: gam = 9'd101; 8'd81: gam = 9'd102; 8'd82: gam = 9'd103; 8'd83: gam = 9'd104; 8'd84: gam = 9'd105; 8'd85: gam = 9'd106; 8'd86: gam = 9'd107; 8'd87: gam = 9'd108;
            8'd88: gam = 9'd109; 8'd89: gam = 9'd110; 8'd90: gam = 9'd111; 8'd91: gam = 9'd112; 8'd92: gam = 9'd113; 8'd93: gam = 9'd114; 8'd94: gam = 9'd115; 8'd95: gam = 9'd116;
            8'd96: gam = 9'd117; 8'd97: gam = 9'd118; 8'd98: gam = 9'd119; 8'd99: gam = 9'd120; 8'd100: gam = 9'd121; 8'd101: gam = 9'd122; 8'd102: gam = 9'd123; 8'd103: gam = 9'd124;
            8'd104: gam = 9'd125; 8'd105: gam = 9'd126; 8'd106: gam = 9'd127; 8'd107: gam = 9'd128; 8'd108: gam = 9'd129; 8'd109: gam = 9'd130; 8'd110: gam = 9'd131; 8'd111: gam = 9'd132;
            8'd112: gam = 9'd133; 8'd113: gam = 9'd133; 8'd114: gam = 9'd134; 8'd115: gam = 9'd135; 8'd116: gam = 9'd136; 8'd117: gam = 9'd137; 8'd118: gam = 9'd138; 8'd119: gam = 9'd139;
            8'd120: gam = 9'd140; 8'd121: gam = 9'd141; 8'd122: gam = 9'd142; 8'd123: gam = 9'd143; 8'd124: gam = 9'd144; 8'd125: gam = 9'd145; 8'd126: gam = 9'd146; 8'd127: gam = 9'd147;
            8'd128: gam = 9'd147; 8'd129: gam = 9'd148; 8'd130: gam = 9'd149; 8'd131: gam = 9'd150; 8'd132: gam = 9'd151; 8'd133: gam = 9'd152; 8'd134: gam = 9'd153; 8'd135: gam = 9'd154;
            8'd136: gam = 9'd155; 8'd137: gam = 9'd156; 8'd138: gam = 9'd157; 8'd139: gam = 9'd158; 8'd140: gam = 9'd158; 8'd141: gam = 9'd159; 8'd142: gam = 9'd160; 8'd143: gam = 9'd161;
            8'd144: gam = 9'd162; 8'd145: gam = 9'd163; 8'd146: gam = 9'd164; 8'd147: gam = 9'd165; 8'd148: gam = 9'd166; 8'd149: gam = 9'd167; 8'd150: gam = 9'd167; 8'd151: gam = 9'd168;
            8'd152: gam = 9'd169; 8'd153: gam = 9'd170; 8'd154: gam = 9'd171; 8'd155: gam = 9'd172; 8'd156: gam = 9'd173; 8'd157: gam = 9'd174; 8'd158: gam = 9'd175; 8'd159: gam = 9'd175;
            8'd160: gam = 9'd176; 8'd161: gam = 9'd177; 8'd162: gam = 9'd178; 8'd163: gam = 9'd179; 8'd164: gam = 9'd180; 8'd165: gam = 9'd181; 8'd166: gam = 9'd182; 8'd167: gam = 9'd182;
            8'd168: gam = 9'd183; 8'd169: gam = 9'd184; 8'd170: gam = 9'd185; 8'd171: gam = 9'd186; 8'd172: gam = 9'd187; 8'd173: gam = 9'd188; 8'd174: gam = 9'd189; 8'd175: gam = 9'd189;
            8'd176: gam = 9'd190; 8'd177: gam = 9'd191; 8'd178: gam = 9'd192; 8'd179: gam = 9'd193; 8'd180: gam = 9'd194; 8'd181: gam = 9'd195; 8'd182: gam = 9'd195; 8'd183: gam = 9'd196;
            8'd184: gam = 9'd197; 8'd185: gam = 9'd198; 8'd186: gam = 9'd199; 8'd187: gam = 9'd200; 8'd188: gam = 9'd201; 8'd189: gam = 9'd201; 8'd190: gam = 9'd202; 8'd191: gam = 9'd203;
            8'd192: gam = 9'd204; 8'd193: gam = 9'd205; 8'd194: gam = 9'd206; 8'd195: gam = 9'd207; 8'd196: gam = 9'd207; 8'd197: gam = 9'd208; 8'd198: gam = 9'd209; 8'd199: gam = 9'd210;
            8'd200: gam = 9'd211; 8'd201: gam = 9'd212; 8'd202: gam = 9'd212; 8'd203: gam = 9'd213; 8'd204: gam = 9'd214; 8'd205: gam = 9'd215; 8'd206: gam = 9'd216; 8'd207: gam = 9'd217;
            8'd208: gam = 9'd217; 8'd209: gam = 9'd218; 8'd210: gam = 9'd219; 8'd211: gam = 9'd220; 8'd212: gam = 9'd221; 8'd213: gam = 9'd222; 8'd214: gam = 9'd223; 8'd215: gam = 9'd223;
            8'd216: gam = 9'd224; 8'd217: gam = 9'd225; 8'd218: gam = 9'd226; 8'd219: gam = 9'd227; 8'd220: gam = 9'd227; 8'd221: gam = 9'd228; 8'd222: gam = 9'd229; 8'd223: gam = 9'd230;
            8'd224: gam = 9'd231; 8'd225: gam = 9'd232; 8'd226: gam = 9'd232; 8'd227: gam = 9'd233; 8'd228: gam = 9'd234; 8'd229: gam = 9'd235; 8'd230: gam = 9'd236; 8'd231: gam = 9'd237;
            8'd232: gam = 9'd237; 8'd233: gam = 9'd238; 8'd234: gam = 9'd239; 8'd235: gam = 9'd240; 8'd236: gam = 9'd241; 8'd237: gam = 9'd241; 8'd238: gam = 9'd242; 8'd239: gam = 9'd243;
            8'd240: gam = 9'd244; 8'd241: gam = 9'd245; 8'd242: gam = 9'd246; 8'd243: gam = 9'd246; 8'd244: gam = 9'd247; 8'd245: gam = 9'd248; 8'd246: gam = 9'd249; 8'd247: gam = 9'd250;
            8'd248: gam = 9'd250; 8'd249: gam = 9'd251; 8'd250: gam = 9'd252; 8'd251: gam = 9'd253; 8'd252: gam = 9'd254; 8'd253: gam = 9'd254; 8'd254: gam = 9'd255; 8'd255: gam = 9'd256;
            default: gam = 9'd0;
        endcase
    endfunction
    function [7:0] prof(input [4:0] q);   // the beam's profile: 255 exp(-(q/8)^2 / (2 x 0.6^2)), q = distance in 1/8 pixel
        case (q)
            5'd0: prof = 8'd255; 5'd1: prof = 8'd250; 5'd2: prof = 8'd234; 5'd3: prof = 8'd210; 5'd4: prof = 8'd180; 5'd5: prof = 8'd148; 5'd6: prof = 8'd117; 5'd7: prof = 8'd88; 5'd8: prof = 8'd64; 5'd9: prof = 8'd44; 5'd10: prof = 8'd29; 5'd11: prof = 8'd18; 5'd12: prof = 8'd11; 5'd13: prof = 8'd7; 5'd14: prof = 8'd4; 5'd15: prof = 8'd2; 5'd16: prof = 8'd1; 5'd17: prof = 8'd0; 5'd18: prof = 8'd0; 5'd19: prof = 8'd0; 5'd20: prof = 8'd0; 5'd21: prof = 8'd0; 5'd22: prof = 8'd0; 5'd23: prof = 8'd0;
            default: prof = 8'd0;
        endcase
    endfunction
    function [8:0] cosf(input [5:0] i);   // 256 / sqrt(1 + s^2), s = (i + 0.5) / 64
        case (i)
            6'd0: cosf = 9'd256; 6'd1: cosf = 9'd256; 6'd2: cosf = 9'd256; 6'd3: cosf = 9'd256; 6'd4: cosf = 9'd255; 6'd5: cosf = 9'd255; 6'd6: cosf = 9'd255; 6'd7: cosf = 9'd254; 6'd8: cosf = 9'd254; 6'd9: cosf = 9'd253; 6'd10: cosf = 9'd253; 6'd11: cosf = 9'd252; 6'd12: cosf = 9'd251; 6'd13: cosf = 9'd250; 6'd14: cosf = 9'd250; 6'd15: cosf = 9'd249;
            6'd16: cosf = 9'd248; 6'd17: cosf = 9'd247; 6'd18: cosf = 9'd246; 6'd19: cosf = 9'd245; 6'd20: cosf = 9'd244; 6'd21: cosf = 9'd243; 6'd22: cosf = 9'd242; 6'd23: cosf = 9'd240; 6'd24: cosf = 9'd239; 6'd25: cosf = 9'd238; 6'd26: cosf = 9'd237; 6'd27: cosf = 9'd235; 6'd28: cosf = 9'd234; 6'd29: cosf = 9'd232; 6'd30: cosf = 9'd231; 6'd31: cosf = 9'd230;
            6'd32: cosf = 9'd228; 6'd33: cosf = 9'd227; 6'd34: cosf = 9'd225; 6'd35: cosf = 9'd224; 6'd36: cosf = 9'd222; 6'd37: cosf = 9'd221; 6'd38: cosf = 9'd219; 6'd39: cosf = 9'd218; 6'd40: cosf = 9'd216; 6'd41: cosf = 9'd215; 6'd42: cosf = 9'd213; 6'd43: cosf = 9'd212; 6'd44: cosf = 9'd210; 6'd45: cosf = 9'd209; 6'd46: cosf = 9'd207; 6'd47: cosf = 9'd206;
            6'd48: cosf = 9'd204; 6'd49: cosf = 9'd202; 6'd50: cosf = 9'd201; 6'd51: cosf = 9'd199; 6'd52: cosf = 9'd198; 6'd53: cosf = 9'd196; 6'd54: cosf = 9'd195; 6'd55: cosf = 9'd193; 6'd56: cosf = 9'd192; 6'd57: cosf = 9'd190; 6'd58: cosf = 9'd189; 6'd59: cosf = 9'd187; 6'd60: cosf = 9'd186; 6'd61: cosf = 9'd185; 6'd62: cosf = 9'd183; 6'd63: cosf = 9'd182;
            default: cosf = 9'd182;
        endcase
    endfunction
    assign e_wdf_mask = 16'h0000;
    assign e_wdf_wren = e_en && e_cmd == 3'b000;

    // ------------------------------------------------------------------ settings in, frames from the recorder
    (* ASYNC_REG = "TRUE" *) reg [1:0] en_s = 2'b00, ov_s = 2'b00;
    (* ASYNC_REG = "TRUE" *) reg [3:0] ps_s = 4'h0;
    (* ASYNC_REG = "TRUE" *) reg [7:0] gm_s = 8'h00;
    (* ASYNC_REG = "TRUE" *) reg [2:0] ft_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [31:0] fbb_s1 = 32'd0, fbb_s2 = 32'd0, fbs_s1 = 32'd0, fbs_s2 = 32'd0;
    always @(posedge clk) begin
        gm_s <= {gm_s[3:0], glow};
        en_s <= {en_s[0], enable}; ov_s <= {ov_s[0], ov_on}; ps_s <= {ps_s[1:0], persist};
        ft_s <= {ft_s[1:0], frame_tgl};
        fbb_s1 <= fb_base; fbb_s2 <= fbb_s1; fbs_s1 <= fb_stride; fbs_s2 <= fbs_s1;
    end
    wire on = en_s[1];
    reg  ft_seen = 1'b0;

    // ------------------------------------------------------------------ the frame: bands step by step
    reg         run = 1'b0;
    reg  [1:0]  lc = 2'd0, lp = 2'd0;
    reg  [10:0] nc = 11'd0, np = 11'd0;
    reg  [1:0]  pw = 2'd0;                       // prev's weight in quarters (0: not drawn)
    reg         ovf = 1'b0;                      // overlay on for this frame
    reg  [3:0]  glm = 4'd0;                      // the glow for this frame
    reg         g_start = 1'b0;
    reg  [1:0]  fbuf = 2'd0;
    reg  [7:0]  step = 8'd0;                     // raster band 'step', out band 'step - 1'
    reg         r_go = 1'b0, o_go = 1'b0;        // one-clock starts
    wire        r_busy, o_busy, flushed;
    wire        d_idle, pp_idle;
    reg  [25:0] tcount = 26'd0;
    reg  [26:0] fb_units = 27'd0;                // the buffer's address in 16-bit units
    always @(posedge clk) begin
        r_go <= 1'b0; o_go <= 1'b0; g_start <= 1'b0;
        if (run) tcount <= tcount + 26'd1;
        if (rst) begin
            run <= 1'b0; ft_seen <= ft_s[2];
        end else if (!run) begin
            if (ft_s[2] != ft_seen) begin
                ft_seen <= ft_s[2];
                if (on) begin
                    run <= 1'b1; step <= 8'd0; tcount <= 26'd0;
                    lc <= cur_list; lp <= prev_list; nc <= cur_n;
                    pw <= ps_s[3:2] == 2'd0 ? 2'd0 : ps_s[3:2];
                    np <= ps_s[3:2] == 2'd0 ? 11'd0 : prev_n;
                    ovf <= ov_s[1];
                    glm <= gm_s[7:4]; g_start <= 1'b1;
                    fbuf <= latest[7] ? latest[1:0] + 2'd1 : 2'd0;
                end
            end
        end else if (!r_busy && !o_busy && !r_go && !o_go) begin
            if (step == NB + 1) begin
              if (flushed) begin
                run <= 1'b0;
                latest <= {6'b100000, fbuf};
                seq <= seq + 8'd1;
                done_tgl <= ~done_tgl;
                render_t <= tcount[25:10];
              end
            end else begin
                if (step < NB) r_go <= 1'b1;
                if (step > 0)  o_go <= 1'b1;
                step <= step + 8'd1;
            end
        end
        fb_units <= fbb_s2[27:1] + (fbuf == 2'd0 ? 27'd0 : fbuf == 2'd1 ? fbs_s2[27:1] : fbuf == 2'd2 ? {fbs_s2[26:1], 1'b0} : {fbs_s2[26:1], 1'b0} + fbs_s2[27:1]);
    end
    // r_go starts band 'step - 1' (step has moved on by then), o_go band 'step - 2'
    wire [7:0] rband = step - 8'd1;
    wire [7:0] oband = step - 8'd2;

    // ------------------------------------------------------------------ the band memories: [bank][lane] 4K x 8, address {row 3, column / 2}
    // each a simple dual-port block RAM (vectrex_sdpram.v: Vivado's template, so it is not built of LUTs). Bank = band & 1.
    wire        rbank = rband[0];
    // raster side signals (from the pixel pipeline below)
    wire        px_rd;   wire [11:0] px_ra;  wire px_lane;
    wire        px_wr;   wire [11:0] px_wa;  wire px_wlane; wire [7:0] px_wd;
    // out side
    wire [11:0] o_ra;    wire o_clr;  wire [11:0] o_ca;
    wire [7:0]  q0e, q0o, q1e, q1o;
    // the bank being rastered: read and max-write by the pixel pipeline; the other: read and cleared by 'out'
    wire        r0 = rbank == 1'b0, r1 = rbank == 1'b1;
    vectrex_sdpram #(.W(8), .A(12)) bm0e (.clk(clk), .ra(r0 ? px_ra : o_ra), .q(q0e),
        .we(r0 ? px_wr && !px_wlane : o_clr), .wa(r0 ? px_wa : o_ca), .wd(r0 ? px_wd : 8'd0));
    vectrex_sdpram #(.W(8), .A(12)) bm0o (.clk(clk), .ra(r0 ? px_ra : o_ra), .q(q0o),
        .we(r0 ? px_wr &&  px_wlane : o_clr), .wa(r0 ? px_wa : o_ca), .wd(r0 ? px_wd : 8'd0));
    vectrex_sdpram #(.W(8), .A(12)) bm1e (.clk(clk), .ra(r1 ? px_ra : o_ra), .q(q1e),
        .we(r1 ? px_wr && !px_wlane : o_clr), .wa(r1 ? px_wa : o_ca), .wd(r1 ? px_wd : 8'd0));
    vectrex_sdpram #(.W(8), .A(12)) bm1o (.clk(clk), .ra(r1 ? px_ra : o_ra), .q(q1o),
        .we(r1 ? px_wr &&  px_wlane : o_clr), .wa(r1 ? px_wa : o_ca), .wd(r1 ? px_wd : 8'd0));

    // ------------------------------------------------------------------ raster 1: scan both lists for the strokes that meet the band
    reg         r_act = 1'b0;                    // the band is being rastered
    reg  [10:0] T8 = 11'd0;                      // the band's first row
    reg         sl = 1'b0;                       // 0 cur, 1 prev
    reg  [10:0] si = 11'd0;
    reg         s_end = 1'b0;
    reg  [1:0]  rv = 2'b00;                      // reads in flight (the lists answer in 2 clocks)
    reg  [1:0]  rvl = 2'b00;                     // their list flags
    // the FIFO of strokes to draw: {prev flag, record}
    reg  [72:0] sf [0:15];
    reg  [4:0]  sf_w = 5'd0, sf_r = 5'd0;
    wire [4:0]  sf_cnt = sf_w - sf_r;
    wire        sf_empty = sf_cnt == 5'd0;
    reg         sf_pop = 1'b0;
    // band rows in 1/8 pixel with the margin (2.5 pixels)
    wire [15:0] band_lo = {T8, 3'b000} > 16'd20 ? {T8, 3'b000} - 16'd20 : 16'd0;
    wire [15:0] band_hi = {T8, 3'b000} + 16'd63 + 16'd20;
    wire [13:0] ry0 = r_q[27:14], ry1 = r_q[55:42];
    wire [13:0] rymin = ry0 < ry1 ? ry0 : ry1, rymax = ry0 < ry1 ? ry1 : ry0;
    wire        meets = {2'b00, rymax} >= band_lo && {2'b00, rymin} <= band_hi;
    wire [10:0] lim = sl ? np : nc;
    always @(posedge clk) begin
        rv <= {rv[0], 1'b0}; rvl <= {rvl[0], sl};
        if (sf_pop) sf_r <= sf_r + 5'd1;
        if (r_go) begin
            r_act <= 1'b1; T8 <= {rband, 3'b000}; sl <= 1'b0; si <= 11'd0; s_end <= 1'b0;
        end else if (r_act && !s_end && sf_cnt < 5'd12) begin
            if (si < lim) begin
                r_list <= sl ? lp : lc; r_idx <= si[9:0];
                rv[0] <= 1'b1; rvl[0] <= sl;
                si <= si + 11'd1;
            end else if (!sl) begin
                sl <= 1'b1; si <= 11'd0;
            end else s_end <= 1'b1;
        end
        if (rv[1] && meets) begin sf[sf_w[3:0]] <= {rvl[1], r_q}; sf_w <= sf_w + 5'd1; end
        if (r_act && s_end && rv == 2'b00 && sf_empty && d_idle && pp_idle) r_act <= 1'b0;
    end
    assign r_busy = r_act || r_go;

    // ------------------------------------------------------------------ raster 2: draw a stroke
    // the divider: quotient = num / den, 32 steps, restoring
    reg         dv_go = 1'b0, dv_busy = 1'b0;
    reg  [31:0] dv_num = 32'd0, dv_q = 32'd0;
    reg  [15:0] dv_den = 16'd0;
    reg  [31:0] dv_ni = 32'd0;                   // the operands the stroke engine hands over with dv_go
    reg  [15:0] dv_di = 16'd0;
    reg  [16:0] dv_r = 17'd0;
    reg  [5:0]  dv_k = 6'd0;
    wire [16:0] dv_t = {dv_r[15:0], dv_num[31]} - {1'b0, dv_den};
    always @(posedge clk) begin
        if (dv_go) begin dv_busy <= 1'b1; dv_r <= 17'd0; dv_k <= 6'd0; dv_q <= 32'd0; dv_num <= dv_ni; dv_den <= dv_di; end
        else if (dv_busy) begin
            if (!dv_t[16]) begin dv_r <= dv_t; dv_q <= {dv_q[30:0], 1'b1}; end
            else begin dv_r <= {dv_r[15:0], dv_num[31]}; dv_q <= {dv_q[30:0], 1'b0}; end
            dv_num <= {dv_num[30:0], 1'b0};
            dv_k <= dv_k + 6'd1;
            if (dv_k == 6'd31) dv_busy <= 1'b0;
        end
    end

    // The stroke engine runs at 75 MHz (13.3 ns): every heavy step has a clock of its own (the first build had 32 logic levels from the stroke to
    // the pixel). D_SET0 latches the stroke's sizes, D_RNG / D_RNGB the band's column range (multiply, then compare), D_RNG3 / D_RNG4 the start
    // (multiply, then add); a pixel leaves the state machine as a candidate and becomes a value in six stages (see 'the pixel pipeline').
    localparam D_IDLE = 0, D_SET = 1, D_DIV1 = 2, D_DIV2 = 3, D_RNG = 4, D_RNG2 = 5, D_STEP = 6, D_DOT = 7,
               D_SET0 = 8, D_RNGB = 9, D_RNG3 = 10, D_RNG4 = 11;
    reg  [3:0]  ds = D_IDLE;
    assign      d_idle = ds == D_IDLE && sf_empty && !sf_pop;
    reg  [72:0] sr = 73'd0;                      // the stroke
    wire [13:0] sx0 = sr[13:0], sy0 = sr[27:14], sx1 = sr[41:28], sy1 = sr[55:42];
    wire [6:0]  sz = sr[62:56];
    wire [8:0]  sn = sr[71:63];
    wire        sprev = sr[72];
    reg         ym = 1'b0;                       // the line is steep: rows are its major axis
    reg  [13:0] a0 = 14'd0, a1 = 14'd0;          // major axis, a0 <= a1 (1/8 pixel)
    reg  signed [15:0] m0 = 16'sd0, dm = 16'sd0; // minor axis at a0, and its change to a1
    reg  [13:0] da = 14'd0;
    reg  [7:0]  inten = 8'd0;
    reg  [16:0] sabs = 17'd0;                    // |slope| << 16 (<= 65536)
    reg  signed [18:0] slope = 19'sd0;
    reg  [8:0]  cfac = 9'd256;
    reg  [21:0] inv = 22'd0;                     // |da / dm| << 8 (flat lines)
    reg  signed [11:0] i_first = 12'sd0, i_last = 12'sd0, i_cur = 12'sd0;   // the major axis in pixels
    reg  signed [39:0] mfx = 40'sd0;             // the minor axis at the pixel's centre, 1/8 pixel << 16
    reg  [1:0]  kk = 2'd0;
    reg  [2:0]  dr = 3'd0, dc = 3'd0;            // the dot's 7 x 7
    reg  [13:0] adx_r = 14'd0, ady_r = 14'd0;    // D_SET0
    reg  [9:0]  iw_r = 10'd0;
    reg  signed [40:0] cl_r = 41'sd0, ch_r = 41'sd0;   // D_RNG
    reg  signed [15:0] st_r = 16'sd0;            // D_RNG3: the first pixel's centre from a0
    reg  signed [34:0] sp_r = 35'sd0;            // D_RNG4: x slope
    // intensity from Z (24..127 -> 0..255), the prev list's weight
    wire [6:0]  zz = sz > 7'd24 ? sz - 7'd24 : 7'd0;
    wire [9:0]  i_z = {zz, 1'b0} + {2'b00, zz, 1'b0} / 4 + zz;              // x 2.5 (103 -> 255 at the top)
    wire [7:0]  i_l = i_z > 10'd255 ? 8'd255 : i_z[7:0];
    wire [9:0]  i_w = !sprev ? {2'b00, i_l} : pw == 2'd1 ? {4'd0, i_l[7:2]} : pw == 2'd2 ? {3'd0, i_l[7:1]} : {3'd0, i_l[7:1]} + {4'd0, i_l[7:2]};
    // the lines' geometry
    wire [13:0] adx = sx1 > sx0 ? sx1 - sx0 : sx0 - sx1;
    wire [13:0] ady = sy1 > sy0 ? sy1 - sy0 : sy0 - sy1;
    wire signed [15:0] ylo = $signed({5'd0, T8, 3'b000}) - 16'sd20;
    wire signed [15:0] yhi = $signed({5'd0, T8, 3'b000}) + 16'sd83;
    // the flat line's columns in the band: a0 + (Y - m0) x inv >> 8, for both band edges
    wire signed [16:0] dyl = (dm[15] ? $signed({m0[15], m0}) - $signed({yhi[15], yhi}) : $signed({ylo[15], ylo}) - $signed({m0[15], m0}));
    wire signed [16:0] dyh = (dm[15] ? $signed({m0[15], m0}) - $signed({ylo[15], ylo}) : $signed({yhi[15], yhi}) - $signed({m0[15], m0}));
    wire signed [40:0] cl_w = dyl * $signed({1'b0, inv});
    wire signed [40:0] ch_w = dyh * $signed({1'b0, inv});
    wire signed [24:0] al = $signed({11'd0, a0}) + (cl_r >>> 8);
    wire signed [24:0] ah = $signed({11'd0, a0}) + (ch_r >>> 8);
    // the dot's pixel (row, column)
    wire signed [12:0] drow = $signed({1'b0, sy0[13:3]}) + $signed({10'd0, dr}) - 13'sd3;
    wire signed [12:0] dcol = $signed({1'b0, sx0[13:3]}) + $signed({10'd0, dc}) - 13'sd3;
    // the candidate pixel, to the pipeline
    reg         c_v = 1'b0, c_dot = 1'b0, c_ym = 1'b0;
    reg  [7:0]  c_int = 8'd0;
    reg  [8:0]  c_cfac = 9'd256, c_sn = 9'd0;
    reg  signed [23:0] c_mc = 24'sd0;            // a line: the minor axis's centre (1/8 pixel)
    reg  [1:0]  c_k = 2'd0;                      //         the pixel across it (-1 .. +2)
    reg  signed [11:0] c_icur = 12'sd0;          //         the major axis's pixel
    reg  signed [12:0] c_drow = 13'sd0, c_dcol = 13'sd0;   // a dot: the pixel
    reg  [13:0] c_sx0 = 14'd0, c_sy0 = 14'd0;    //        its centre

    always @(posedge clk) begin
        dv_go <= 1'b0;
        sf_pop <= 1'b0;
        c_v <= 1'b0;
        case (ds)
            D_IDLE: if (!sf_empty && !sf_pop) begin
                sr <= sf[sf_r[3:0]]; sf_pop <= 1'b1; ds <= D_SET0;
            end
            D_SET0: begin
                adx_r <= adx; ady_r <= ady; iw_r <= i_w;
                ds <= D_SET;
            end
            D_SET: begin
                inten <= iw_r > 10'd255 ? 8'd255 : iw_r[7:0];
                if (iw_r == 10'd0) ds <= D_IDLE;
                else if (adx_r == 14'd0 && ady_r == 14'd0) begin dr <= 3'd0; dc <= 3'd0; ds <= D_DOT; end
                else begin
                    ym <= ady_r >= adx_r;
                    if (ady_r >= adx_r) begin
                        if (sy0 <= sy1) begin a0 <= sy0; a1 <= sy1; m0 <= {2'b00, sx0}; dm <= $signed({2'b00, sx1}) - $signed({2'b00, sx0}); end
                        else            begin a0 <= sy1; a1 <= sy0; m0 <= {2'b00, sx1}; dm <= $signed({2'b00, sx0}) - $signed({2'b00, sx1}); end
                        da <= ady_r;
                        dv_ni <= {2'b00, adx_r, 16'h0000}; dv_di <= {2'b00, ady_r};
                    end else begin
                        if (sx0 <= sx1) begin a0 <= sx0; a1 <= sx1; m0 <= {2'b00, sy0}; dm <= $signed({2'b00, sy1}) - $signed({2'b00, sy0}); end
                        else            begin a0 <= sx1; a1 <= sx0; m0 <= {2'b00, sy1}; dm <= $signed({2'b00, sy0}) - $signed({2'b00, sy1}); end
                        da <= adx_r;
                        dv_ni <= {2'b00, ady_r, 16'h0000}; dv_di <= {2'b00, adx_r};
                    end
                    dv_go <= 1'b1;
                    ds <= D_DIV1;
                end
            end
            D_DIV1: if (!dv_busy && !dv_go) begin
                sabs  <= dv_q[16:0];
                slope <= dm[15] ? -$signed({2'b00, dv_q[16:0]}) : $signed({2'b00, dv_q[16:0]});
                cfac  <= cosf(dv_q[16:10] > 7'd63 ? 6'd63 : dv_q[15:10]);
                if (!ym && dm != 16'sd0) begin
                    dv_ni <= {10'd0, da, 8'h00}; dv_di <= dm[15] ? -dm : dm; dv_go <= 1'b1; ds <= D_DIV2;
                end else ds <= D_RNG;
            end
            D_DIV2: if (!dv_busy && !dv_go) begin inv <= dv_q[21:0]; ds <= D_RNG; end
            D_RNG: begin
                cl_r <= cl_w; ch_r <= ch_w;              // the flat line's band edges (multiplies)
                ds <= D_RNGB;
            end
            D_RNGB: begin
                // the major axis's pixels in this band
                if (ym) begin
                    i_first <= $signed({1'b0, a0[13:3]}) > $signed({1'b0, T8}) ? $signed({1'b0, a0[13:3]}) : $signed({1'b0, T8});
                    i_last  <= $signed({1'b0, a1[13:3]}) < $signed({1'b0, T8}) + 12'sd7 ? $signed({1'b0, a1[13:3]}) : $signed({1'b0, T8}) + 12'sd7;
                end else if (dm == 16'sd0) begin
                    // a level line: all of it, if it is near the band
                    i_first <= (m0 >= ylo && m0 <= yhi) ? $signed({1'b0, a0[13:3]}) : 12'sh7FF;
                    i_last  <= (m0 >= ylo && m0 <= yhi) ? $signed({1'b0, a1[13:3]}) : -12'sd1;
                end else begin
                    i_first <= (al < $signed({11'd0, a0}) ? $signed({1'b0, a0[13:3]}) : al > $signed({11'd0, a1}) ? 12'sh7FF : al[14:3]);
                    i_last  <= (ah > $signed({11'd0, a1}) ? $signed({1'b0, a1[13:3]}) : ah < $signed({11'd0, a0}) ? -12'sd1 : ah[14:3]);
                end
                ds <= D_RNG2;
            end
            D_RNG2: begin
                if (i_first > i_last) ds <= D_IDLE;
                else begin
                    st_r <= $signed({i_first, 3'b100}) - $signed({2'b00, a0});
                    ds <= D_RNG3;
                end
            end
            D_RNG3: begin sp_r <= st_r * slope; ds <= D_RNG4; end
            D_RNG4: begin
                // the minor axis at the first pixel's centre
                mfx <= $signed({8'd0, m0, 16'h0000}) + sp_r;
                i_cur <= i_first; kk <= 2'd0;
                ds <= D_STEP;
            end
            D_STEP: begin
                // four candidates across the line, then the next step
                c_v <= 1'b1; c_dot <= 1'b0; c_ym <= ym; c_int <= inten; c_cfac <= cfac;
                c_mc <= mfx[39:16]; c_k <= kk; c_icur <= i_cur;
                kk <= kk + 2'd1;
                if (kk == 2'd3) begin
                    mfx <= mfx + {{18{slope[18]}}, slope, 3'b000};
                    i_cur <= i_cur + 12'sd1;
                    if (i_cur == i_last) ds <= D_IDLE;
                end
            end
            D_DOT: begin
                c_v <= 1'b1; c_dot <= 1'b1; c_int <= inten; c_sn <= sn;
                c_drow <= drow; c_dcol <= dcol; c_sx0 <= sx0; c_sy0 <= sy0;
                dc <= dc + 3'd1;
                if (dc == 3'd6) begin
                    dc <= 3'd0; dr <= dr + 3'd1;
                    if (dr == 3'd6) ds <= D_IDLE;
                end
            end
            default: ds <= D_IDLE;
        endcase
        if (rst) ds <= D_IDLE;
    end

    // ------------------------------------------------------------------ the pixel pipeline: candidate -> value, one a clock
    // P0 the pixel across the line (a line), the signed distances (a dot)
    wire signed [20:0] k_pk0 = c_mc[23:3] + $signed({19'd0, c_k}) - 21'sd1;
    reg         p0_v = 1'b0, p0_dot = 1'b0, p0_ym = 1'b0;
    reg  signed [20:0] k_pk = 21'sd0;
    reg  signed [23:0] p0_mc = 24'sd0;
    reg  signed [11:0] p0_icur = 12'sd0;
    reg  signed [12:0] p0_drow = 13'sd0, p0_dcol = 13'sd0;
    reg  signed [16:0] k_ddy = 17'sd0, k_ddx = 17'sd0;
    reg  [7:0]  p0_int = 8'd0;
    reg  [8:0]  p0_cfac = 9'd0, p0_sn = 9'd0;
    always @(posedge clk) begin
        p0_v <= c_v; p0_dot <= c_dot; p0_ym <= c_ym; p0_int <= c_int; p0_cfac <= c_cfac; p0_sn <= c_sn;
        k_pk <= k_pk0; p0_mc <= c_mc; p0_icur <= c_icur; p0_drow <= c_drow; p0_dcol <= c_dcol;
        k_ddy <= {c_drow, 3'b100} - $signed({3'd0, c_sy0});
        k_ddx <= {c_dcol, 3'b100} - $signed({3'd0, c_sx0});
    end
    // P1 the distance (1/8 pixel, at most 255): across the line, or the dot's two axes; is the pixel in the band and the picture
    wire signed [23:0] k_pd = {k_pk, 3'b100} - p0_mc;
    wire [23:0] k_pda = k_pd[23] ? -k_pd : k_pd;
    wire [16:0] k_ady = k_ddy[16] ? -k_ddy : k_ddy, k_adx = k_ddx[16] ? -k_ddx : k_ddx;
    reg         p1_v = 1'b0, p1_dot = 1'b0, p1_ok = 1'b0;
    reg  [2:0]  p1_row = 3'd0;
    reg  [9:0]  p1_col = 10'd0;
    reg  [7:0]  p1_a = 8'd0, p1_b = 8'd0, p1_int = 8'd0;
    reg  [8:0]  p1_cfac = 9'd0, p1_sn = 9'd0;
    always @(posedge clk) begin
        p1_v <= p0_v; p1_dot <= p0_dot; p1_int <= p0_int; p1_cfac <= p0_cfac; p1_sn <= p0_sn;
        if (p0_dot) begin
            p1_ok  <= p0_drow >= $signed({1'b0, T8}) && p0_drow <= $signed({1'b0, T8}) + 13'sd7 && p0_dcol >= 0 && p0_dcol < FW;
            p1_row <= p0_drow[2:0] - T8[2:0]; p1_col <= p0_dcol[9:0];
            p1_a <= k_ady > 17'd255 ? 8'd255 : k_ady[7:0];
            p1_b <= k_adx > 17'd255 ? 8'd255 : k_adx[7:0];
        end else if (p0_ym) begin
            p1_ok  <= !(k_pk < 0 || k_pk >= FW);
            p1_row <= p0_icur[2:0] - T8[2:0]; p1_col <= k_pk[9:0];
            p1_a <= k_pda > 24'd255 ? 8'd255 : k_pda[7:0];
        end else begin
            p1_ok  <= !(k_pk < $signed({1'b0, T8}) || k_pk > $signed({1'b0, T8}) + 21'sd7 || p0_icur < 0 || p0_icur >= FW);
            p1_row <= k_pk[2:0] - T8[2:0]; p1_col <= p0_icur[9:0];
            p1_a <= k_pda > 24'd255 ? 8'd255 : k_pda[7:0];
        end
    end
    // P2a the distance in the profile's units: across a line x cos; a dot's octagonal distance (max + 3/8 min)
    wire [7:0]  k_mx = p1_a > p1_b ? p1_a : p1_b, k_mn = p1_a > p1_b ? p1_b : p1_a;
    wire [10:0] k_id0 = {3'd0, p1_int} + {p1_sn, 2'b00};
    reg         pa_v = 1'b0, pa_ok = 1'b0, pa_dot = 1'b0;
    reg  [2:0]  pa_row = 3'd0;
    reg  [9:0]  pa_col = 10'd0;
    reg  [16:0] k_pq = 17'd0;
    reg  [9:0]  k_dd = 10'd0;
    reg  [8:0]  pa_sn = 9'd0;
    reg  [7:0]  pa_i = 8'd0;
    always @(posedge clk) begin
        pa_v <= p1_v; pa_ok <= p1_ok; pa_dot <= p1_dot; pa_row <= p1_row; pa_col <= p1_col; pa_sn <= p1_sn;
        k_pq <= p1_a * p1_cfac;
        k_dd <= k_mx + (k_mn >> 2) + (k_mn >> 3);
        pa_i <= !p1_dot ? p1_int : k_id0 > 11'd255 ? 8'd255 : k_id0[7:0];
    end
    // P2b the profile's index: a dot's spot is wider with the dwell, 1 x (up to 3 samples), 1.6 x, 2.3 x (12 or more)
    wire [9:0]  k_ddw = pa_sn > 9'd11 ? (k_dd >> 2) + (k_dd >> 4) + (k_dd >> 3) : pa_sn > 9'd3 ? (k_dd >> 1) + (k_dd >> 4) : k_dd;
    reg         p2_v = 1'b0, p2_ok = 1'b0;
    reg  [2:0]  p2_row = 3'd0;
    reg  [9:0]  p2_col = 10'd0;
    reg  [4:0]  p2_q = 5'd0;
    reg  [7:0]  p2_i = 8'd0;
    always @(posedge clk) begin
        p2_v <= pa_v; p2_ok <= pa_ok; p2_row <= pa_row; p2_col <= pa_col; p2_i <= pa_i;
        p2_q <= pa_dot ? (k_ddw > 10'd23 ? 5'd31 : k_ddw[4:0]) : (k_pq[16:8] > 9'd23 ? 5'd31 : k_pq[12:8]);
    end
    // P3 the profile
    reg         p3_v = 1'b0, p3_ok = 1'b0;
    reg  [2:0]  p3_row = 3'd0;
    reg  [9:0]  p3_col = 10'd0;
    reg  [7:0]  p3_w = 8'd0, p3_i = 8'd0;
    always @(posedge clk) begin
        p3_v <= p2_v; p3_ok <= p2_ok; p3_row <= p2_row; p3_col <= p2_col; p3_i <= p2_i;
        p3_w <= prof(p2_q);
    end
    // P4 x intensity: the pixel for the band memory (nothing for a value of 0)
    reg         p_v = 1'b0;
    reg  [2:0]  p_row = 3'd0;
    reg  [9:0]  p_col = 10'd0;
    reg  [7:0]  p_val = 8'd0;
    wire [15:0] k_val = p3_i * p3_w;
    always @(posedge clk) begin
        p_v <= p3_v && p3_ok && k_val[15:8] != 8'd0;
        p_row <= p3_row; p_col <= p3_col; p_val <= k_val[15:8];
    end

    // ------------------------------------------------------------------ raster 3: the pixel into the band memory, max(old, new)
    // c0 the read (port A), c1 the data, c2 the write (port B). Two writes to one address are never closer than 3 clocks (see above).
    reg         pp1 = 1'b0, pp2 = 1'b0;
    reg  [11:0] pxa1 = 12'd0, pxa2 = 12'd0;
    reg         pl1 = 1'b0, pl2 = 1'b0;
    reg  [7:0]  pv1 = 8'd0, pv2 = 8'd0;
    assign px_ra = {p_row, p_col[9:1]};
    assign px_rd = p_v;
    assign px_lane = p_col[0];
    wire [7:0]  pold = pl1 ? (rbank ? q1o : q0o) : (rbank ? q1e : q0e);
    always @(posedge clk) begin
        pp1 <= p_v; pxa1 <= px_ra; pl1 <= p_col[0]; pv1 <= p_val;
        pp2 <= pp1; pxa2 <= pxa1; pl2 <= pl1; pv2 <= pold > pv1 ? pold : pv1;
    end
    assign px_wr = pp2;
    assign px_wa = pxa2;
    assign px_wlane = pl2;
    assign px_wd = pv2;
    assign pp_idle = !c_v && !p0_v && !p1_v && !pa_v && !p2_v && !p3_v && !p_v && !pp1 && !pp2;

    // ------------------------------------------------------------------ the palette: two copies (two pixels a clock), four byte lanes each
    // copy A: base lo, base hi, gain lo, gain hi; copy B the same (small: LUT RAM)
    (* ram_style = "distributed" *) reg [7:0] pa0 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pa1 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pa2 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pa3 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pb0 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pb1 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pb2 [0:255];
    (* ram_style = "distributed" *) reg [7:0] pb3 [0:255];
    integer pi;
    initial begin
        for (pi = 0; pi < 256; pi = pi + 1) begin
            pa0[pi] = 8'h00; pa1[pi] = 8'h00; pa2[pi] = 8'h00; pa3[pi] = 8'h00;
            pb0[pi] = 8'h00; pb1[pi] = 8'h00; pb2[pi] = 8'h00; pb3[pi] = 8'h00;
        end
        pa2[0] = 8'hBF; pa3[0] = 8'hEF; pb2[0] = 8'hBF; pb3[0] = 8'hEF;    // entry 0: the phosphor (as vectrex_comp.v)
    end
    always @(posedge pal_clk) if (pal_we) case (pal_wa[1:0])
        2'd0: begin pa0[pal_wa[9:2]] <= pal_wd; pb0[pal_wa[9:2]] <= pal_wd; end
        2'd1: begin pa1[pal_wa[9:2]] <= pal_wd; pb1[pal_wa[9:2]] <= pal_wd; end
        2'd2: begin pa2[pal_wa[9:2]] <= pal_wd; pb2[pal_wa[9:2]] <= pal_wd; end
        default: begin pa3[pal_wa[9:2]] <= pal_wd; pb3[pal_wa[9:2]] <= pal_wd; end
    endcase

    // ------------------------------------------------------------------ the overlay's lines (two halves of 64 words), read ahead
    (* ram_style = "distributed" *) reg [127:0] ovb [0:127];
    reg         f_act = 1'b0;
    reg  [10:0] f_line = 11'd0;                  // the line being fetched / fetched next
    reg  [10:0] f_done = 11'd0;                  // lines 0 .. f_done - 1 are in (the last two of them in ovb)
    reg  [5:0]  f_iss = 6'd0, f_got = 6'd0;
    localparam [5:0] OVW = 6'd53;                // 848 indices = 53 words
    reg  [10:0] o_next = 11'd0;                  // the next line 'out' will read (lines below it are done with ovb)

    // ------------------------------------------------------------------ out: a band, line by line, two pixels a clock
    reg         o_act = 1'b0;
    reg  [7:0]  ob = 8'd0;
    reg  [2:0]  oj = 3'd0;                       // the line in the band
    reg         o_line = 1'b0;                   // a line is streaming
    reg  [8:0]  ox = 9'd0;                       // pixel pair 0 .. 423
    wire [10:0] oL = {ob, oj};
    // the write FIFO: 256 words. A line (106 words) starts at 140 or fewer: up to two words of the line before are still in the pipeline and not counted in wf_cnt, so 140 + 2 + 106 = 248 fit
    // even when the DDR2 takes nothing for the whole line. (It was 150: 258 words, and a stalled DDR2 let the end of a line overwrite word 61 two lines above: a white dot at column 488, 2026-12-25.)
    (* ram_style = "block" *) reg [127:0] wf [0:255];
    reg  [8:0]  wf_w = 9'd0, wf_r = 9'd0;
    wire [8:0]  wf_cnt = wf_w - wf_r;
    wire        ovl_ready = !ovf || oL < f_done;
    wire        gl_ready;
    wire [7:0]  gl0, gl1;
    wire [10:0] gl_vl;
    // pipeline
    reg         c1 = 1'b0, c2 = 1'b0, c3 = 1'b0, c4 = 1'b0;
    reg  [1:0]  x1q = 2'd0, x2q = 2'd0, x3q = 2'd0, x4q = 2'd0;   // pair in its word
    reg  [2:0]  xb1 = 3'd0;                      // pair in its overlay word
    reg  [11:0] ca1 = 12'd0;
    reg  [127:0] ovq = 128'd0;
    reg  [7:0]  i0 = 8'd0, i1 = 8'd0;
    reg  [7:0]  id0 = 8'd0, id1 = 8'd0;
    reg  [8:0]  g0 = 9'd0, g1 = 9'd0;
    reg  [15:0] b0q = 16'd0, b1q = 16'd0, n0q = 16'd0, n1q = 16'd0;    // base, gain (pixel 0, 1)
    reg  [8:0]  g0q = 9'd0, g1q = 9'd0;
    reg  [15:0] rgb0 = 16'd0, rgb1 = 16'd0;
    reg  [95:0] pack = 96'd0;
    assign o_ra = {oj, ox};
    assign o_clr = c1;
    assign o_ca  = ca1;
    wire [7:0]  oqe = ob[0] ? q1e : q0e;
    wire [7:0]  oqo = ob[0] ? q1o : q0o;
    wire [8:0]  gs0 = {1'b0, oqe} + {1'b0, gl0}, gs1 = {1'b0, oqo} + {1'b0, gl1};
    // the blend in two clocks: c3 multiplies (gain x G), c4 adds the base and saturates
    function [15:0] sat565(input [15:0] base, input [5:0] r6, input [6:0] g7, input [5:0] b6);
        reg [6:0] r; reg [7:0] gg; reg [6:0] b;
        begin
            r = base[15:11] + r6; gg = base[10:5] + g7; b = base[4:0] + b6;
            sat565 = { r > 7'd31 ? 5'd31 : r[4:0], gg > 8'd63 ? 6'd63 : gg[5:0], b > 7'd31 ? 5'd31 : b[4:0] };
        end
    endfunction
    reg  [13:0] mr0 = 14'd0, mb0 = 14'd0, mr1 = 14'd0, mb1 = 14'd0;
    reg  [14:0] mg0 = 15'd0, mg1 = 15'd0;
    reg  [15:0] bb0 = 16'd0, bb1 = 16'd0;
    reg         c5 = 1'b0;
    reg  [1:0]  x5q = 2'd0;
    always @(posedge clk) begin
        c1 <= 1'b0;
        if (o_go) begin o_act <= 1'b1; ob <= oband; oj <= 3'd0; o_line <= 1'b0; end
        else if (o_act && !o_line) begin
            if (ovl_ready && gl_ready && wf_cnt <= 9'd140) begin o_line <= 1'b1; ox <= 9'd0; end
        end else if (o_line) begin
            // c0: this pair's address
            c1 <= 1'b1; ca1 <= {oj, ox}; x1q <= ox[1:0]; xb1 <= ox[2:0];
            ovq <= ovb[{oL[0], ox[8:3]}];
            ox <= ox + 9'd1;
            if (ox == 9'd423) begin
                o_line <= 1'b0;
                o_next <= oL + 11'd1;
                oj <= oj + 3'd1;
                if (oj == 3'd7) o_act <= 1'b0;
            end
        end
        // c1: intensities and overlay indices (the band memory is cleared at this address now)
        c2 <= c1; x2q <= x1q;
        i0 <= gs0[8] ? 8'd255 : gs0[7:0]; i1 <= gs1[8] ? 8'd255 : gs1[7:0];   // + the glow
        id0 <= ovf ? ovq[{xb1, 4'b0000} +: 8] : 8'd0;
        id1 <= ovf ? ovq[{xb1, 4'b1000} +: 8] : 8'd0;
        // c2: palette reads, gamma
        c3 <= c2; x3q <= x2q;
        b0q <= {pa1[id0], pa0[id0]}; n0q <= {pa3[id0], pa2[id0]};
        b1q <= {pb1[id1], pb0[id1]}; n1q <= {pb3[id1], pb2[id1]};
        g0q <= gam(i0); g1q <= gam(i1);
        // c3: gain x G
        c4 <= c3; x4q <= x3q;
        mr0 <= n0q[15:11] * g0q; mg0 <= n0q[10:5] * g0q; mb0 <= n0q[4:0] * g0q; bb0 <= b0q;
        mr1 <= n1q[15:11] * g1q; mg1 <= n1q[10:5] * g1q; mb1 <= n1q[4:0] * g1q; bb1 <= b1q;
        // c4: + base, saturate
        c5 <= c4; x5q <= x4q;
        rgb0 <= sat565(bb0, mr0[13:8], mg0[14:8], mb0[13:8]);
        rgb1 <= sat565(bb1, mr1[13:8], mg1[14:8], mb1[13:8]);
        // c5: four pairs a word (the first pixel in the low bits)
        if (c5) begin
            if (x5q == 2'd3) begin wf[wf_w[7:0]] <= {rgb1, rgb0, pack}; wf_w <= wf_w + 9'd1; end
            else pack <= {rgb1, rgb0, pack[95:32]};
        end
        if (g_start) o_next <= 11'd0;
        if (rst) begin o_act <= 1'b0; o_line <= 1'b0; end
    end
    wire o_pipe = c1 || c2 || c3 || c4 || c5;

    // ------------------------------------------------------------------ bloom and halo
    assign      gl_ready = glm == 4'd0 || oL < gl_vl;
    vectrex_glow glw (.clk(clk), .start(g_start), .mode(glm),
        .a_v(c1), .a_band(ob), .a_line(ca1[11:9]), .a_pair(ca1[8:0]), .a_q0(oqe), .a_q1(oqo),
        .l_line(oL), .l_pair(o_line ? ox + 9'd1 : 9'd0), .gl0(gl0), .gl1(gl1), .o_done(o_next), .vl_done(gl_vl));

    // ------------------------------------------------------------------ the DDR2: overlay reads first, then the picture's writes
    wire [26:0] ov_units = OV_BASE[27:1];
    reg  [17:0] wk = 18'd0;                      // the frame's word (106 a line)
    reg         e_is_rd = 1'b0;
    always @(posedge clk) begin
        // a fetch: the next line, once its half of ovb is free (the line two below it is out) and the frame wants the overlay
        if (!run) begin
            f_act <= 1'b0; f_line <= 11'd0; f_done <= 11'd0;
        end else if (!f_act && ovf && f_line < FH && f_line < o_next + 11'd2) begin
            f_act <= 1'b1; f_iss <= 6'd0; f_got <= 6'd0;
        end
        if (e_rd_valid && f_act) begin
            ovb[{f_line[0], f_got}] <= c_rd_data;
            f_got <= f_got + 6'd1;
            if (f_got == OVW - 6'd1) begin f_act <= 1'b0; f_done <= f_line + 11'd1; f_line <= f_line + 11'd1; end
        end
        // the command port, one command at a time (as vectrex_pixw.v)
        if (!e_en) begin
            if (f_act && f_iss < OVW) begin
                e_addr <= ov_units + {5'd0, f_line, 9'd0} + {18'd0, f_iss, 3'b000};
                e_cmd <= 3'b001; e_en <= 1'b1; e_is_rd <= 1'b1;
            end else if (wf_cnt != 9'd0) begin
                e_addr <= fb_units + {6'd0, wk, 3'b000};
                e_wdf_data <= wf[wf_r[7:0]];
                e_cmd <= 3'b000; e_en <= 1'b1; e_is_rd <= 1'b0;
            end
        end else if (e_rdy) begin
            e_en <= 1'b0;
            if (e_is_rd) f_iss <= f_iss + 6'd1;
            else begin wf_r <= wf_r + 9'd1; wk <= wk + 18'd1; end
        end
        if (r_go && rband == 8'd0) wk <= 18'd0;   // a new frame: from its first word
        if (rst) begin e_en <= 1'b0; f_act <= 1'b0; end
    end
    assign flushed = wf_cnt == 9'd0 && !e_en;
    assign o_busy = o_act || o_go || o_pipe;
endmodule
