#!/usr/bin/env python3
"""The bench's DDR2: the REAL command queue and issue logic of ddr2_lean.v (closed page, bank timers, bus turn-around, refresh), its PLL, PHY and calibration
replaced by a memory array.  mk_lean.py <ddr2_lean.v> <out.v>.  Every edit must match exactly once, else stop."""
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
t = t[:t.index("// One byte lane's read path")]                # only the module ddr2_lean

def cut(a, b, new, what):
    global t
    if t.count(a) != 1: sys.exit("mk_lean: %s: start matched %d times" % (what, t.count(a)))
    i = t.index(a)
    j = t.find(b, i)
    if j < 0: sys.exit("mk_lean: %s: no end" % what)
    t = t[:i] + new + t[j:]

def r1(a, b):
    global t
    if t.count(a) != 1: sys.exit("mk_lean: matched %d times: %r" % (t.count(a), a[:60]))
    t = t.replace(a, b)

cut("    wire pll_fb, pll_300", "    // ---- register block ---", "    assign ui_clk = sys_clk_i;\n    reg [4:0] rst_cnt = 5'd0; reg rst = 1'b1; wire idc_rdy = 1'b1, pll_locked = 1'b1;\n"
    "    always @(posedge ui_clk) if (rst_cnt != 5'd31) rst_cnt <= rst_cnt + 5'd1; else rst <= 1'b0;\n    assign ui_clk_sync_rst = rst;\n\n", "pll")
r1("reg        ck_en = 1'b0, odt_on = 1'b0, ref_en = 1'b0, cke_on = 1'b0, calib_done = 1'b0;", "reg        ck_en = 1'b1, odt_on = 1'b1, ref_en = 1'b1, cke_on = 1'b1, calib_done = 1'b1;")
r1("reg [2:0]  dly0 = 3'd2, dly1 = 3'd2;", "reg [2:0]  dly0 = `LEAN_DLY, dly1 = `LEAN_DLY;")
cut("    // ---- PHY ----", "    // ---- DQS capture", """    // ---- the memory (bench)
    reg [127:0] mem [0:(1<<23)-1] /*verilator public*/;
    wire [22:0] m_a = q0_a[25:3];
    wire [127:0] m_wd = w_cptr ? wd_e1 : wd_e0; wire [15:0] m_wm = w_cptr ? wm_e1 : wm_e0;
    reg [127:0] rp [0:15]; reg rd_valid = 1'b0; reg [127:0] rd_q; integer mi;
    wire [2:0] dmax = dly0;
    always @(posedge ui_clk) begin
        rp[0] <= mem[m_a];
        for (mi = 1; mi < 16; mi = mi + 1) rp[mi] <= rp[mi-1];
        rd_valid <= rdp[C0 + 2 + dmax] && !rst;
        rd_q <= rp[C0 + 2 + dmax];
        if (do_acc && !h_rd) for (mi = 0; mi < 16; mi = mi + 1) if (!m_wm[mi]) mem[m_a][8*mi +: 8] <= m_wd[8*mi +: 8];
    end
    assign app_rd_data = rd_q; assign app_rd_data_valid = rd_valid; assign app_rd_data_end = rd_valid;
    wire [7:0] rd_dqs0 = 8'd0, rd_dqs1 = 8'd0;

""", "phy")
open(sys.argv[2], "w", encoding="utf-8").write("`ifndef LEAN_DLY\n`define LEAN_DLY 3'd2\n`endif\n" + t)
