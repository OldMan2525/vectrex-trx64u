// Bench: vectrex_strokes. A beam model draws (12 MHz samples, beam_ce every 2 or 3 of 32 MHz clocks): a square (4 strokes), a diagonal, a dot
// (the beam stands 40 samples), a blanked move, a dashed line (beam on/off), then a Timer 2 load ends the frame. Checks the records.
`timescale 1ns / 1ps
module tb_strokes;
    reg clk = 0; always #15.5 clk = ~clk;
    reg beam_ce = 0, beam_on = 0, t2 = 0;
    reg signed [19:0] bx = 0, by = 0;
    reg [7:0] bz = 8'h60;
    reg [1:0] r_list = 0; reg [9:0] r_idx = 0;
    wire [71:0] r_q; wire frame_tgl; wire [1:0] cur_list, prev_list; wire [10:0] cur_n, prev_n; wire [15:0] dropped, frames;
    vectrex_strokes dut (.clk(clk), .beam_ce(beam_ce), .beam_x(bx), .beam_y(by), .beam_z(bz), .beam_on(beam_on),
        .t2_reload(t2), .t2_period(16'h7530), .flip_v(1'b0), .flip_h(1'b0),
        .rclk(clk), .r_list(r_list), .r_idx(r_idx), .r_q(r_q),
        .frame_tgl(frame_tgl), .cur_list(cur_list), .prev_list(prev_list), .cur_n(cur_n), .prev_n(prev_n), .dropped(dropped), .frames(frames));
    integer gap = 0, errs = 0, i;
    task sample; begin
        @(posedge clk); #1 beam_ce = 1; @(posedge clk); #1 beam_ce = 0;
        gap = gap + 1; if (gap % 3 == 0) @(posedge clk);   // 2 or 3 clocks apart
    end endtask
    // move by (dx, dy) per sample for n samples, beam on/off
    task ramp(input integer dx, input integer dy, input integer n, input on); integer k; begin
        beam_on = on; for (k = 0; k < n; k = k + 1) begin bx = bx + dx; by = by + dy; sample; end
    end endtask
    task dwell(input integer n); integer k; begin beam_on = 1; for (k = 0; k < n; k = k + 1) sample; end endtask
    function integer px(input [13:0] v); px = v / 8; endfunction
    initial begin
        repeat (5) @(posedge clk);
        // square: corner (-100000, -100000), sides of 200000 in 1000 samples (200 a sample)
        bx = -100000; by = -100000;
        ramp(0, 200, 1000, 1); ramp(200, 0, 1000, 1); ramp(0, -200, 1000, 1); ramp(-200, 0, 1000, 1);
        // blanked move to the centre, a diagonal
        ramp(100, 100, 1000, 0);
        ramp(150, 90, 600, 1);
        // blanked, a dot (beam still 40 samples)
        ramp(-50, 0, 400, 0); dwell(40);
        beam_on = 0; sample;
        // dashed horizontal line: 10 samples on, 5 off, x 6
        for (i = 0; i < 6; i = i + 1) begin ramp(0, 120, 10, 1); ramp(0, 120, 5, 0); end
        beam_on = 0; repeat (5) sample;
        // the frame ends at the BIOS's Timer 2 load (after 10 ms)
        #11_000_000; @(posedge clk); #1 t2 = 1; @(posedge clk); #1 t2 = 0;
        repeat (20) @(posedge clk);
        $display("frames %0d, cur list %0d with %0d strokes, prev list %0d, dropped %0d", frames, cur_list, cur_n, prev_list, dropped);
        r_list = cur_list;
        for (i = 0; i < cur_n; i = i + 1) begin
            r_idx = i; @(posedge clk); @(posedge clk); #1;
            $display("  %2d: (%4d,%4d) -> (%4d,%4d) px  z %0d  n %0d", i, px(r_q[13:0]), px(r_q[27:14]), px(r_q[41:28]), px(r_q[55:42]), r_q[62:56], r_q[71:63]);
        end
        // 4 sides + diagonal + dot + 6 dashes = 12
        if (cur_n != 12) begin $display("FAIL: %0d strokes, want 12", cur_n); errs = errs + 1; end
        if (frames != 1) begin $display("FAIL: frames %0d", frames); errs = errs + 1; end
        if (errs) $display("tb_strokes: FAILED"); else $display("tb_strokes: PASS");
        $finish;
    end
endmodule
