// Vectrex core: the compositor's picture (vectrex_comp.v, RGB565) into a frame buffer in the DDR2 for the host's pixel layer (pix_layer.v):
// COLS x LINES pixels, COLS*2 bytes a row, four buffers. Derived from the TI-99/4A port's ti99_pixw.v (written for TRX64U-MultiCore): geometry
// 424 x 540, row address for COLS = 424 (256 + 128 + 32 + 8), RGB565 in.
// The DDR2 side also reads the overlay's lines for the compositor (ov_*): a request names a line; its 27 words (424 palette indices, 512 bytes a line
// from OV_BASE) are read with e_cmd 001 and come back in order on c_rd_data with e_rd_valid; they go to the compositor's line buffer, half = line & 1.
// A read goes before a line write (the compositor needs it within one line); a read that does not complete in 4096 ui_clk is given up, so a missing
// read never stops the picture.
`timescale 1ns / 1ps
module vectrex_pixw #(
    parameter COLS  = 424,
    parameter LINES = 540,
    parameter [31:0] OV_BASE = 32'h01100000,   // the overlay's index plane (the app's DDR2 window + 0x100000), 512 bytes a line
    parameter X0    = 0,
    parameter Y0    = 0,
    parameter OVERLAY = 0        // 1: the first 64 rows show eight 16-bit probe words as white (1) / blue (0) blocks, 16 px wide (diagnostics)
) (
    input  wire        sys_clk,
    input  wire        sys_rst,
    input  wire        ce_pix,          // one clock per scanned pixel; colour/hblank/vblank are those of this pixel
    input  wire [15:0] rgb,
    input  wire        hblank,
    input  wire        vblank,
    input  wire [127:0] dbgw,       // probe words, word 0 = [127:112] on the top row group (latched at the start of each frame)
    output wire        frame_tgl,
    output wire [7:0]  latest,          // b7 valid, b1:0 the buffer of the newest complete frame
    output wire [7:0]  seq,
    output wire [15:0] overruns,
    input  wire [31:0] fb_base,
    input  wire [31:0] fb_stride,
    input  wire        ui_clk,
    input  wire        ui_rst,
    output reg  [26:0] e_addr = 27'd0,
    output wire [2:0]  e_cmd,
    output wire        e_en,
    input  wire        e_rdy,
    output reg  [127:0] e_wdf_data = 128'd0,
    output wire [15:0] e_wdf_mask,
    output wire        e_wdf_wren,
    input  wire        e_rd_valid,
    input  wire [127:0] c_rd_data,
    // overlay line reads (requests in sys_clk, the line words out in ui_clk)
    input  wire        ov_on,
    input  wire        ov_req_tgl,
    input  wire [9:0]  ov_req_line,
    output reg         ov_we = 1'b0,
    output reg  [5:0]  ov_wa = 6'd0,
    output reg  [127:0] ov_wd = 128'd0,
    output reg  [15:0] ov_late = 16'd0          // overlay reads given up (diagnostics; ui_clk, read through a 'two samples agree' filter)
);
    localparam WORDS = COLS / 8;


    // ------------------------------------------------------------------ sys_clk side
    reg         np = 1'b0, fpix = 1'b0;
    reg  [15:0] col = 16'd0;
    reg         hbl = 1'b1, vbl = 1'b1;
    reg         hb_d = 1'b1, vb_d = 1'b1, in_frame = 1'b0, cap = 1'b0;
    reg  [9:0]  x = 10'd0, ly = 10'h3FF, cap_row = 10'd0;
    reg  [127:0] acc = 128'd0;
    reg  [2:0]  pk = 3'd0;
    reg  [5:0]  grp = 6'd0;
    reg         half = 1'b0;
    reg  [1:0]  fcnt = 2'd0, fwb = 2'd0;
    reg  [127:0] lb [0:127];
    reg         ln_tgl = 1'b0, ln_half = 1'b0, waiting_last = 1'b0;
    reg  [9:0]  ln_row = 10'd0;
    reg  [1:0]  ln_wb = 2'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    wire        ack_tgl;
    reg  [15:0] over_i = 16'd0;
    reg  [7:0]  seq_i = 8'd0, latest_i = 8'd0;
    reg         ftgl_i = 1'b0;

    reg         ls, fs, fe, n_cap, n_in, pix_cap, last_word;
    reg  [9:0]  n_x, n_ly, n_row;
    reg  [2:0]  n_pk;
    reg  [5:0]  n_grp;

    assign frame_tgl = ftgl_i;
    assign seq = seq_i;
    assign overruns = over_i;
    assign latest = latest_i;

    always @(posedge sys_clk) begin
        fpix <= 1'b0;
        if (ce_pix) begin
            col <= rgb;
            hbl <= hblank;
            vbl <= vblank;
            np  <= 1'b1;
        end else if (np) begin
            fpix <= 1'b1;
            np   <= 1'b0;
        end
    end

    always @* begin
        ls = hb_d && !hbl;
        fs = vb_d && !vbl;
        fe = !vb_d && vbl;
        n_in = (in_frame || fs) && !fe;
        n_x = x; n_ly = ly; n_cap = cap; n_pk = pk; n_grp = grp; n_row = cap_row;
        last_word = 1'b0; pix_cap = 1'b0;
        if (fs) begin n_ly = 10'h3FF; n_cap = 1'b0; end
        if (fe) n_cap = 1'b0;
        if (ls) begin
            n_x = 10'd0; n_pk = 3'd0; n_grp = 6'd0;
            if (n_in && !vbl) begin
                n_ly  = n_ly + 10'd1;
                n_cap = (n_ly >= Y0) && (n_ly < Y0 + LINES);
                n_row = n_ly - Y0;
            end else begin
                n_cap = 1'b0;
            end
        end
        if (!hbl) begin
            if (n_cap && n_x >= X0 && n_x < X0 + COLS) begin
                pix_cap = 1'b1;
                n_pk = n_pk + 3'd1;
                if (n_pk == 3'd0) begin
                    n_grp = n_grp + 6'd1;
                    if (n_grp == WORDS) last_word = 1'b1;
                end
            end
            n_x = n_x + 10'd1;
        end
    end

    // diagnostic overlay: pixel index in the window, row in the window; n_x has already counted this pixel
    reg  [127:0] dwl = 128'd0;
    wire [9:0]  ox = n_x - 10'd1 - X0;
    wire        dg_on = (OVERLAY != 0) && (n_row < 10'd64) && (ox < 10'd256);
    wire [15:0] dg_w = dwl[127 - 16 * n_row[5:3] -: 16];
    wire        dg_bit = dg_w[4'd15 - ox[7:4]];
    wire [15:0] ocol = !dg_on ? col :
                       (ox[3:0] == 4'd0 || ox[3:0] == 4'd15 || n_row[2:0] == 3'd0 || n_row[2:0] == 3'd7) ? 16'h0000 :
                       dg_bit ? 16'hFFFF : 16'h001F;

    wire        lb_we = fpix && pix_cap && n_pk == 3'd0;
    wire [6:0]  lb_wa = {half, grp};
    wire [127:0] lb_wd = {ocol, acc[127:16]};
    always @(posedge sys_clk) if (lb_we) lb[lb_wa] <= lb_wd;

    always @(posedge sys_clk) begin
        ack_s <= {ack_s[0], ack_tgl};
        if (fpix) begin
            hb_d <= hbl; vb_d <= vbl;
            if (fs) begin dwl <= dbgw; fwb <= fcnt; fcnt <= fcnt + 2'd1; waiting_last <= 1'b0; end
            if (pix_cap) acc <= {ocol, acc[127:16]};
            x <= n_x; pk <= n_pk; grp <= n_grp; cap_row <= n_row; ly <= n_ly;
            cap <= n_cap; in_frame <= n_in;
            if (last_word) begin
                if (ack_s[1] != ln_tgl) over_i <= over_i + 16'd1;
                ln_tgl <= ~ln_tgl;
                ln_row <= n_row; ln_wb <= fwb; ln_half <= half;
                half <= ~half;
                cap <= 1'b0;
                if (n_row == LINES - 1) waiting_last <= 1'b1;
            end
        end
        if (waiting_last && ack_s[1] == ln_tgl) begin
            waiting_last <= 1'b0;
            ftgl_i <= ~ftgl_i;
            latest_i <= {6'b100000, fwb};
            seq_i <= seq_i + 8'd1;
        end
        if (sys_rst) begin in_frame <= 1'b0; waiting_last <= 1'b0; cap <= 1'b0; end
    end

    // ------------------------------------------------------------------ ui_clk side
    localparam U_IDLE = 0, U_BASE = 1, U_RD = 2, U_W1 = 3, U_W2 = 4, U_PUT = 5, U_NEXT = 6, U_OR = 7, U_OW = 8;
    reg  [3:0]  us = U_IDLE;
    localparam OV_WORDS = (COLS + 15) / 16;     // 27: 16 indices a word
    (* ASYNC_REG = "TRUE" *) reg [2:0] ovr_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ovon_s = 2'b00;
    reg         ov_seen = 1'b0;
    reg  [9:0]  o_line = 10'd0;
    reg  [4:0]  o_iss = 5'd0, o_got = 5'd0;
    reg  [11:0] o_to = 12'd0;
    wire [26:0] ov_base_w = OV_BASE[27:1];
    (* ASYNC_REG = "TRUE" *) reg [2:0] ln_s = 3'b000;
    reg         ack_r = 1'b0;
    reg  [127:0] lb_q = 128'd0;
    reg  [6:0]  rd_a = 7'd0;
    reg  [5:0]  ug = 6'd0;
    reg  [9:0]  u_row = 10'd0;
    reg  [1:0]  u_wb = 2'd0;
    reg         u_half = 1'b0;
    reg  [31:0] b_a = 0, b_b = 0, s_a = 0, s_b = 0;
    reg  [31:0] b_q = 32'h01D00000, s_q = 32'h00100000;
    reg  [26:0] buf_w = 27'd0;
    reg         e_en_i = 1'b0;
    reg  [2:0]  e_cmd_i = 3'b000;
    wire [26:0] base_w = b_q[27:1];
    wire [26:0] stride_w = s_q[27:1];
    wire [26:0] r27 = {17'd0, u_row};
    wire [26:0] row_w = (r27 << 8) + (r27 << 7) + (r27 << 5) + (r27 << 3);   // COLS = 424 = 256 + 128 + 32 + 8

    assign e_wdf_mask = 16'h0000;
    assign e_en = e_en_i;
    assign e_cmd = e_cmd_i;
    assign e_wdf_wren = (e_cmd_i == 3'b000) ? e_en_i : 1'b0;
    assign ack_tgl = ack_r;

    always @(posedge ui_clk) begin
        ln_s <= {ln_s[1:0], ln_tgl};
        ovr_s <= {ovr_s[1:0], ov_req_tgl};
        ovon_s <= {ovon_s[0], ov_on};
        ov_we <= 1'b0;
        if (e_rd_valid && us == U_OW || e_rd_valid && us == U_OR) begin
            ov_we <= 1'b1;
            ov_wa <= {o_line[0], o_got};
            ov_wd <= c_rd_data;
            o_got <= o_got + 5'd1;
        end
        lb_q <= lb[rd_a];
        b_a <= fb_base;   b_b <= b_a;   if (b_a == b_b) b_q <= b_b;
        s_a <= fb_stride; s_b <= s_a;   if (s_a == s_b) s_q <= s_b;
        if (ui_rst) begin
            us <= U_IDLE; e_en_i <= 1'b0;
        end else begin
            case (us)
                U_IDLE: if (ovr_s[2] != ov_seen) begin
                    ov_seen <= ovr_s[2];
                    o_line <= ov_req_line; o_iss <= 5'd0; o_got <= 5'd0; o_to <= 12'd0;
                    if (ovon_s[1]) us <= U_OR;
                end else if (ln_s[2] != ln_s[1]) begin
                    u_row <= ln_row; u_wb <= ln_wb; u_half <= ln_half; ug <= 6'd0;
                    us <= U_BASE;
                end
                U_BASE: begin
                    case (u_wb)
                        2'd0: buf_w <= base_w;
                        2'd1: buf_w <= base_w + stride_w;
                        2'd2: buf_w <= base_w + (stride_w << 1);
                        default: buf_w <= base_w + (stride_w << 1) + stride_w;
                    endcase
                    us <= U_RD;
                end
                U_RD: begin rd_a <= {u_half, ug}; us <= U_W1; end
                U_W1: us <= U_W2;
                U_W2: begin
                    e_wdf_data <= lb_q;
                    e_addr <= buf_w + row_w + ({21'd0, ug} << 3);
                    e_cmd_i <= 3'b000;
                    e_en_i <= 1'b1;
                    us <= U_PUT;
                end
                U_PUT: if (e_rdy) begin e_en_i <= 1'b0; us <= U_NEXT; end
                U_NEXT: begin
                    if (ug == WORDS - 1) begin ack_r <= ln_s[2]; us <= U_IDLE; end
                    else begin ug <= ug + 6'd1; us <= U_RD; end
                end
                // the overlay line: OV_WORDS reads back to back, then wait for the data (or give up)
                U_OR: begin
                    o_to <= o_to + 12'd1;
                    if (!e_en_i) begin
                        e_addr <= ov_base_w + {7'd0, o_line, 8'h00} + ({22'd0, o_iss} << 3);
                        e_cmd_i <= 3'b001;
                        e_en_i <= 1'b1;
                    end else if (e_rdy) begin
                        e_en_i <= 1'b0;
                        if (o_iss == OV_WORDS - 1) us <= U_OW;
                        o_iss <= o_iss + 5'd1;
                    end
                    if (o_to == 12'hFFF) begin e_en_i <= 1'b0; ov_late <= ov_late + 16'd1; us <= U_IDLE; end
                end
                U_OW: begin
                    o_to <= o_to + 12'd1;
                    if (o_got == OV_WORDS || (e_rd_valid && o_got == OV_WORDS - 1)) us <= U_IDLE;
                    else if (o_to == 12'hFFF) begin ov_late <= ov_late + 16'd1; us <= U_IDLE; end
                end
                default: us <= U_IDLE;
            endcase
        end
    end
endmodule
