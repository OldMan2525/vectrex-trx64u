#!/usr/bin/env python3
"""Regenerate the Vectrex LARGE core's own host copy (cores/vectrex/mono/host) from the fork's PET large core (the model).

  python3 cores/vectrex/tools/gen_mono.py [--ref <TRX64U-MultiCore checkout>] [--check]

Reads (read only) <ref>/cores/pet/mono/host and writes cores/vectrex/mono/host: Alex's rule 'Copies instead' (tools/check_large_copies.py),
so a host fix (here: release 0.3.0: T259 A/V port, T253 I2C fix) reaches this core by regenerating the copy from a newer tree, then rebuilding.
The copy = the PET copy plus
  overlay.v          the two $readmemh paths point into cores/vectrex/mono/host/mem/
  app_input.v, top.v, ultimate_sys.vhd   the T181 D2 hotkey mask (hk_mod_a, hk_mod_b, hk_mask; registers 0x60..0x6A) that host/ has and the PET copy lacks:
                     the Vectrex app (hk_defaults.h) writes it. Same text as host/ (checked identical against host/ of v0.3.0 d2c1aff7).
  hdmi_out.v         .r_std(av_std) (Picture rate) in place of the PET's av_v60 choice
  av_rgb.v           two-line source steps 2..5 lines a row (was 2..3): the 848x1080 alternative picture fits the window;
                     side bars: a portrait source is spread over 848 clocks (centred, black outside) when r_ctrl b4 is set
  pix_layer.v, hdmi_out.v   PX_AVOPT (0x0AC): b0 HDMI black (no DDR2 reads) while the A/V port is on and the shown picture is portrait, b1 side bars (-> av_ctrl b4)
  FROM               documents this
Every regex edit must match EXACTLY once or the script stops. --check regenerates into a temp dir and diffs the whole folder against the tree.
"""
import argparse, filecmp, os, re, shutil, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
VX = os.path.normpath(os.path.join(HERE, ".."))


def rd(p):
    with open(p, encoding="utf-8", newline="") as f:
        return f.read()


def wr(p, t):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(t)


def after1(t, anchor, new, what):
    """insert `new` right after the one occurrence of `anchor`"""
    n = t.count(anchor)
    if n != 1:
        sys.exit("gen_mono: %s: anchor matched %d times (need exactly 1): %r" % (what, n, anchor[:70]))
    i = t.index(anchor) + len(anchor)
    return t[:i] + new + t[i:]


def repl1(t, old, new, what):
    n = t.count(old)
    if n != 1:
        sys.exit("gen_mono: %s: text matched %d times (need exactly 1): %r" % (what, n, old[:70]))
    return t.replace(old, new)


def edit_overlay(t):
    n = t.count("../cores/pet/mono/host/mem/")
    if n != 2:
        sys.exit("gen_mono: overlay.v: expected 2 $readmemh paths into cores/pet, found %d" % n)
    return t.replace("../cores/pet/mono/host/mem/", "../cores/vectrex/mono/host/mem/")


def edit_app_input(t):
    t = after1(t, "    input  wire        app_restore, app_reset, app_freeze,\n",
               "    // T181 D2 (app clock, quasi static): modifier A/B = {used, 7-bit key: 0-63 matrix, 64 RESTORE}\n"
               "    // and the action-key mask {RESTORE, 64 keys}; modifier A unused = the feature is off\n"
               "    input  wire  [7:0] hk_mod_a, hk_mod_b,\n"
               "    input  wire [64:0] hk_mask,\n", "app_input.v ports")
    t = repl1(t, "    assign keys    = (ovl_own ? 64'd0 : phys_keys) | s2[63:0];\n",
              """    // T181 D2: the mask hides physical action keys (and a physical RESTORE) from the core while
    // every used modifier key is physically down; the modifier keys themselves are not
    // masked by this logic (the app writes action keys only). A hidden key stays hidden until
    // it is physically released, so releasing the modifier first does not show the core a
    // press. The app's own keys (s2) and the app's reads of the physical keys are unchanged.
    (* ASYNC_REG = "TRUE" *) reg [80:0] h1 = 81'd0, h2 = 81'd0;
    always @(posedge clk) begin
        h1 <= {hk_mask, hk_mod_b, hk_mod_a};
        h2 <= h1;
    end
    wire [7:0]  ma = h2[7:0], mb = h2[15:8];
    wire [64:0] mask = h2[80:16];
    wire [64:0] phys_all = {phys_restore, phys_keys};
    wire [127:0] phys_x = {63'd0, phys_all};         // an index above 64 reads as up
    wire        a_down = ma[7] & phys_x[ma[6:0]];
    wire        b_down = ~mb[7] | phys_x[mb[6:0]];
    wire        mod_down = a_down & b_down;
    reg  [64:0] hid = 65'd0;
    wire [64:0] hid_now = mask & phys_all & ({65{mod_down}} | hid);
    always @(posedge clk) hid <= hid_now;
    wire [64:0] vis = phys_all & ~hid_now;
    assign keys    = (ovl_own ? 64'd0 : vis[63:0]) | s2[63:0];
""", "app_input.v keys")
    t = repl1(t, "    assign restore = phys_restore | s2[74];\n", "    assign restore = vis[64] | s2[74];\n", "app_input.v restore")
    return t


def edit_top(t):
    t = after1(t, "    wire  [7:0] tone_sel;               // T189, cpu_clk, quasi static: 0 Flat, 1 Bass boost, 2 Treble boost\n",
               "    wire  [7:0] hk_mod_a, hk_mod_b;     // T181 D2 (cpu_clk, quasi static): modifier keys, action-key mask\n"
               "    wire [64:0] hk_mask;\n", "top.v wires")
    t = after1(t, "        .mix_l(mix_l), .mix_r(mix_r), .mix_spk(mix_spk), .master_vol(master_vol), .tone_sel(tone_sel),\n",
               "        .hk_mod_a(hk_mod_a), .hk_mod_b(hk_mod_b), .hk_mask(hk_mask),\n", "top.v ultimate_sys connection")
    t = after1(t, "        .app_restore(app_restore), .app_reset(app_reset), .app_freeze(app_freeze),\n",
               "        .hk_mod_a(hk_mod_a), .hk_mod_b(hk_mod_b), .hk_mask(hk_mask),\n", "top.v app_input connection")
    return t


def edit_sys(t):
    t = after1(t, "    tone_sel        : out std_logic_vector(7 downto 0);\n",
               "    -- T181 D2 hotkey mask (0x10100560..0x1010056A, byte writes, write only): modifier A/B\n"
               "    -- (b7 = used, b6..0 = key 0-63 or 64 = RESTORE) and the action-key mask (bytes 0-7 =\n"
               "    -- bit col*8+row as MATRIX_KEYB, 0x6A b0 = RESTORE); consumed by app_input.v\n"
               "    hk_mod_a        : out std_logic_vector(7 downto 0);\n"
               "    hk_mod_b        : out std_logic_vector(7 downto 0);\n"
               "    hk_mask         : out std_logic_vector(64 downto 0);\n", "ultimate_sys ports")
    t = after1(t, '    signal spk_gain     : t_gains := (others => X"00");\n',
               '    signal hk_mod_a_i   : std_logic_vector(7 downto 0) := X"00";   -- T181 D2, off until the app writes it\n'
               '    signal hk_mod_b_i   : std_logic_vector(7 downto 0) := X"00";\n'
               "    signal hk_mask_i    : std_logic_vector(64 downto 0) := (others => '0');\n", "ultimate_sys signals")
    t = after1(t, '                when X"51" => tone_sel_i <= io_req.data;\n',
               '                when X"60" => hk_mod_a_i <= io_req.data;\n'
               '                when X"61" => hk_mod_b_i <= io_req.data;\n'
               '                when X"62" => hk_mask_i(7 downto 0)   <= io_req.data;\n'
               '                when X"63" => hk_mask_i(15 downto 8)  <= io_req.data;\n'
               '                when X"64" => hk_mask_i(23 downto 16) <= io_req.data;\n'
               '                when X"65" => hk_mask_i(31 downto 24) <= io_req.data;\n'
               '                when X"66" => hk_mask_i(39 downto 32) <= io_req.data;\n'
               '                when X"67" => hk_mask_i(47 downto 40) <= io_req.data;\n'
               '                when X"68" => hk_mask_i(55 downto 48) <= io_req.data;\n'
               '                when X"69" => hk_mask_i(63 downto 56) <= io_req.data;\n'
               '                when X"6A" => hk_mask_i(64) <= io_req.data(0);\n', "ultimate_sys register write")
    t = after1(t, "                app_keys_i <= (others => '0');\n",
               '                hk_mod_a_i <= X"00";\n'
               '                hk_mod_b_i <= X"00";\n'
               "                hk_mask_i <= (others => '0');\n", "ultimate_sys reset")
    t = after1(t, "    tone_sel <= tone_sel_i;\n",
               "    hk_mod_a <= hk_mod_a_i;\n    hk_mod_b <= hk_mod_b_i;\n    hk_mask  <= hk_mask_i;\n", "ultimate_sys outputs")
    return t


def edit_hdmi_out(t):
    # the analogue picture follows the host's Picture rate (0x4F0A b3:2, av_std) as the generic host/hdmi_out.v does; the PET copy takes it from the
    # machine's 60 Hz setting (av_v60). The Vectrex's layer 2 ties av_v60 to 0, so the port stays but is unused in this copy.
    t = repl1(t, ".r_std(av_v60 ? 2'd2 : 2'd1)", ".r_std(av_std)", "hdmi_out.v r_std")
    t = repl1(t, "        .vclk(sys_clk), .pix(pix_color), .px(pix_x), .py(pix_y), .v60(v60),\n", "        .av_on(av_mode == 2'd1 || av_mode == 2'd2),\n        .vclk(sys_clk), .pix(pix_color), .px(pix_x), .py(pix_y), .v60(v60),\n", "hdmi_out.v av_on")
    t = repl1(t, "    wire _unused_av_std = &{1'b0, av_std};\n",
              "    // Vectrex copy (gen_mono.py): av_std now drives r_std; av_v60 (tied 0 by this core's layer 2) is unused here\n"
              "    wire _unused_av_v60 = &{1'b0, av_v60};\n", "hdmi_out.v unused")
    return t


def edit_av_rgb(t):
    # the two-line source steps 2 .. 5 lines a row (PET: 2 or 3): the Vectrex's alternative picture is 848 x 1080 = 4.0 x 272 (50 Hz) / 4.8 x 224 (60 Hz)
    t = repl1(t, "    wire        k3   = f_two && (vt >= {3'b000, f_rows});\n",
              "    wire [11:0] r1   = {3'b000, f_rows};                  // Vectrex copy: up to three extra lines a row, vacc < f_rows after each row\n"
              "    wire [11:0] r2   = {2'b00, f_rows, 1'b0};\n"
              "    wire [11:0] r3   = r1 + r2;\n"
              "    wire        x1   = f_two && (vt >= r1);\n"
              "    wire        x2   = f_two && (vt >= r2);\n"
              "    wire        x3   = f_two && (vt >= r3);\n"
              "    wire [11:0] vsub = (x1 ? r1 : 12'd0) + (x2 ? r1 : 12'd0) + (x3 ? r1 : 12'd0);\n", "av_rgb.v k3")
    t = repl1(t, " + (k3 ? st16 : 23'd0);\n",
              " + (x1 ? st16 : 23'd0) + (x2 ? st16 : 23'd0) + (x3 ? st16 : 23'd0);\n", "av_rgb.v la")
    t = repl1(t, "if (f_two) vacc <= k3 ? vt - {3'b000, f_rows} : vt;", "if (f_two) vacc <= vt - vsub;", "av_rgb.v vacc")
    # side bars (r_ctrl b4, set by pix_layer.v from PX_AVOPT b1): a portrait picture (W < H, the Vectrex's 424 x 540 / 848 x 1080) is spread over f_nw
    # clocks instead of 1440, centred, black outside: the same shape as on a 16:9 HDMI picture shown on a 4:3 screen (1440 clocks = 4:3 width x 1.0 of the shown rows;
    # width = 3/4 x W / H x 1440 = 1080 W / H = 848 clocks for both pictures). The menu (landscape) and stretched (b4 = 0) keep the 1440 window.
    t = after1(t, "    reg [26:4] f_show = 23'd0;\n",
               "    reg [11:0] f_nw = 12'd1440, f_off = 12'd0;            // Vectrex copy: the window's width and its offset from HA0 (side bars)\n"
               "    wire        sb_n   = c_ctrl[4] && {1'b0, c_w} < c_h;   // side bars: portrait source only\n"
               "    wire [11:0] nsw_r  = (c_h < 11'd800) ? {1'b0, c_w, 1'b0} : {2'b00, c_w};     // 1080 W / H for H = 540 (2 W) and H = 1080 (W)\n"
               "    wire [11:0] nsw    = (nsw_r > 12'd1440) ? 12'd1440 : nsw_r;\n"
               "    reg [11:0]  ha_cmp = 12'd417;\n"
               "    always @(posedge clk) ha_cmp <= HA0 + f_off - 12'd1;\n", "av_rgb.v side bars regs")
    t = after1(t, "        f_show <= c_show;\n",
               "        f_nw   <= sb_n ? nsw : 12'd1440;\n"
               "        f_off  <= sb_n ? (12'd1440 - nsw) >> 1 : 12'd0;\n", "av_rgb.v side bars frame")
    t = repl1(t, "        if (hc == HA0 - 12'd1) begin\n", "        if (hc == ha_cmp) begin\n", "av_rgb.v ha")
    t = repl1(t, "hacc <= 12'd0; hcnt <= NW - 12'd1;", "hacc <= 12'd0; hcnt <= f_nw - 12'd1;", "av_rgb.v hcnt")
    t = repl1(t, "if (hsum >= NW) begin hacc <= hsum - NW;", "if (hsum >= f_nw) begin hacc <= hsum - f_nw;", "av_rgb.v hsum")
    return t


def edit_pix_layer(t):
    # PX_AVOPT (0x0AC, write only, page 6): b0 HDMI black while the analogue port shows the game's (portrait) picture; b1 side bars (av_ctrl b4, av_rgb.v)
    t = after1(t, "    input  wire         vclk,\n",
               "    input  wire         av_on,                  // Vectrex copy: the A/V port is on (mode RGB or S-Video; clk_sys, quasi static), for PX_AVOPT b0\n", "pix_layer.v port")
    t = after1(t, "    reg [6:0]  r_ctrl = 7'h22;\n",
               "    reg [1:0]  r_avopt = 2'd0;         // Vectrex copy, PX_AVOPT: b0 HDMI black in game while the analogue port is on, b1 side bars on the analogue picture\n", "pix_layer.v r_avopt")
    t = repl1(t, "    assign av_ctrl = r_ctrl; assign av_w = r_w;",
              "    assign av_ctrl = {r_ctrl[6:5], r_avopt[1], r_ctrl[3:0]};      // Vectrex copy: b4 (unused by the layer, 'the old scale') = side bars for av_rgb.v\n    assign av_w = r_w;", "pix_layer.v av_ctrl")
    t = after1(t, "                12'h0A0: r_key        <= wv[16:0];\n",
               "                12'h0AC: r_avopt      <= wv[1:0];\n", "pix_layer.v write")
    t = after1(t, "    reg [6:0]  c_ctrl = 7'h22;\n",
               "    reg        c_avopt0 = 1'b0;         // Vectrex copy: PX_AVOPT b0, taken with the other settings\n"
               "    (* ASYNC_REG = \"TRUE\" *) reg [1:0] s_avon = 2'd0;\n"
               "    always @(posedge clk) s_avon <= {s_avon[0], av_on};\n"
               "    reg        f_hoff = 1'b0;           // the frame's: HDMI shows black and asks the DDR2 for nothing\n", "pix_layer.v c_avopt0")
    t = repl1(t, "            c_ctrl <= r_ctrl; c_w <= r_w; c_h <= r_h; c_stride <= r_stride;\n",
              "            c_ctrl <= r_ctrl; c_w <= r_w; c_h <= r_h; c_stride <= r_stride; c_avopt0 <= r_avopt[0];\n", "pix_layer.v copy")
    # HDMI off only for the game's picture (portrait: the Vectrex's 424 x 540 / 848 x 1080); the host's menu (960 x 540 and the like) is landscape and stays on HDMI
    t = repl1(t, "    wire       en_new = c_ctrl[0] && (c_ctrl[3:1] == 3'd1 || fmt2_new) && ",
              "    wire       hoff_new = c_avopt0 && s_avon[1] && c_w < c_h;   // Vectrex copy: analogue on, the shown picture is portrait (the game; the menu is landscape)\n"
              "    wire       en_new = !hoff_new && c_ctrl[0] && (c_ctrl[3:1] == 3'd1 || fmt2_new) && ", "pix_layer.v en_new")
    t = repl1(t, "            f_en   <= en_new;\n", "            f_en   <= en_new;\n            f_hoff <= hoff_new;\n", "pix_layer.v f_hoff")
    t = repl1(t, "            rgb[8*i +: 8] <= on8_ ? vrgb[8][8*i +: 8] + p8[i][15:8] : vrgb[8][8*i +: 8];",
              "            rgb[8*i +: 8] <= f_hoff ? 8'd0 : on8_ ? vrgb[8][8*i +: 8] + p8[i][15:8] : vrgb[8][8*i +: 8];", "pix_layer.v black")
    return t


EDITS = {"overlay.v": edit_overlay, "app_input.v": edit_app_input, "top.v": edit_top, "ultimate_sys.vhd": edit_sys,
         "hdmi_out.v": edit_hdmi_out, "av_rgb.v": edit_av_rgb, "pix_layer.v": edit_pix_layer}


def build(ref, out):
    src = os.path.join(ref, "cores/pet/mono/host")
    if not os.path.isdir(src):
        sys.exit("gen_mono: %s not found (--ref must be a TRX64U-MultiCore tree)" % src)
    dst = os.path.join(out, "mono/host")
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst)
    for name, fn in EDITS.items():
        wr(os.path.join(dst, name), fn(rd(os.path.join(src, name))))
    files = sorted(os.path.relpath(os.path.join(r, f), dst) for r, _, fs in os.walk(dst) for f in fs if f != "FROM")
    frm = rd(os.path.join(src, "FROM"))
    frm = frm[:frm.index("Files:")] if "Files:" in frm else frm
    frm = ("Copy of the host files cores/vectrex/mono/build_mono.tcl reads, made by cores/vectrex/tools/gen_mono.py (overlay layout: the copy is regenerated from the\n"
           "fork's tree it is built in, so a host fix in that tree reaches this core by running the script again).\n"
           "It is a copy of cores/pet/mono/host/ of that tree plus these edits:\n"
           "- overlay.v: the two $readmemh paths point into this folder (mem/);\n"
           "- app_input.v, top.v, ultimate_sys.vhd: the T181 D2 hotkey mask (hk_mod_a, hk_mod_b, hk_mask, registers 0x60..0x6A, byte writes), as host/ has it; the\n"
           "  Vectrex app writes it (hk_defaults.h). The PET copy lacks it.\n"
           "- hdmi_out.v: .r_std(av_std), the host's Picture rate (0x4F0A b3:2; 0 follows pix_y, which this core's raster makes 50 Hz), as the generic host/hdmi_out.v; av_v60 stays, unused;\n"
           "- av_rgb.v: a two-line source steps 2 .. 5 lines a row (x1..x3) instead of 2 or 3: the alternative picture 848 x 1080 needs 4.0 (50 Hz) / 4.8 (60 Hz) lines a row.\n"
           "- pix_layer.v (+ hdmi_out.v: .av_on): PX_AVOPT, write only at 0x0AC of page 6: b0 = the HDMI side shows black and asks the DDR2 for nothing while the A/V port is on (RGB / S-Video) and the shown\n"
           "  picture is portrait (W < H: the game; the host menu is landscape); b1 = side bars, passed to av_rgb.v as av_ctrl b4 (bit 4 of PX_CTRL, unused by the layer, is replaced on that path only);\n"
           "- av_rgb.v also: with r_ctrl b4 and a portrait source the picture is spread over 1080 W / H = 848 clocks instead of 1440, centred (f_nw, f_off, ha_cmp), black outside.\n"
           "Host 0.3.0: the PET copy carries T253 (the P7 keyboard scan) and the T259 A/V port (av_rgb.v, AVID_* ports in top.v, av_v60 from layer 2 = layer2_extra in\n"
           "mono/core.toml; hdmi_out.v, pix_layer.v, mode_req.v, overlay.v, hdmi_enc/packet_picker.sv); this copy has them unchanged. The Vectrex's layer 2 ties av_v60 to 0 (50 Hz).\n\n"
           "--- the PET copy's FROM ---\n" + frm + "Files:\n" + "\n".join(files) + "\n")
    wr(os.path.join(dst, "FROM"), frm)
    return files


def same_tree(a, b):
    la = sorted(os.path.relpath(os.path.join(r, f), a) for r, _, fs in os.walk(a) for f in fs)
    lb = sorted(os.path.relpath(os.path.join(r, f), b) for r, _, fs in os.walk(b) for f in fs)
    if la != lb:
        return "file lists differ: %s" % sorted(set(la) ^ set(lb))[:6]
    for rel in la:
        if not filecmp.cmp(os.path.join(a, rel), os.path.join(b, rel), shallow=False):
            return "%s differs" % rel
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", default=os.path.expanduser(os.environ.get("TRX_TREE", ".")))
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--out", default=VX, help="(testing) write into this folder instead of cores/vectrex")
    a = ap.parse_args()
    if a.check:
        tmp = tempfile.mkdtemp()
        build(a.ref, tmp)
        bad = same_tree(os.path.join(tmp, "mono/host"), os.path.join(a.out, "mono/host"))
        shutil.rmtree(tmp)
        if bad:
            sys.exit("gen_mono --check: %s" % bad)
        print("gen_mono --check: identical")
    else:
        files = build(a.ref, a.out)
        print("gen_mono: wrote mono/host (%d files + FROM)" % len(files))


if __name__ == "__main__":
    main()
