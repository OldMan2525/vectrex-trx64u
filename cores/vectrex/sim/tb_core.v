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
    integer nwr = 0, errs = 0, i;
    reg [15:0] fb [0:240*320-1];
    integer k, fd, px;
    always @(posedge ui_clk) begin
        e_rdy <= $random;
        if (e_en && e_rdy) begin
            nwr = nwr + 1;
            // buffer 0 at FB_BASE 0x01D00000 (16-bit units: 0x00E80000)
            if (e_addr >= 27'h0E80000 && e_addr < 27'h0E80000 + 240*320)
                for (k = 0; k < 8; k = k + 1) fb[e_addr - 27'h0E80000 + k] = e_wdf_data[16*k +: 16];
        end
    end
    task dump; begin
        fd = $fopen("tb_core_fb0.pgm", "w"); $fwrite(fd, "P2\n240 320\n63\n");
        for (k = 0; k < 240*320; k = k + 1) begin px = (fb[k] === 16'hxxxx) ? 0 : fb[k][10:5]; $fwrite(fd, "%0d\n", px); end
        $fclose(fd);
    end endtask
    vectrex_core dut (
        .sys_clk(sys_clk), .sys_rst(1'b0), .cpu_clk(cpu_clk), .mclk(mclk), .vmode(2'd0), .reset_req(1'b0), .halt_req(1'b0), .halted(), .running(),
        .keys(64'd0), .joy1(5'd0), .joy2(5'd0), .restore(1'b0),
        .dma_req_tgl(dma_req_tgl), .dma_addr(dma_addr), .dma_we(dma_we), .dma_wdata(dma_wdata), .dma_done_tgl(dma_done_tgl), .dma_rdata(dma_rdata),
        .pix_color(), .pix_x(), .pix_y(), .audio_l(), .audio_r(),
        .cw_we(cw_we), .cw_re(cw_re), .cw_addr(cw_addr), .cw_wdata(cw_wdata), .cw_rdata(cw_rdata), .cw_ack(cw_ack), .cw_irq(),
        .px_we(), .px_re(), .px_rdata(8'd0), .px_ev_vsync(1'b0), .px_ev_flip(1'b0), .build(32'h12345678), .ddr_cal(64'd0),
        .dbg_re(1'b0), .dbg_addr(12'd0), .j_rdata(), .j_rvalid(),
        .ui_clk(ui_clk), .ui_rst(1'b0), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(), .e_wdf_wren(e_wdf_wren)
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
        wr(17'h0A0, 8'h00);                       // run
        #12_000_000;                              // 12 ms: a few scans
        rd(17'h0B0, id0); rd(17'h0B1, id1);
        $display("beam samples drawn %0d, DDR2 writes %0d, frames %0d", {id1, id0}, nwr, dut.frames);
        if ({id1, id0} == 0) begin $display("FAIL nothing drawn"); errs = errs + 1; end
        if (dut.frames < 1 || nwr < 30 * 320) begin $display("FAIL frame writer"); errs = errs + 1; end
        if (dut.fb_over != 0) begin $display("FAIL overruns %0d", dut.fb_over); errs = errs + 1; end
        if (errs) begin $display("tb_core: FAILED (%0d)", errs); dump; $fatal(1); end else $display("tb_core: PASS");
        dump;
        $finish;
    end
endmodule
