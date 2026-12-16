// Vectrex core: Vectrex_MiSTer's machine (Dar's Vectrex, Sorgelig's MiSTer port, Videodr0me's 2026 rebuild: MC6809 (Greg Miller), VIA 6522
// (Gideon Zweijtzer), AY-3-8912 (jt49, Jose Tejada), the analog beam model; trimmed, see rtl/NOTICE) behind the host's layer-2 socket.
// This module is what cores/vectrex/layer2_vectrex.v wraps. Written for TRX64U-MultiCore.
//   vectrex_nco   the machine's 24 MHz clock enable from sys_clk (follows the System Mode)
//   vectrex_win   the app's DMA window: the BIOS RAM (8 KB) and the cartridge RAM (64 KB)
//   vectrex_keys  the C64 joysticks and keyboard into the two controllers
//   vectrex_vfb   the beam into a 240 x 320 raster
//   vectrex_comp  the picture: that raster scaled to 424 x 540, with the overlay (.art) and the phosphor decay
//   vectrex_pixw  the picture into the host's frame buffer in the DDR2; it also reads the overlay's lines from the DDR2
// Smooth vectors (VMODE b0): vectrex_strokes turns the beam into stroke lists, vectrex_smooth draws them anti-aliased into an 848 x 1080 picture
// with the overlay at full size; it owns the DDR2 port while it is on (the standard picture's writer waits).
//   vectrex_regs  the register block at the core window
// Everything runs in sys_clk unless noted.
`timescale 1ns / 1ps
module vectrex_core (
    input  wire        sys_clk,
    input  wire        sys_rst,
    input  wire        cpu_clk,
    input  wire        mclk,
    input  wire [1:0]  vmode,
    input  wire        reset_req,
    input  wire        halt_req,
    output wire        halted,
    output wire        running,

    input  wire [63:0] keys,
    input  wire [4:0]  joy1,
    input  wire [4:0]  joy2,
    input  wire        restore,

    input  wire        dma_req_tgl,
    input  wire [15:0] dma_addr,
    input  wire        dma_we,
    input  wire [7:0]  dma_wdata,
    output wire        dma_done_tgl,
    output wire [7:0]  dma_rdata,

    output wire [3:0]  pix_color,
    output wire [9:0]  pix_x,
    output wire [8:0]  pix_y,
    output wire signed [23:0] audio_l,
    output wire signed [23:0] audio_r,

    input  wire        cw_we,
    input  wire        cw_re,
    input  wire [16:0] cw_addr,
    input  wire [7:0]  cw_wdata,
    output wire [7:0]  cw_rdata,
    output wire        cw_ack,
    output wire        cw_irq,
    output wire        px_we,
    output wire        px_re,
    input  wire [7:0]  px_rdata,
    input  wire        px_ev_vsync,
    input  wire        px_ev_flip,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    input  wire        dbg_re,
    input  wire [11:0] dbg_addr,
    output wire [31:0] j_rdata,
    output wire        j_rvalid,

    input  wire        ui_clk,
    input  wire        ui_rst,
    output wire [26:0] e_addr,
    output wire [2:0]  e_cmd,
    output wire        e_en,
    input  wire        e_rdy,
    output wire [127:0] e_wdf_data,
    output wire [15:0] e_wdf_mask,
    output wire        e_wdf_wren,
    input  wire        e_rd_valid,
    input  wire [127:0] c_rd_data
);
    // ---------------------------------------------------------------- the app's settings into sys_clk
    wire [7:0] ctrl, cfg, wbhi, wbadd, pad1, pad2, ovctl, vxmode;
    wire [31:0] fb2_base, fb2_stride;
    (* ASYNC_REG = "TRUE" *) reg [7:0] pad1_s1 = 8'h00, pad1_s2 = 8'h00, pad2_s1 = 8'h00, pad2_s2 = 8'h00;
    always @(posedge sys_clk) begin pad1_s1 <= pad1; pad1_s2 <= pad1_s1; pad2_s1 <= pad2; pad2_s2 <= pad2_s1; end
    wire [31:0] fb_base, fb_stride;
    (* ASYNC_REG = "TRUE" *) reg [7:0] ctrl_s1 = 8'h00, ctrl_s2 = 8'h00, cfg_s1 = 8'h02, cfg_s2 = 8'h02;
    always @(posedge sys_clk) begin
        ctrl_s1 <= ctrl; ctrl_s2 <= ctrl_s1;
        cfg_s1  <= cfg;  cfg_s2  <= cfg_s1;
    end

    reg rst_q = 1'b1;
    always @(posedge sys_clk) rst_q <= sys_rst | reset_req | ctrl_s2[0];
    wire hold = halt_req | ctrl_s2[1];
    reg  held_q = 1'b0;
    always @(posedge sys_clk) held_q <= hold;
    assign halted  = held_q;
    assign running = ~rst_q;
    wire loading = ctrl_s2[2];

    // ---------------------------------------------------------------- the app's window onto the load ports
    wire [23:0] m_adr; wire [7:0] m_dat; wire m_we, m_stb, m_cyc, w_busy;
    reg  [7:0] s_dat = 8'h00; reg s_ack = 1'b0;
    vectrex_win win (
        .clk(sys_clk), .dma_req_tgl(dma_req_tgl), .dma_addr(dma_addr), .dma_we(dma_we), .dma_wdata(dma_wdata), .wbhi(wbhi), .wbadd(wbadd),
        .dma_done_tgl(dma_done_tgl), .dma_rdata(dma_rdata),
        .m_adr(m_adr), .m_dat(m_dat), .m_we(m_we), .m_stb(m_stb), .m_cyc(m_cyc), .s_dat(s_dat), .s_ack(s_ack), .busy(w_busy)
    );
    // a cycle: the address is held by the window; one write strobe on the first clock, the read data taken on the fourth, ack on the fifth
    wire sel_bios = m_adr[23:16] == 8'h01 && m_adr[15:13] == 3'b000;
    wire sel_cart = m_adr[23:16] == 8'h02;
    wire sel_pal  = m_adr[23:16] == 8'h03 && m_adr[15:10] == 6'd0;     // the overlay palette, 1 KB (vectrex_comp)
    wire [7:0] bios_q, cart_q, pal_rq;
    reg        pal_we = 1'b0;
    reg  [2:0] bc = 3'd0;
    reg        bios_we = 1'b0, cart_wr = 1'b0;
    always @(posedge sys_clk) begin
        bios_we <= 1'b0; cart_wr <= 1'b0; pal_we <= 1'b0; s_ack <= 1'b0;
        if (!m_stb) bc <= 3'd0;
        else if (!s_ack && bc != 3'd7) begin
            bc <= bc + 3'd1;
            if (bc == 3'd0 && m_we) begin
                bios_we <= sel_bios;
                cart_wr <= sel_cart && loading;
                pal_we  <= sel_pal;
            end
            if (bc == 3'd4) begin
                s_dat <= sel_bios ? bios_q : sel_cart ? cart_q : sel_pal ? pal_rq : 8'hFF;
                s_ack <= 1'b1;
                bc    <= 3'd7;
            end
        end
    end

    // ---------------------------------------------------------------- controllers
    wire [3:0] btn1, btn2;
    wire [7:0] px1, py1, px2, py2;
    vectrex_keys kb (.keys(keys), .joy1(joy1), .joy2(joy2), .swap(cfg_s2[0]), .pad1(pad1_s2), .pad2(pad2_s2), .btn1(btn1), .btn2(btn2),
                     .pot_x1(px1), .pot_y1(py1), .pot_x2(px2), .pot_y2(py2));

    // ---------------------------------------------------------------- the machine
    wire ce24;
    vectrex_nco nco (.clk(sys_clk), .vmode(vmode), .ce(ce24));

    wire signed [19:0] beam_x, beam_y;
    wire        [7:0]  beam_z;
    wire               beam_on, beam_ce, beam_zero_n;
    wire signed [9:0]  vx_audio;
    wire        [7:0]  backup_q_w;
    wire        [5:0]  cart_sector_w;
    wire        [15:0] t2_period_w;
    wire               backup_ready_w, flash_enabled_w, cart_busy_w, cart_changed_w, t2_reload_w;

    vectrex vx (
        .clock(sys_clk), .reset(rst_q), .pause(hold & ~rst_q), .clk_en(ce24),   // the CPU samples reset only on its clock enables: never paused while in reset
        .bios_we(bios_we), .bios_waddr(m_adr[12:0]), .bios_wdata(m_dat), .bios_q(bios_q), .cart_q(cart_q),
        .bios_factory(1'b0), .boot_reset(1'b0), .timestamp(33'd0),
        .cart_download(loading), .cart_data(m_dat), .cart_addr({9'd0, m_adr[15:0]}), .cart_wr(cart_wr),
        .backup_addr(18'd0), .backup_data(8'd0), .backup_wr(1'b0), .backup_req(1'b0), .backup_ready(backup_ready_w), .backup_q(backup_q_w),
        .eeprom_kind(3'b000), .score_kind(3'b000),
        .flash_enabled(flash_enabled_w), .cart_busy(cart_busy_w), .cart_changed(cart_changed_w), .cart_sector(cart_sector_w),
        .speech_mode(1'b0), .speech_level(2'b01), .audio_out(vx_audio),
        .up_1(btn1[0]), .dn_1(btn1[1]), .lf_1(btn1[2]), .rt_1(btn1[3]), .pot_x_1(px1), .pot_y_1(py1),
        .up_2(btn2[0]), .dn_2(btn2[1]), .lf_2(btn2[2]), .rt_2(btn2[3]), .pot_x_2(px2), .pot_y_2(py2),
        .beam_x(beam_x), .beam_y(beam_y), .beam_on(beam_on), .beam_z(beam_z), .beam_ce(beam_ce), .beam_zero_n(beam_zero_n),
        .t2_reload(t2_reload_w), .t2_period(t2_period_w)
    );

    // ---------------------------------------------------------------- the picture
    wire        ce_pix, hblank, vblank;
    wire [15:0] rgb;
    wire [15:0] plots;
    wire [8:0]  b_row; wire [7:0] b_col; wire b_we; wire [3:0] b_wd, b_q;
    vectrex_vfb vfb (
        .clk(sys_clk), .beam_ce(beam_ce), .beam_x(beam_x), .beam_y(beam_y), .beam_z(beam_z), .beam_on(beam_on),
        .flip_v(cfg_s2[3]), .flip_h(cfg_s2[4]),
        .b_row(b_row), .b_col(b_col), .b_we(b_we), .b_wd(b_wd), .b_q(b_q), .plots(plots)
    );

    (* ASYNC_REG = "TRUE" *) reg [1:0] ovc_s = 2'b00;
    always @(posedge sys_clk) ovc_s <= {ovc_s[0], ovctl[0]};
    wire        ov_req_tgl, ov_we;
    wire [9:0]  ov_req_line;
    wire [5:0]  ov_wa;
    wire [127:0] ov_wd;
    wire [15:0] ov_late;
    vectrex_comp comp (
        .clk(sys_clk), .persist(cfg_s2[2:1]), .ov_on(ovc_s[1]),
        .b_row(b_row), .b_col(b_col), .b_we(b_we), .b_wd(b_wd), .b_q(b_q),
        .pal_we(pal_we), .pal_wa(m_adr[9:0]), .pal_wd(m_dat), .pal_rq(pal_rq),
        .ov_req_tgl(ov_req_tgl), .ov_req_line(ov_req_line), .ov_wclk(ui_clk), .ov_we(ov_we), .ov_wa(ov_wa), .ov_wd(ov_wd),
        .ce_pix(ce_pix), .rgb(rgb), .hblank(hblank), .vblank(vblank)
    );

    wire        frame_tgl;
    wire [7:0]  fb_latest, fb_seq;
    wire [15:0] fb_over;
    vectrex_pixw #(.OVERLAY(0)) pixw (
        .sys_clk(sys_clk), .sys_rst(sys_rst), .ce_pix(ce_pix), .rgb(rgb), .hblank(hblank), .vblank(vblank),
        .dbgw({plots, frames, 96'd0}),
        .frame_tgl(frame_tgl), .latest(fb_latest), .seq(fb_seq), .overruns(fb_over),
        .fb_base(fb_base), .fb_stride(fb_stride), .ui_clk(ui_clk), .ui_rst(ui_rst),
        .e_addr(st_e_addr), .e_cmd(st_e_cmd), .e_en(st_e_en), .e_rdy(e_rdy & ~sm_on), .e_wdf_data(st_e_wdf_data), .e_wdf_mask(st_e_wdf_mask),
        .e_wdf_wren(st_e_wdf_wren), .e_rd_valid(e_rd_valid & ~sm_on), .c_rd_data(c_rd_data),
        .ov_on(ovctl[0]), .ov_req_tgl(ov_req_tgl), .ov_req_line(ov_req_line), .ov_we(ov_we), .ov_wa(ov_wa), .ov_wd(ov_wd), .ov_late(ov_late)
    );

    // ---------------------------------------------------------------- smooth vectors (VMODE b0)
    wire [26:0] st_e_addr; wire [2:0] st_e_cmd; wire st_e_en; wire [127:0] st_e_wdf_data; wire [15:0] st_e_wdf_mask; wire st_e_wdf_wren;
    wire [26:0] sm_e_addr; wire [2:0] sm_e_cmd; wire sm_e_en; wire [127:0] sm_e_wdf_data; wire [15:0] sm_e_wdf_mask; wire sm_e_wdf_wren;
    (* ASYNC_REG = "TRUE" *) reg [1:0] smo_s = 2'b00;
    always @(posedge ui_clk) smo_s <= {smo_s[0], vxmode[0]};
    wire sm_on = smo_s[1];
    assign e_addr     = sm_on ? sm_e_addr     : st_e_addr;
    assign e_cmd      = sm_on ? sm_e_cmd      : st_e_cmd;
    assign e_en       = sm_on ? sm_e_en       : st_e_en;
    assign e_wdf_data = sm_on ? sm_e_wdf_data : st_e_wdf_data;
    assign e_wdf_mask = sm_on ? sm_e_wdf_mask : st_e_wdf_mask;
    assign e_wdf_wren = sm_on ? sm_e_wdf_wren : st_e_wdf_wren;

    wire [1:0]  sl_rl, sl_cl, sl_pl; wire [9:0] sl_ri; wire [71:0] sl_rq;
    wire        sl_ftgl; wire [10:0] sl_cn, sl_pn; wire [15:0] sl_drop, sl_frames;
    vectrex_strokes strokes (
        .clk(sys_clk), .beam_ce(beam_ce), .beam_x(beam_x), .beam_y(beam_y), .beam_z(beam_z), .beam_on(beam_on),
        .t2_reload(t2_reload_w), .t2_period(t2_period_w), .flip_v(cfg_s2[3]), .flip_h(cfg_s2[4]),
        .rclk(ui_clk), .r_list(sl_rl), .r_idx(sl_ri), .r_q(sl_rq),
        .frame_tgl(sl_ftgl), .cur_list(sl_cl), .prev_list(sl_pl), .cur_n(sl_cn), .prev_n(sl_pn), .dropped(sl_drop), .frames(sl_frames)
    );
    wire [7:0]  sm_latest, sm_seq; wire [15:0] sm_time; wire sm_done;
    vectrex_smooth smooth (
        .clk(ui_clk), .rst(ui_rst | ~sm_on), .enable(vxmode[0]), .persist(cfg[2:1]), .ov_on(ovctl[0]), .glow(vxmode[5:2]),
        .fb_base(fb2_base), .fb_stride(fb2_stride),
        .frame_tgl(sl_ftgl), .cur_list(sl_cl), .prev_list(sl_pl), .cur_n(sl_cn), .prev_n(sl_pn), .r_list(sl_rl), .r_idx(sl_ri), .r_q(sl_rq),
        .pal_clk(sys_clk), .pal_we(pal_we), .pal_wa(m_adr[9:0]), .pal_wd(m_dat),
        .latest(sm_latest), .seq(sm_seq), .done_tgl(sm_done), .render_t(sm_time),
        .e_addr(sm_e_addr), .e_cmd(sm_e_cmd), .e_en(sm_e_en), .e_rdy(e_rdy & sm_on), .e_wdf_data(sm_e_wdf_data), .e_wdf_mask(sm_e_wdf_mask),
        .e_wdf_wren(sm_e_wdf_wren), .e_rd_valid(e_rd_valid & sm_on), .c_rd_data(c_rd_data)
    );

    (* ASYNC_REG = "TRUE" *) reg [2:0] ft_s = 3'b000;
    always @(posedge cpu_clk) ft_s <= {ft_s[1:0], frame_tgl};
    wire ev_frame = ft_s[2] ^ ft_s[1];
    reg  ft_d = 1'b0; reg [15:0] frames = 16'd0;
    always @(posedge sys_clk) begin ft_d <= frame_tgl; if (ft_d != frame_tgl) frames <= frames + 16'd1; end

    // the idle raster the host's scaler locks to, colour 0, free running. Its line count sets the A/V port's rate (host av_rgb.v, std 0: 60 Hz below 288 lines).
    // As the SNES (T140 D24 / the host's frame-buffer cores): the System Mode stays PAL (sys_clk 31.5278 MHz, the HDMI synthesizer's reference); "Video system" only asks
    // the host for the 50 / 60 Hz HDMI row (picture_set_system) and sets VXMODE b6 here. 60 Hz: 501 x 263 dots of 4 sys_clk = 2004 x 263 sys_clk = 59.82 Hz, the line
    // av_rgb.v makes for (s60, vmode 0) (HT4 2004); 50 Hz: 504 x 312 = 2016 x 312 = 50.12 Hz (HT4 2016). vmode (the host's vmode_sys) only drives the 24 MHz NCO.
    (* ASYNC_REG = "TRUE" *) reg [1:0] r60_s = 2'b00;
    always @(posedge sys_clk) r60_s <= {r60_s[0], vxmode[6]};
    wire       r60 = r60_s[1];
    reg [1:0] dph = 2'd0; reg [9:0] dx = 10'd0; reg [8:0] dy = 9'd0;
    always @(posedge sys_clk) begin
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            if (dx >= (r60 ? 10'd500 : 10'd503)) begin
                dx <= 10'd0; dy <= (dy >= (r60 ? 9'd262 : 9'd311)) ? 9'd0 : dy + 9'd1;
            end
            else dx <= dx + 10'd1;
        end
    end
    assign pix_color = 4'h0;
    assign pix_x = dx;
    assign pix_y = dy;

    // ---------------------------------------------------------------- audio: the machine's signed 10-bit sample averaged over 656 sys_clk (48 kHz)
    reg signed [21:0] aacc = 22'sd0, aavg = 22'sd0;
    reg [9:0] acnt = 10'd0; reg atgl = 1'b0;
    always @(posedge sys_clk) begin
        if (acnt == 10'd655) begin
            acnt <= 10'd0;
            aavg <= hold ? 22'sd0 : aacc + vx_audio;
            aacc <= 22'sd0;
            atgl <= ~atgl;
        end else begin
            acnt <= acnt + 10'd1;
            aacc <= aacc + vx_audio;
        end
    end
    (* ASYNC_REG = "TRUE" *) reg [2:0] at_s = 3'b000;
    reg signed [23:0] smp = 24'sd0;
    always @(posedge mclk) begin
        at_s <= {at_s[1:0], atgl};
        if (at_s[2] != at_s[1]) smp <= aavg <<< 3;                 // +-512 * 656 * 8 = +-2.7 M of +-8.4 M
    end
    assign audio_l = smp;
    assign audio_r = smp;

    // ---------------------------------------------------------------- registers and the JTAG words
    wire [7:0] status = {5'b00000, loading, held_q, rst_q};
    vectrex_regs regs (
        .clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(cw_ack), .irq(cw_irq),
        .build(build), .ddr_cal(ddr_cal), .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata),
        .ev_vsync(px_ev_vsync), .ev_flip(px_ev_flip), .ev_frame(ev_frame),
        .ctrl(ctrl), .cfg(cfg), .wbhi(wbhi), .wbadd(wbadd), .pad1(pad1), .pad2(pad2), .ovctl(ovctl),
        .fb2_base(fb2_base), .fb2_stride(fb2_stride), .vmode(vxmode), .fb2_latest(sm_latest), .fb2_seq(sm_seq), .fb2_time(sm_time), .fb_base(fb_base), .fb_stride(fb_stride),
        .status(status), .frames(frames), .fb_latest(fb_latest), .fb_seq(fb_seq), .fb_over(fb_over),
        .dbg_pc(plots), .dbg_st(ov_late), .dbg_wp(sl_drop), .dbg_ga(16'd0), .dbg_va(16'd0)
    );

    // words: 0 "VECX"  1 status  2 frames  3 beam samples drawn
    reg [31:0] jd;
    always @* case (dbg_addr[3:0])
        4'h0: jd = 32'h58434556;
        4'h1: jd = {24'd0, 1'b0, w_busy, halt_req, sys_rst, ctrl_s2[0], reset_req, held_q, rst_q};
        4'h2: jd = {16'd0, frames};
        4'h3: jd = {16'd0, plots};
        default: jd = 32'd0;
    endcase
    assign j_rdata  = jd;
    assign j_rvalid = 1'b1;
endmodule
