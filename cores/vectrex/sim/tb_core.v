// Bench: vectrex_core with the machine stub. Loads a BIOS image and a cartridge image through the host's ROM aperture behaviour (the app's offset into
// the BASIC block 0x0000.. becomes dma_addr 0x4000..; see skill notes 6b), reads them back, then lets the beam draw and checks the frame buffer and DDR2 writes.
`timescale 1ns / 1ps
module tb;
    reg sys_clk = 0, cpu_clk = 0, ui_clk = 0, mclk = 0;
    always #15.5 sys_clk = ~sys_clk;     // ~32 MHz
    always #5 cpu_clk = ~cpu_clk;
    always #6 ui_clk = ~ui_clk;
    always #40 mclk = ~mclk;
    reg cw_we = 0, cw_re = 0; reg [16:0] cw_addr = 0; reg [7:0] cw_wdata = 0; wire [7:0] cw_rdata; wire cw_ack;
    reg dma_req_tgl = 0, dma_we = 0; reg [15:0] dma_addr = 0; reg [7:0] dma_wdata = 0; wire dma_done_tgl; wire [7:0] dma_rdata;
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en; wire [127:0] e_wdf_data; wire e_wdf_wren;
    reg e_rdy = 1;
    reg [1:0] vm = 2'd0;                                  // the System Mode the host reports (vmode_sys)
    integer ry_max = 0, rx_max = 0, vi;
    always @(posedge sys_clk) begin if (dut.pix_y > ry_max) ry_max = dut.pix_y; if (dut.pix_x > rx_max) rx_max = dut.pix_x; end
    integer fn = 0, ft0 = 0, ftn = 0, per, nom, cyc = 0;
    reg [8:0] dy_q = 0;
    always @(posedge sys_clk) begin                       // frame starts: dy wraps to 0; ft0 / ftn the first / last one's sys_clk count
        cyc = cyc + 1; dy_q <= dut.pix_y;
        if (dut.pix_y == 0 && dy_q != 0) begin fn = fn + 1; if (fn == 1) ft0 = cyc; ftn = cyc; end
    end
    integer nwr = 0, errs = 0, i;
    // DDR2 model: frame buffer 0 (FB_BASE 0x01D00000 = unit 0x0E80000) captured; the overlay plane (0x01100000 = unit 0x0880000, 512 bytes a line)
    // answered: reads in order, 10 ui_clk apart, on c_rd_data with e_rd_valid
    localparam FW = 424, FH = 540;
    reg [15:0] fb [0:FW*FH-1];
    reg [127:0] ovm [0:FH*32-1];
    reg [7:0] ovb [0:FW*FH-1];
    reg [7:0] ovp [0:1023];
    reg [26:0] rq [0:63]; reg [5:0] rq_w = 0, rq_r = 0; reg [3:0] rlat = 0;
    reg [127:0] c_rd_data = 0; reg e_rd_valid = 0;
    integer k, fd, nrd = 0, xe, ye, nwr2 = 0;
    reg [15:0] p_border, p_band, p_clear, p_red, p_white;
    always @(posedge ui_clk) begin
        e_rdy <= $random;
        e_rd_valid <= 1'b0;
        if (e_en && e_rdy) begin
            if (e_cmd == 3'b000) begin
                nwr = nwr + 1;
                if (e_addr >= 27'h0A00000 && e_addr < 27'h0E00000) nwr2 = nwr2 + 1;
                // any of the four buffers (stride 0x100000 bytes = 0x80000 units): the newest pixels win
                if (e_addr >= 27'h0E80000 && e_addr < 27'h0E80000 + 4 * 27'h80000 && ((e_addr - 27'h0E80000) & 27'h7FFFF) < FW*FH)
                    for (k = 0; k < 8; k = k + 1) fb[((e_addr - 27'h0E80000) & 27'h7FFFF) + k] = e_wdf_data[16*k +: 16];
            end else if (e_cmd == 3'b001) begin
                rq[rq_w] <= e_addr; rq_w <= rq_w + 1; nrd = nrd + 1;
            end
        end
        if (rq_r != rq_w) begin
            rlat <= rlat + 1;
            if (rlat == 4'd9) begin
                rlat <= 0; rq_r <= rq_r + 1; e_rd_valid <= 1'b1;
                if (rq[rq_r] >= 27'h0880000 && rq[rq_r] < 27'h0880000 + FH*256) c_rd_data <= ovm[(rq[rq_r] - 27'h0880000) >> 3];
                else c_rd_data <= {8{16'hDEAD}};
            end
        end else rlat <= 0;
    end
    task dump; begin
        fd = $fopen("tb_core_fb0.ppm", "w"); $fwrite(fd, "P3\n%0d %0d\n255\n", FW, FH);
        for (k = 0; k < FW*FH; k = k + 1)
            if (fb[k] === 16'hxxxx) $fwrite(fd, "0 0 0\n");
            else $fwrite(fd, "%0d %0d %0d\n", {fb[k][15:11], 3'd0}, {fb[k][10:5], 2'd0}, {fb[k][4:0], 3'd0});
        $fclose(fd);
    end endtask
    function [15:0] px(input integer x, input integer y); px = fb[y * FW + x]; endfunction
    vectrex_core dut (
        .sys_clk(sys_clk), .sys_rst(1'b0), .cpu_clk(cpu_clk), .mclk(mclk), .vmode(vm), .reset_req(1'b0), .halt_req(1'b0), .halted(), .running(),
        .keys(64'd0), .joy1(5'd0), .joy2(5'd0), .restore(1'b0),
        .dma_req_tgl(dma_req_tgl), .dma_addr(dma_addr), .dma_we(dma_we), .dma_wdata(dma_wdata), .dma_done_tgl(dma_done_tgl), .dma_rdata(dma_rdata),
        .pix_color(), .pix_x(), .pix_y(), .audio_l(), .audio_r(),
        .cw_we(cw_we), .cw_re(cw_re), .cw_addr(cw_addr), .cw_wdata(cw_wdata), .cw_rdata(cw_rdata), .cw_ack(cw_ack), .cw_irq(),
        .px_we(), .px_re(), .px_rdata(8'd0), .px_ev_vsync(1'b0), .px_ev_flip(1'b0), .build(32'h12345678), .ddr_cal(64'd0),
        .dbg_re(1'b0), .dbg_addr(12'd0), .j_rdata(), .j_rvalid(),
        .ui_clk(ui_clk), .ui_rst(1'b0), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(), .e_wdf_wren(e_wdf_wren),
        .e_rd_valid(e_rd_valid), .c_rd_data(c_rd_data)
    );
    task wr(input [16:0] a, input [7:0] d); begin @(posedge cpu_clk); #1 cw_addr = a; cw_wdata = d; cw_we = 1; @(posedge cpu_clk); #1 cw_we = 0; repeat (2) @(posedge cpu_clk); end endtask
    task rd(input [16:0] a, output [7:0] d); begin @(posedge cpu_clk); #1 cw_addr = a; cw_re = 1; @(posedge cpu_clk); #1 cw_re = 0; @(posedge cpu_clk); d = cw_rdata; end endtask
    // one byte through the BASIC block of the ROM aperture: app offset o (0..0x1FFF) -> dma_addr 0x4000 + o
    task dma(input [12:0] o, input we, input [7:0] d, output [7:0] q);
        reg t; begin
            #1 dma_addr = 16'h4000 + o; dma_we = we; dma_wdata = d; t = dma_done_tgl; dma_req_tgl = ~dma_req_tgl;
            wait (dma_done_tgl != t); #20 q = dma_rdata;
        end endtask
    reg [7:0] q, id0, id1, id2, id3;
    function [7:0] bpat(input [15:0] a); bpat = a[7:0] ^ a[15:8] ^ 8'h5A; endfunction
    function [7:0] cpat(input [15:0] a); cpat = a[7:0] + 3 * a[15:8] + 8'h11; endfunction
    initial begin
        repeat (20) @(posedge cpu_clk);
        rd(17'h000, id0); rd(17'h001, id1); rd(17'h002, id2); rd(17'h003, id3);
        if ({id0, id1, id2, id3} != "VECX") begin $display("FAIL id %s", {id0, id1, id2, id3}); errs = errs + 1; end
        rd(17'h0A1, q); if (q != 8'h02) begin $display("FAIL cfg reset %02x", q); errs = errs + 1; end
        wr(17'h0A0, 8'h01);                       // reset hold
        // BIOS: 8 KB, WBHI 1, WBADD 0
        wr(17'h0A3, 8'h01); wr(17'h0A2, 8'h00);
        for (i = 0; i < 8192; i = i + 1) dma(i, 1, bpat(i), q);
        for (i = 0; i < 8192; i = i + 97) begin dma(i, 0, 0, q); if (q !== bpat(i)) begin errs = errs + 1; if (errs < 5) $display("FAIL bios %04x %02x", i, q); end end
        // cartridge: 16 KB in two 8 KB slots, WBHI 2, WBADD 0 / 0x20, with CTRL b2
        wr(17'h0A0, 8'h05); wr(17'h0A3, 8'h02);
        wr(17'h0A2, 8'h00); for (i = 0; i < 8192; i = i + 1) dma(i, 1, cpat(i), q);
        wr(17'h0A2, 8'h20); for (i = 0; i < 8192; i = i + 1) dma(i, 1, cpat(i + 8192), q);
        wr(17'h0A2, 8'h00); for (i = 0; i < 8192; i = i + 89) begin dma(i, 0, 0, q); if (q !== cpat(i)) begin errs = errs + 1; if (errs < 5) $display("FAIL cart %04x %02x", i, q); end end
        wr(17'h0A2, 8'h20); for (i = 0; i < 8192; i = i + 89) begin dma(i, 0, 0, q); if (q !== cpat(i + 8192)) begin errs = errs + 1; if (errs < 5) $display("FAIL cart hi %04x %02x", i, q); end end
        // the cart stub is written only while loading: write with b2 clear must not land
        wr(17'h0A0, 8'h01); wr(17'h0A2, 8'h00); dma(13'd5, 1, 8'hEE, q); dma(13'd5, 0, 0, q);
        if (q !== cpat(5)) begin $display("FAIL cart written outside load %02x", q); errs = errs + 1; end
        // the USB pad of player 1: button 3 (thrust in Mine Storm) and up
        wr(17'h0F4, 8'h41); wr(17'h0F5, 8'h00); repeat (10) @(posedge sys_clk);
        if (dut.btn1 !== 4'b0100 || dut.py1 !== 8'h7F) begin $display("FAIL pad1 btn %b pot_y %02x", dut.btn1, dut.py1); errs = errs + 1; end
        rd(17'h0F4, q); if (q != 8'h41) begin $display("FAIL pad1 read %02x", q); errs = errs + 1; end
        wr(17'h0F6, 8'h84); repeat (10) @(posedge sys_clk);
        if (dut.btn2 !== 4'b1000 || dut.px2 !== 8'h81) begin $display("FAIL pad2 btn %b pot_x %02x", dut.btn2, dut.px2); errs = errs + 1; end
        wr(17'h0F4, 8'h00); wr(17'h0F6, 8'h00);
        // the overlay: palette through WBHI 3 (entry * 4 + lane: base lo, base hi, gain lo, gain hi), the index plane into the DDR2 model
        wr(17'h0A3, 8'h03); wr(17'h0A2, 8'h00);
        dma(13'd4, 1, 8'h00, q); dma(13'd5, 1, 8'h20, q); dma(13'd6, 1, 8'h00, q); dma(13'd7, 1, 8'hF8, q);     // 1: a red filter (dim red print, red gain)
        dma(13'd8, 1, 8'h1F, q); dma(13'd9, 1, 8'h00, q); dma(13'd10, 1, 8'h00, q); dma(13'd11, 1, 8'h00, q);   // 2: opaque blue print (no gain)
        dma(13'd7, 0, 0, q); if (q !== 8'hF8) begin $display("FAIL palette read-back %02x", q); errs = errs + 1; end
        dma(13'd2, 0, 0, q); if (q !== 8'hBF) begin $display("FAIL palette entry 0 at power-up %02x", q); errs = errs + 1; end
        for (i = 0; i < FH * 32; i = i + 1) ovm[i] = 128'd0;
`ifdef OV_FILES
        // a real overlay as the app makes it (art_test: the 424 x 540 plane, the 1 KB palette), checked by eye in the dump, not by the checks below
        $readmemh("ov_plane.hex", ovb);
        $readmemh("ov_pal.hex", ovp);
        for (i = 0; i < FH; i = i + 1) for (k = 0; k < FW; k = k + 1) ovm[i * 32 + k / 16][8 * (k % 16) +: 8] = ovb[i * FW + k];
        for (i = 0; i < 1024; i = i + 1) dma(i, 1, ovp[i], q);
`else
        for (i = 0; i < FH; i = i + 1) for (k = 0; k < FW; k = k + 1)
            ovm[i * 32 + k / 16][8 * (k % 16) +: 8] = (k < 40) ? 8'd2 : (i >= 200 && i < 300) ? 8'd1 : 8'd0;
`endif
        wr(17'h0A5, 8'h01);                       // overlay on
        wr(17'h0A0, 8'h00);                       // run
        #40_000_000;                              // 40 ms: two frames and more
        rd(17'h0B0, id0); rd(17'h0B1, id1);
        $display("beam samples drawn %0d, DDR2 writes %0d, frames %0d", {id1, id0}, nwr, dut.frames);
        if ({id1, id0} == 0) begin $display("FAIL nothing drawn"); errs = errs + 1; end
        if (dut.frames < 2 || nwr < 53 * FH) begin $display("FAIL frame writer"); errs = errs + 1; end
        if (nrd < 27 * FH) begin $display("FAIL overlay reads %0d", nrd); errs = errs + 1; end
        if (dut.ov_late != 0) begin $display("FAIL overlay reads given up %0d", dut.ov_late); errs = errs + 1; end
        // the square's left edge: the first lit pixel of a row in the red band (y 250) and outside it (y 150)
        p_border = px(20, 100); p_band = px(200, 250); p_clear = px(200, 100);
        xe = 0; for (k = 45; k < 200 && xe == 0; k = k + 1) if (px(k, 250) != p_band) xe = k; p_red = px(xe, 250);
        ye = 0; for (k = 45; k < 200 && ye == 0; k = k + 1) if (px(k, 150) != 16'h0000) ye = k; p_white = px(ye, 150);
        $display("overlay reads %0d; border %04x, band %04x, clear %04x, edge in band x %0d %04x, edge outside x %0d %04x",
                 nrd, p_border, p_band, p_clear, xe, p_red, ye, p_white);
`ifndef OV_FILES
        if (p_border != 16'h001F || p_band != 16'h2000 || p_clear != 16'h0000) begin $display("FAIL overlay base colours"); errs = errs + 1; end
        if (p_red[10:5] != 0 || p_red[4:0] != 0 || p_red[15:11] < 5'd20) begin $display("FAIL the red filter does not tint the beam"); errs = errs + 1; end
        if (p_white[15:11] < 5'd20 || p_white[10:5] < 6'd40 || p_white[4:0] < 5'd20) begin $display("FAIL the clear beam is not white"); errs = errs + 1; end
`endif
        if (dut.fb_over != 0) begin $display("FAIL overruns %0d", dut.fb_over); errs = errs + 1; end
        // smooth vectors: VMODE b0, the second picture's frames (FB2_LATEST / FRAME2_SEQ), its writes from 0x01400000 (units 0x0A00000)
        wr(17'h0A5, 8'h00);                       // (no overlay plane in this model for the full-size picture)
        nwr2 = 0;
        wr(17'h0A6, 8'h01);
        #30_000_000;
        rd(17'h0D1, id0); rd(17'h0D0, id1); rd(17'h0D2, id2); rd(17'h0D3, id3);
        $display("smooth: frames %0d, latest %02x, render %0d x 1024 ui clocks, writes into its buffers %0d", id0, id1, {id3, id2}, nwr2);
        if (id0 < 1 || id1[7] != 1'b1 || nwr2 < 106 * 1080) begin $display("FAIL smooth picture"); errs = errs + 1; end
        rd(17'h0B4, id2); rd(17'h0B5, id3);
        if ({id3, id2} != 0) begin $display("FAIL strokes dropped %0d", {id3, id2}); errs = errs + 1; end
        wr(17'h0A6, 8'h00);
        // the idle raster follows VXMODE b6 (the app's "Video system"; the host's System Mode stays PAL, vmode 0, as the SNES): vi 0 = PAL 50 Hz 504 x 312, vi 1 = NTSC 60 Hz 501 x 263.
        // The frame period in sys_clk (dy wrap to wrap) within 0.05 % of 2016 x 312 / 2004 x 263 sys_clk, i.e. 50.12 / 59.82 Hz at the PAL clock (av_rgb.v HT4 for vmode 0)
        vm = 2'd0;
        for (vi = 0; vi < 2; vi = vi + 1) begin
            wr(17'h0A6, vi ? 8'h40 : 8'h00); #2_000_000; ry_max = 0; rx_max = 0; fn = 0; ft0 = 0; ftn = 0; #70_000_000;
            $display("idle raster %s: %0d dots x %0d lines", vi ? "NTSC 60" : "PAL 50", rx_max + 1, ry_max + 1);
            if (fn < 2) begin $display("FAIL idle raster %0d: no frame period", vi); errs = errs + 1; end
            else begin
                per = (ftn - ft0) / (fn - 1);                                   // sys_clk per frame
                nom = vi ? 527052 : 628992;
                $display("  frame %0d sys_clk (nominal %0d): %0d ppm; at the PAL clock %0d.%03d Hz", per, nom, (per - nom) * 1000000 / nom, 31527778 / per, (31527778 % per) * 1000 / per);
                if ((per - nom) * 2000 > nom || (nom - per) * 2000 > nom) begin $display("FAIL frame period %0d", vi); errs = errs + 1; end
            end
            if (rx_max != (vi ? 500 : 503) || ry_max != (vi ? 262 : 311)) begin $display("FAIL idle raster %0d", vi); errs = errs + 1; end
        end
        if (errs) begin $display("tb_core: FAILED (%0d)", errs); dump; $fatal(1); end else $display("tb_core: PASS");
        dump;
        $finish;
    end
endmodule
