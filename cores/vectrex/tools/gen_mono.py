#!/usr/bin/env python3
"""Regenerate the Vectrex LARGE core's own host copy (cores/vectrex/mono/host) from the fork's PET large core (the model).

  python3 cores/vectrex/tools/gen_mono.py [--ref <TRX64U-MultiCore checkout>] [--check]

Reads (read only) cores/pet/mono/host of the tag v0.3.7 in the git repository <ref> (later releases have no PET in their tree; no host file a large core copies changed) and writes cores/vectrex/mono/host: Alex's rule 'Copies instead' (tools/check_large_copies.py),
so a host fix (here: release 0.3.0: T259 A/V port, T253 I2C fix) reaches this core by regenerating the copy from a newer tree, then rebuilding.
The copy = the PET copy plus
  overlay.v          the two $readmemh paths point into cores/vectrex/mono/host/mem/
  app_input.v, top.v, ultimate_sys.vhd   the T181 D2 hotkey mask (hk_mod_a, hk_mod_b, hk_mask; registers 0x60..0x6A) that host/ has and the PET copy lacks:
                     the Vectrex app (hk_defaults.h) writes it. Same text as host/ (checked identical against host/ of v0.3.0 d2c1aff7).
  hdmi_out.v         .r_std(av_std) (Picture rate) in place of the PET's av_v60 choice
  av_rgb.v           two-line source steps 2..5 lines a row (was 2..3): the 848x1080 alternative picture fits the window;
                     side bars: a portrait source is spread over 848 clocks (centred, black outside) when r_ctrl b4 is set
  pix_layer.v        PX_AVOPT (0x0AC) b1: side bars (-> av_ctrl b4); the DDR2 fetcher replaced by tools/host_edits/pix_fetch.v: HDMI lines go before A/V lines word by word, so HDMI
                     and the A/V port show the game together without a late HDMI line (sim/dual)
  ddr2_port.v, hdmi_out.v, top.v   v_first: mig_arb holds the core's engine (the smooth renderer) back while an HDMI line is read
  bootrom_pkg.vhd    host/bootrom_core_pkg.vhd, the cores' boot ROM (T320): with the PET copy's own a start with Core program = Flash hangs
  FROM               documents this
Every regex edit must match EXACTLY once or the script stops. --check regenerates into a temp dir and diffs the whole folder against the tree.
"""
import argparse, filecmp, hashlib, io, os, re, shutil, subprocess, sys, tarfile, tempfile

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
    t = repl1(t, "    wire         v_en, v_rdy, v_wdf_wren, v_rd_valid, v_urgent;\n", "    wire         v_en, v_rdy, v_wdf_wren, v_rd_valid, v_urgent, v_first;\n", "top.v v_first wire")
    t = repl1(t, "        .v_urgent(v_urgent),\n", "        .v_urgent(v_urgent), .v_first(v_first),\n", "top.v mig_arb v_first")
    t = repl1(t, ".v_rd_data_valid(v_rd_valid), .v_urgent(v_urgent),\n", ".v_rd_data_valid(v_rd_valid), .v_urgent(v_urgent), .v_first(v_first),\n", "top.v hdmi_out v_first")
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
    t = after1(t, "    output wire        v_urgent,\n",
               "    output wire        v_first,             // Vectrex copy: an HDMI line is being read, before the engine too (pix_layer.v)\n", "hdmi_out.v v_first port")
    t = repl1(t, ".v_rd_data_valid(v_rd_data_valid), .v_urgent(v_urgent),\n", ".v_rd_data_valid(v_rd_data_valid), .v_urgent(v_urgent), .v_first(v_first),\n", "hdmi_out.v v_first")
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


FETCH_SHA = "e23bad522be35321"      # sha256 (first 16) of the PET copy's fetcher that tools/host_edits/pix_fetch.v replaces: a host that changes it stops the script


def edit_pix_layer(t):
    # PX_AVOPT (0x0AC, write only, page 6): b1 side bars (av_ctrl b4, av_rgb.v). b0 (HDMI black while the analogue port is on, v0.3.3) is gone: both outputs show the game.
    t = after1(t, "    reg [6:0]  r_ctrl = 7'h22;\n",
               "    reg        r_sidebars = 1'b0;      // Vectrex copy, PX_AVOPT b1: side bars on the analogue picture\n", "pix_layer.v r_sidebars")
    t = repl1(t, "    assign av_ctrl = r_ctrl; assign av_w = r_w;",
              "    assign av_ctrl = {r_ctrl[6:5], r_sidebars, r_ctrl[3:0]};      // Vectrex copy: b4 (unused by the layer, 'the old scale') = side bars for av_rgb.v\n    assign av_w = r_w;", "pix_layer.v av_ctrl")
    t = after1(t, "                12'h0A0: r_key        <= wv[16:0];\n",
               "                12'h0AC: r_sidebars   <= wv[1];\n", "pix_layer.v write")
    # HDMI and A/V lines fetched side by side (the reason is in host_edits/pix_fetch.v)
    t = after1(t, "    output reg          v_urgent = 1'b0,\n",
               "    output wire         v_first,                // Vectrex copy: an HDMI line is being read (or an A/V request is late): before the engine too\n", "pix_layer.v v_first port")
    a, b = "    reg        nxt = 1'b0, run = 1'b0;\n", "    // ======================= still capture (vclk)"
    if t.count(a) != 1 or t.count(b) != 1:
        sys.exit("gen_mono: pix_layer.v: the fetcher's first line matched %d times, its end %d times" % (t.count(a), t.count(b)))
    i, j = t.index(a), t.index(b)
    sha = hashlib.sha256(t[i:j].encode()).hexdigest()[:16]
    if sha != FETCH_SHA:
        sys.exit("gen_mono: pix_layer.v: the host's DDR2 fetcher changed (sha256 %s, expected %s): compare it with tools/host_edits/pix_fetch.v before taking it" % (sha, FETCH_SHA))
    return t[:i] + rd(os.path.join(HERE, "host_edits/pix_fetch.v")) + t[j:]


def edit_ddr2_port(t):
    # mig_arb: v_first holds the core's engine back while an HDMI line is read, also in the clocks the video client waits for room (rq_n = V_READS), so no write splits the burst
    t = after1(t, "    input  wire         v_urgent,           // before the pair, not only in turn\n",
               "    input  wire         v_first,            // Vectrex copy: before the engine\n", "ddr2_port.v v_first port")
    return repl1(t, "e_en && !(v_ok && v_urgent);", "e_en && !(v_en && v_first);", "ddr2_port.v eng")


EDITS = {"overlay.v": edit_overlay, "app_input.v": edit_app_input, "top.v": edit_top, "ultimate_sys.vhd": edit_sys,
         "hdmi_out.v": edit_hdmi_out, "av_rgb.v": edit_av_rgb, "pix_layer.v": edit_pix_layer, "ddr2_port.v": edit_ddr2_port}


BOOTROM_BLOB = "886c4cff07"   # git blob of host/bootrom_core_pkg.vhd (v0.3.4 .. v0.3.10)
PET_TAG = "v0.3.7"            # the last MultiCore release with the PET in its tree
PET_TREE = "6b50cd7f0333cc9734b260867557494ec17af8a7"   # git tree id of its cores/pet/mono/host


def build(ref, out):
    g = ["git", "-C", ref]
    tree = subprocess.run(g + ["rev-parse", "-q", "--verify", PET_TAG + ":cores/pet/mono/host"], capture_output=True, text=True).stdout.strip()
    if tree != PET_TREE:
        sys.exit("gen_mono: cores/pet/mono/host of the tag %s in %s is %s, not %s (--ref must be a TRX64U-MultiCore clone that has the tag)" % (PET_TAG, ref, tree or "missing", PET_TREE))
    tmp = tempfile.mkdtemp()
    with tarfile.open(fileobj=io.BytesIO(subprocess.run(g + ["archive", PET_TAG, "cores/pet/mono/host"], capture_output=True, check=True).stdout)) as tf:
        tf.extractall(tmp)
    src = os.path.join(tmp, "cores/pet/mono/host")
    dst = os.path.join(out, "mono/host")
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst)
    for name, fn in EDITS.items():
        wr(os.path.join(dst, name), fn(rd(os.path.join(src, name))))
    # The boot ROM (rix-multicore-management notes/large-core-60hz-menu-recipe.md, T320 / MultiCore #392): the PET copy carries the host's fast-start ROM (blob fbd3547c), which takes the
    # FTST marker of "Core program = Flash" for a failed fast start and waits for JTAG. A core takes host/bootrom_core_pkg.vhd as its bootrom_pkg.vhd, as acorn26 and cps1 do.
    core_rom = os.path.join(ref, "host/bootrom_core_pkg.vhd")
    if not os.path.isfile(core_rom):
        sys.exit("gen_mono: %s not found (host 0.3.4 or later)" % core_rom)
    with open(core_rom, "rb") as f:
        blob = f.read()
    h = hashlib.sha1(b"blob %d\0" % len(blob) + blob).hexdigest()
    if not h.startswith(BOOTROM_BLOB):
        sys.exit("gen_mono: host/bootrom_core_pkg.vhd is blob %s, not %s: check it is still the core boot ROM before taking it" % (h[:10], BOOTROM_BLOB))
    with open(os.path.join(dst, "bootrom_pkg.vhd"), "wb") as f:
        f.write(blob)
    files = sorted(os.path.relpath(os.path.join(r, f), dst) for r, _, fs in os.walk(dst) for f in fs if f != "FROM")
    frm = rd(os.path.join(src, "FROM"))
    frm = frm[:frm.index("Files:")] if "Files:" in frm else frm
    frm = ("Copy of the host files cores/vectrex/mono/build_mono.tcl reads, made by cores/vectrex/tools/gen_mono.py (overlay layout: the copy is regenerated from the\n"
           "fork's tree it is built in, so a host fix in that tree reaches this core by running the script again).\n"
           "It is a copy of cores/pet/mono/host/ of the tag v0.3.7 (MultiCore from 0.3.8 on has no PET) plus these edits:\n"
           "- overlay.v: the two $readmemh paths point into this folder (mem/);\n"
           "- app_input.v, top.v, ultimate_sys.vhd: the T181 D2 hotkey mask (hk_mod_a, hk_mod_b, hk_mask, registers 0x60..0x6A, byte writes), as host/ has it; the\n"
           "  Vectrex app writes it (hk_defaults.h). The PET copy lacks it.\n"
           "- hdmi_out.v: .r_std(av_std), the host's Picture rate (0x4F0A b3:2; 0 follows pix_y, which this core's raster makes 50 Hz), as the generic host/hdmi_out.v; av_v60 stays, unused;\n"
           "- av_rgb.v: a two-line source steps 2 .. 5 lines a row (x1..x3) instead of 2 or 3: the alternative picture 848 x 1080 needs 4.0 (50 Hz) / 4.8 (60 Hz) lines a row.\n"
           "- pix_layer.v: PX_AVOPT, write only at 0x0AC of page 6: b1 = side bars, passed to av_rgb.v as av_ctrl b4 (bit 4 of PX_CTRL, unused by the layer, is replaced on that path only);\n"
           "- pix_layer.v also: the DDR2 fetcher is tools/host_edits/pix_fetch.v: an HDMI line goes before the A/V lines word by word (the PET copy's finishes an A/V request of two lines first, which made\n"
           "  848 x 1080 HDMI lines late whenever the A/V port was on: the HDMI streaks); new output v_first through hdmi_out.v and top.v to mig_arb (ddr2_port.v), which holds the core's engine back while it is high;\n"
           "- bootrom_pkg.vhd: replaced by host/bootrom_core_pkg.vhd of that tree (blob 886c4cff07, the large cores' boot ROM: T320, MultiCore #392);\n"
           "- av_rgb.v also: with r_ctrl b4 and a portrait source the picture is spread over 1080 W / H = 848 clocks instead of 1440, centred (f_nw, f_off, ha_cmp), black outside.\n"
           "Host 0.3.7 (PET copy unchanged since 0.3.3): the PET copy carries T253 (the P7 keyboard scan) and the T259 A/V port (av_rgb.v, AVID_* ports in top.v, av_v60 from layer 2;\n"
           "hdmi_out.v, pix_layer.v, mode_req.v, overlay.v, hdmi_enc/packet_picker.sv); this copy has them unchanged. The Vectrex's layer 2 ties av_v60 to 0 (50 Hz).\n\n"
           "--- the PET copy's FROM ---\n" + frm + "Files:\n" + "\n".join(files) + "\n")
    wr(os.path.join(dst, "FROM"), frm)
    shutil.rmtree(tmp)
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
