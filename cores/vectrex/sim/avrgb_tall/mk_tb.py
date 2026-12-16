#!/usr/bin/env python3
"""Make the tall-picture bench from the tree's host/sim/avrgb/tb_avrgb.v (Alex's file is not modified):  mk_tb.py <tree> <out.v>
Edits (each must match exactly once, else stop): a 848 x 1080 picture (the Vectrex's alternative picture, id 3, BUF3) in the DDR2 model; the model's line
accumulator takes 2 .. 5 source lines a row (up to three extra lines, as the Vectrex copy of av_rgb.v) and checks that every source line is consumed;
phases 13 (50 Hz) and 14 (60 Hz), and 15 / 16 for the standard 424 x 540 picture, with the HDMI side running at 1:1, then the HDMI underrun count.
Side bars and HDMI black (PX_AVOPT 0x0AC, pix_layer.v / av_rgb.v of the Vectrex copy; run.sh takes pix_layer.v from the folder of the av_rgb.v under test):
the model's window is ph_nw clocks wide at ph_off (848 / 296 for a portrait source with b1 set, else 1440 / 0), phases 17 .. 19 check every sample with it (17: 424 x 540, 50 Hz,
18: 848 x 1080, 60 Hz, 19: the 960 x 540 menu with b1 set: unchanged), phases 20 .. 22 probe the HDMI side (requests to the DDR2, non-black pixels, A/V samples still checked)."""
import sys, os
tree, out = sys.argv[1], sys.argv[2]
t = open(os.path.join(tree, "host/sim/avrgb/tb_avrgb.v"), encoding="utf-8").read()

def r1(old, new):
    global t
    n = t.count(old)
    if n != 1:
        sys.exit("mk_tb: anchor matched %d times: %r" % (n, old[:60]))
    t = t.replace(old, new)

r1("    reg  [8:0]  pix_y = 0;\n", "    reg  [8:0]  pix_y = 0;\n    wire av_on_w; wire [23:0] hd_rgb; wire hd_de; integer hd_rq = 0, av_rq = 0, hd_nz = 0, hd_n = 0;\n")
r1(".vclk(sys_clk), .pix(4'd0), .px(10'd0), .py(9'd0), .v60(1'b0),", ".av_on(av_on_w), .vclk(sys_clk), .pix(4'd0), .px(10'd0), .py(9'd0), .v60(1'b0),")
r1(".rgb(), .de(), .hs(), .vs(), .cx(), .cy());", ".rgb(hd_rgb), .de(hd_de), .hs(), .vs(), .cx(), .cy());")
r1("    wire [7:0] r_o, g_o, b_o; wire syn_n, fb;\n", "    wire [7:0] r_o, g_o, b_o; wire syn_n, fb;\n    assign av_on_w = (r_mode == 2'd1 || r_mode == 2'd2);\n")
r1("BUF2 = 32'h480000;", "BUF2 = 32'h480000, BUF3 = 32'h580000, BUF4 = 32'h760000;")
r1("    reg [15:0] img2 [0:640*384-1];\n", "    reg [15:0] img2 [0:640*384-1];\n    reg [15:0] img3 [0:848*1080-1];                                  // the Vectrex's alternative picture: R = y[4:0], G = y[10:5], B = x[4:0]\n")
r1("    function [15:0] srcpix(", """    reg [15:0] img4 [0:424*540-1];                                    // the standard picture, 424 x 540 (overlay on or off: the geometry is the same), same pattern
    initial begin
        for (iy = 0; iy < 540; iy = iy + 1)
            for (ix = 0; ix < 424; ix = ix + 1) img4[iy * 424 + ix] = {iy[4:0], iy[10:5], ix[4:0]};
        for (iy = 0; iy < 540; iy = iy + 1)
            for (ix = 0; ix < 424; ix = ix + 8)
                mig.mem[(BUF4 + iy * 848 + ix * 2) >> 4] = {img4[iy*424+ix+7], img4[iy*424+ix+6], img4[iy*424+ix+5], img4[iy*424+ix+4],
                                                            img4[iy*424+ix+3], img4[iy*424+ix+2], img4[iy*424+ix+1], img4[iy*424+ix]};
    end
    initial begin
        for (iy = 0; iy < 1080; iy = iy + 1)
            for (ix = 0; ix < 848; ix = ix + 1) img3[iy * 848 + ix] = {iy[4:0], iy[10:5], ix[4:0]};
        for (iy = 0; iy < 1080; iy = iy + 1)
            for (ix = 0; ix < 848; ix = ix + 8)
                mig.mem[(BUF3 + iy * 1696 + ix * 2) >> 4] = {img3[iy*848+ix+7], img3[iy*848+ix+6], img3[iy*848+ix+5], img3[iy*848+ix+4],
                                                            img3[iy*848+ix+3], img3[iy*848+ix+2], img3[iy*848+ix+1], img3[iy*848+ix]};
    end
    function [15:0] srcpix(""")
r1("        e_fit = ph_60 ? 224 : 272;\n", """        e_fit = ph_60 ? 224 : 272;
        ph_nw = 1440; ph_off = 0;                                       // side bars: a portrait source (W < H) spread over 1080 W / H clocks, centred
        if (ph_avopt[1] && ph_w < ph_h) begin ph_nw = (ph_h < 800) ? 2 * ph_w : ph_w; if (ph_nw > 1440) ph_nw = 1440; ph_off = (1440 - ph_nw) / 2; end
""")
r1("integer ph_buf = 0,", "integer ph_nw = 1440, ph_off = 0, ph_avopt = 0;\n    integer ph_buf = 0,")
r1("xs = (t * ph_w) / 1440;", "xs = (t * ph_w) / ph_nw;")
r1("c >= e_ha0 && c < e_ha0 + 1440) begin\n                t = c - e_ha0;", "c >= e_ha0 + ph_off && c < e_ha0 + ph_off + ph_nw) begin\n                t = c - e_ha0 - ph_off;")
r1("        wr32(12'h080, 32'h03);\n", "        wr32(12'h0AC, ph_avopt);\n        wr32(12'h080, 32'h03);\n")
r1("    reg [31:0] st;\n", """    reg [31:0] st;
    always @(dut.rq_tgl) hd_rq = hd_rq + 1;                             // HDMI line requests to the DDR2 (pixel side), A/V requests: av_rgb's
    always @(a_rq_tgl) av_rq = av_rq + 1;
    always @(posedge pix_clk) if (hd_de) begin hd_n = hd_n + 1; if (hd_rgb != 24'd0) hd_nz = hd_nz + 1; end
""")
r1("srcpix = (bsel == 0) ?", "srcpix = (bsel == 4) ? img4[y * 424 + x] : (bsel == 3) ? img3[y * 848 + x] : (bsel == 0) ?")
r1("wr32(12'h084, (bsel == 0) ?", "wr32(12'h084, (bsel == 4) ? BUF4 : (bsel == 3) ? BUF3 : (bsel == 0) ?")
r1("""                e_vt = e_vacc + ph_h - 2 * e_rows; e_k3 = e_vt >= e_rows;
                e_y = e_y + 2 + e_k3; e_n3 = e_n3 + e_k3; e_vacc = e_k3 ? e_vt - e_rows : e_vt;
""", """                e_vt = e_vacc + ph_h - 2 * e_rows; e_k3 = 0;
                while (e_vt >= e_rows && e_k3 < 3) begin e_k3 = e_k3 + 1; e_vt = e_vt - e_rows; end   // 0 .. 3 extra lines
                e_y = e_y + 2 + e_k3; e_n3 = e_n3 + (e_k3 != 0); e_vacc = e_vt;
""")
r1("    end endtask\n    function [7:0] levl(", """        if (e_two && e_y != ph_h) begin errs = errs + 1; $display("FAIL model: the fit consumed %0d of %0d source lines", e_y, ph_h); end
    end endtask
    function [7:0] levl(""")
r1('if ($value$plusargs("only=%d", only)) hdmi_on = 0;', 'if ($value$plusargs("only=%d", only)) hdmi_on = (only >= 13);')
r1("        hdmi_on = 0;                                                           // the rest without",
   """        wr32(12'h0A8, {16'd1080, 16'd848});                                   // HDMI 1:1 for the 848 x 1080 picture
        r_std = 2'd1;
        if (go(13)) phase(13, 3, 848, 1080, 1696, 0, 312, 1, 0);                              // the alternative picture, 50 Hz: 4.0 source lines a row
        r_std = 2'd2;
        if (go(14)) phase(14, 3, 848, 1080, 1696, 1, 312, 1, 0);                              // 60 Hz: 4.8 lines a row
        wr32(12'h0A8, {16'd540, 16'd424});                                    // HDMI 1:1 for the 424 x 540 picture
        r_std = 2'd1;
        if (go(15)) phase(15, 4, 424, 540, 848, 0, 312, 1, 0);                                // the standard picture, 50 Hz: 270 rows, two lines a row
        r_std = 2'd2;
        if (go(16)) phase(16, 4, 424, 540, 848, 1, 312, 1, 0);                                // 60 Hz: fitted into 224 rows
        // side bars (PX_AVOPT b1): the window is 848 clocks at +296, black outside; the HDMI side stays on and must not disturb the A/V picture
        r_std = 2'd1; ph_avopt = 2;
        if (go(17)) phase(17, 4, 424, 540, 848, 0, 312, 1, 0);                                // 424 x 540, 50 Hz, side bars
        r_std = 2'd2;
        if (go(18)) begin wr32(12'h0A8, {16'd1080, 16'd848}); phase(18, 3, 848, 1080, 1696, 1, 312, 1, 0); end   // 848 x 1080, 60 Hz, side bars
        wr32(12'h0A8, {16'd540, 16'd424});
        r_std = 2'd1;
        if (go(19)) begin wr32(12'h0A8, {16'd1080, 16'd1920}); phase(19, 0, 960, 540, 1920, 0, 312, 1, 0); end   // the menu with the bit set: unchanged (landscape)
        // HDMI black (PX_AVOPT b0): 424 x 540 on both sides; the HDMI line requests and its non-black pixels are counted over a checked phase
        wr32(12'h0A8, {16'd540, 16'd424});
        ph_avopt = 0; hd_rq = 0; av_rq = 0; hd_nz = 0; hd_n = 0;
        if (go(20)) phase(20, 4, 424, 540, 848, 0, 312, 1, 0);                                // bit clear, analogue on: HDMI reads and shows the picture
        $display("probe 20 (b0 clear, analogue on):  HDMI requests %0d, HDMI non-black pixels %0d of %0d, A/V requests %0d", hd_rq, hd_nz, hd_n, av_rq);
        if (go(20) && (hd_rq == 0 || hd_nz == 0 || av_rq == 0)) begin errs = errs + 1; $display("FAIL probe 20: the HDMI side must read and show with b0 clear"); end
        ph_avopt = 1; hd_rq = 0; av_rq = 0; hd_nz = 0; hd_n = 0;
        if (go(21)) phase(21, 4, 424, 540, 848, 0, 312, 1, 0);                                // bit set, analogue on: no HDMI reads, black; the A/V samples as before (the phase checks them)
        $display("probe 21 (b0 set, analogue on):    HDMI requests %0d, HDMI non-black pixels %0d of %0d, A/V requests %0d", hd_rq, hd_nz, hd_n, av_rq);
        if (go(21) && (hd_rq != 0 || hd_nz != 0 || hd_n == 0 || av_rq == 0)) begin errs = errs + 1; $display("FAIL probe 21: the HDMI side must be black without reads while the analogue port shows the game"); end
        ph_avopt = 1; hd_rq = 0; av_rq = 0; hd_nz = 0; hd_n = 0;
        if (go(22)) phase(22, 4, 424, 540, 848, 0, 312, 0, 0);                                // bit set, analogue OFF: HDMI as with b0 clear
        $display("probe 22 (b0 set, analogue off):   HDMI requests %0d, HDMI non-black pixels %0d of %0d, A/V requests %0d", hd_rq, hd_nz, hd_n, av_rq);
        if (go(22) && (hd_rq == 0 || hd_nz == 0)) begin errs = errs + 1; $display("FAIL probe 22: the HDMI side must show with the analogue port off"); end
        ph_avopt = 1; hd_rq = 0; av_rq = 0; hd_nz = 0; hd_n = 0;
        r_mode = 2'd1;
        if (go(23)) begin wr32(12'h0A8, {16'd1080, 16'd1920}); phase(23, 0, 960, 540, 1920, 0, 312, 1, 0); end    // bit set, analogue on, the 960 x 540 menu: HDMI keeps showing it
        $display("probe 23 (b0 set, analogue on, landscape menu): HDMI requests %0d, HDMI non-black pixels %0d of %0d, A/V requests %0d", hd_rq, hd_nz, hd_n, av_rq);
        if (go(23) && (hd_rq == 0 || hd_nz == 0)) begin errs = errs + 1; $display("FAIL probe 23: the menu must stay on HDMI"); end
        ph_avopt = 0;
        rd_status; $display("HDMI side after the 848x1080 phases: lines not shown for underrun %0d", st[15:8]); if (st[15:8] != 0) errs = errs + 1;
        hdmi_on = 0;                                                           // the rest without""")
open(out, "w", encoding="utf-8").write(t)
