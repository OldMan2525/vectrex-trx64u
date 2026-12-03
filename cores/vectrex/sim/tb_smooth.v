// Bench: the smooth path, vectrex_strokes + vectrex_smooth, with a DDR2 model (random e_rdy, reads in order 10 clocks later).
// A beam model draws one Vectrex frame of test shapes: a square, lines at 0..90 degrees, a 24-sided 'circle', dots of short and long dwell,
// a dashed line, a dim line; a Timer 2 load ends the frame. The renderer's 848 x 1080 picture is written to tb_smooth.ppm.
// +OVL: an overlay plane (ov_plane_full.hex, 848 x 1080 indices) and palette (ov_pal.hex) as the app would load them.
`timescale 1ns / 1ps
`ifndef GLOW
`define GLOW 4'h0
`endif
module tb_smooth;
    localparam [3:0] GLOW = `GLOW;
    reg sys = 0, ui = 0; always #15.5 sys = ~sys; always #6.67 ui = ~ui;
    reg beam_ce = 0, beam_on = 0, t2 = 0;
    reg signed [19:0] bx = 0, by = 0;
    reg [7:0] bz = 8'h60;
    wire [1:0] r_list; wire [9:0] r_idx; wire [71:0] r_q;
    wire ftgl; wire [1:0] cl, pl; wire [10:0] cn, pn; wire [15:0] dropped, frames;
    vectrex_strokes rec (.clk(sys), .beam_ce(beam_ce), .beam_x(bx), .beam_y(by), .beam_z(bz), .beam_on(beam_on),
        .t2_reload(t2), .t2_period(16'h7530), .flip_v(1'b0), .flip_h(1'b0),
        .rclk(ui), .r_list(r_list), .r_idx(r_idx), .r_q(r_q),
        .frame_tgl(ftgl), .cur_list(cl), .prev_list(pl), .cur_n(cn), .prev_n(pn), .dropped(dropped), .frames(frames));
    reg pal_we = 0; reg [9:0] pal_wa = 0; reg [7:0] pal_wd = 0; reg ov_on = 0;
    wire [7:0] latest, seq; wire done_tgl; wire [15:0] render_t;
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en; reg e_rdy = 0; wire [127:0] e_wdf_data; wire e_wdf_wren;
    reg e_rd_valid = 0; reg [127:0] c_rd_data = 0;
    vectrex_smooth dut (.clk(ui), .rst(1'b0), .enable(1'b1), .persist(2'd1), .ov_on(ov_on), .glow(GLOW),
        .fb_base(32'h01400000), .fb_stride(32'h00200000),
        .frame_tgl(ftgl), .cur_list(cl), .prev_list(pl), .cur_n(cn), .prev_n(pn), .r_list(r_list), .r_idx(r_idx), .r_q(r_q),
        .pal_clk(sys), .pal_we(pal_we), .pal_wa(pal_wa), .pal_wd(pal_wd),
        .latest(latest), .seq(seq), .done_tgl(done_tgl), .render_t(render_t),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(), .e_wdf_wren(e_wdf_wren),
        .e_rd_valid(e_rd_valid), .c_rd_data(c_rd_data));
    // DDR2 model: the four buffers (0x01400000 + n x 0x200000 = units 0xA00000 + n x 0x100000), the overlay plane (0x01200000 = units 0x900000, 512 a line)
    localparam FW = 848, FH = 1080;
    reg [15:0] fb [0:FW*FH-1];
    reg [7:0]  ovp [0:FW*FH-1];
    reg [7:0]  pal [0:1023];
    reg [26:0] rq [0:63]; reg [5:0] rqw = 0, rqr = 0; reg [3:0] rl = 0;
    integer k, nwr = 0, nrd = 0, fd, i, j;
    reg [26:0] off;
    always @(posedge ui) begin
        e_rdy <= ($random & 3) != 0;
        e_rd_valid <= 0;
        if (e_en && e_rdy) begin
            if (e_cmd == 3'b000) begin
                nwr = nwr + 1;
                off = (e_addr - 27'hA00000) & 27'hFFFFF;
                if (e_addr >= 27'hA00000 && off < FW*FH) for (k = 0; k < 8; k = k + 1) fb[off + k] = e_wdf_data[16*k +: 16];
            end else begin rq[rqw] <= e_addr; rqw <= rqw + 1; nrd = nrd + 1; end
        end
        if (rqr != rqw) begin
            rl <= rl + 1;
            if (rl == 9) begin
                rl <= 0; rqr <= rqr + 1; e_rd_valid <= 1;
                off = rq[rqr] - 27'h900000;                              // units: line = off / 512, byte = (off % 512) * 2
                for (k = 0; k < 16; k = k + 1) c_rd_data[8*k +: 8] <= ((off % 512) * 2 + k < FW) ? ovp[(off / 512) * FW + (off % 512) * 2 + k] : 8'd0;
            end
        end else rl <= 0;
    end
    // the beam model
    integer gap = 0;
    task sample; begin @(posedge sys); #1 beam_ce = 1; @(posedge sys); #1 beam_ce = 0; gap = gap + 1; if (gap % 3 == 0) @(posedge sys); end endtask
    task moveto(input integer x, input integer y); begin beam_on = 0; bx = x; by = y; sample; end endtask
    // a line to (x, y) in steps of about 150 units, beam on
    task lineto(input integer x, input integer y); integer n, s, x0, y0; begin
        x0 = bx; y0 = by; n = ((x - x0 < 0 ? x0 - x : x - x0) > (y - y0 < 0 ? y0 - y : y - y0) ? (x - x0 < 0 ? x0 - x : x - x0) : (y - y0 < 0 ? y0 - y : y - y0)) / 150 + 1;
        beam_on = 1;
        for (s = 1; s <= n; s = s + 1) begin bx = x0 + (x - x0) * s / n; by = y0 + (y - y0) * s / n; sample; end
    end endtask
    task dot(input integer x, input integer y, input integer n); integer s; begin moveto(x, y); beam_on = 1; for (s = 0; s < n; s = s + 1) sample; beam_on = 0; end endtask
    real a;
    task frame; begin
        bz = 8'h60;
        // square
        moveto(-150000, -100000); lineto(-150000, 100000); lineto(-50000, 100000); lineto(-50000, -100000); lineto(-150000, -100000);
        // a fan of lines from (0, -120000): 0 .. 90 degrees in 10 degree steps, 90000 long
        for (i = 0; i <= 9; i = i + 1) begin
            a = i * 10.0 * 3.14159265 / 180.0;
            moveto(20000, -120000); lineto(20000 + $rtoi(90000.0 * $sin(a)), -120000 + $rtoi(90000.0 * $cos(a)));
        end
        // a 24-sided circle, radius 40000, centre (100000, 60000)
        moveto(140000, 60000);
        for (i = 1; i <= 24; i = i + 1) begin a = i * 2.0 * 3.14159265 / 24.0; lineto(100000 + $rtoi(40000.0 * $cos(a)), 60000 + $rtoi(40000.0 * $sin(a))); end
        // dots: short and long dwell
        dot(60000, -120000, 4); dot(60000, -100000, 20); dot(60000, -80000, 60);
        // dashes (10 on, 6 off)
        moveto(-170000, -120000); beam_on = 1;
        for (i = 0; i < 12; i = i + 1) begin for (j = 0; j < 10; j = j + 1) begin by = by + 150; beam_on = 1; sample; end
                                            for (j = 0; j < 6; j = j + 1) begin by = by + 150; beam_on = 0; sample; end end
        // a dim line
        bz = 8'h30; moveto(160000, -120000); lineto(160000, 120000); bz = 8'h60;
        beam_on = 0; repeat (5) sample;
    end endtask
    initial begin
`ifdef OVL
        $readmemh("ov_plane_full.hex", ovp); $readmemh("ov_pal.hex", pal);
        for (i = 0; i < 1024; i = i + 1) begin @(posedge sys); #1 pal_we = 1; pal_wa = i; pal_wd = pal[i]; end
        @(posedge sys); #1 pal_we = 0; ov_on = 1;
`endif
        // frame 1 (then a Timer 2 load), frame 2 the same, then wait for the renderer
        frame; #9_000_000; @(posedge sys); #1 t2 = 1; @(posedge sys); #1 t2 = 0;
        frame; #9_000_000; @(posedge sys); #1 t2 = 1; @(posedge sys); #1 t2 = 0;
        wait (seq == 2);
        $display("strokes %0d (dropped %0d), frames rendered %0d, last render %0d x 1024 ui clocks (%0d us), DDR2 writes %0d, reads %0d",
                 cn, dropped, seq, render_t, render_t * 1024 * 1333 / 100000, nwr, nrd);
        fd = $fopen("tb_smooth.ppm", "w"); $fwrite(fd, "P3\n%0d %0d\n255\n", FW, FH);
        for (k = 0; k < FW*FH; k = k + 1)
            if (fb[k] === 16'hxxxx) $fwrite(fd, "40 0 40\n");
            else $fwrite(fd, "%0d %0d %0d\n", {fb[k][15:11], 3'd0}, {fb[k][10:5], 2'd0}, {fb[k][4:0], 3'd0});
        $fclose(fd);
        $display("tb_smooth: done");
        $finish;
    end
    initial begin #400_000_000; $display("tb_smooth: TIMEOUT (seq %0d)", seq); $finish; end
endmodule
