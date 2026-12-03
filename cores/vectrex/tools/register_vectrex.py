#!/usr/bin/env python3
"""Registers the Vectrex core in a TRX64U-MultiCore 0.2.1 tree (docs/dev/core-app-guide.md, "Registering the core: the checklist").
Run from the root of the tree the overlay was copied into:  python3 cores/vectrex/tools/register_vectrex.py
Idempotent: every edit is skipped when its marker is already there, and must otherwise match its anchor exactly once (else the script stops
naming the file and the anchor; nothing is written for that file). Large core, like c64scpu and snes.
Needs from the overlay (copied beforehand, see the README, "Building"): coreapp/cores/vectrex.cc, coreapp/cores/vectrex_regs.h,
cores/vectrex/** (mono/core.toml is the core's only descriptor), cores/vectrex/app-goldens/* (installed into tests/coreapp/golden/ here).
Two kinds of edit:
 (b) registration: table, Makefile, tests, logos, release text, docs, ROM table, identity check, sims
 (c) functional, in Alex's shared code: coreapp/src/video.cc and video.h - an alternative picture (the smooth vector picture) with frame buffers of
     its own is flipped (alt_flips) and shown whole. 0.2.1 does not have these (the C128's capture is the only alternative picture there).
Not done here: host/layers.txt (0.2.1 has no core sections), tools/d24_ledger.txt (the D24 gate: no ledger line is added)."""
import os
import re
import sys

changed = []
ME = "register_vectrex"
HERE = os.path.dirname(os.path.abspath(__file__))
GOLD = os.path.normpath(os.path.join(HERE, "..", "app-goldens"))


def rw(path, fn):
    """Read `path`, let fn(text) return the new text, write when it differs; remembers what changed."""
    with open(path, encoding="utf-8", newline="") as f:
        old = f.read()
    new = fn(old)
    if new != old:
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(new)
        changed.append(path)


def once(text, path, marker, anchor, new, after=True):
    """Insert `new` after (or before) the one occurrence of `anchor`; nothing when `marker` is in the text already."""
    if marker in text:
        return text
    n = text.count(anchor)
    if n != 1:
        sys.exit("%s: %s: anchor matched %d times (want 1): %r" % (ME, path, n, anchor[:80]))
    i = text.index(anchor)
    j = i + len(anchor) if after else i
    return text[:j] + new + text[j:]


def edit(path, marker, anchor, new, after=True):
    rw(path, lambda t: once(t, path, marker, anchor, new, after))


def sub(path, marker, old, new, count=1):
    """Replace `old` (exactly `count` occurrences) by `new`; nothing when `marker` is in the text already."""
    def f(t):
        if marker in t:
            return t
        if t.count(old) != count:
            sys.exit("%s: %s: %r matched %d times (want %d)" % (ME, path, old[:80], t.count(old), count))
        return t.replace(old, new)
    rw(path, f)


def need(path):
    if not os.path.isfile(path):
        sys.exit("%s: missing %s (overlay not copied in?)" % (ME, path))


if not os.path.isdir("coreapp/cores") or not os.path.isfile("tools/check_core_id.py"):
    sys.exit("%s: run from the root of the TRX64U-MultiCore tree" % ME)
for p in ("coreapp/cores/vectrex.cc", "coreapp/cores/vectrex_regs.h", "cores/vectrex/mono/core.toml", "cores/vectrex/rtl/trx/vectrex_regs.v",
          os.path.join(GOLD, "menu_vectrex.txt"), os.path.join(GOLD, "ids.frag.txt"), os.path.join(GOLD, "keywalk.frag.txt")):
    need(p)

# 1. declare, table, Makefile (SRCS_CC; the render bench reads the same variable)
edit("coreapp/cores/cores.h", "vectrex_desc", "extern const CoreDesc vc20_desc;\n", "extern const CoreDesc vectrex_desc;\n")
edit("coreapp/src/table.cc", "&vectrex_desc", "    &vc20_desc,\n", "    &vectrex_desc,\n")
edit("host-app/target/u64ii/riscv/coreapp/Makefile", "vectrex.cc", "\t\t\tvc20.cc \\\n", "\t\t\tvectrex.cc \\\n")

# 2. identity check: vectrex_regs.v answers the core's id byte by byte (the form check_core_id.py reads)
edit("tools/check_core_id.py", "vectrex_regs.v", '         ("cores/vc20/rtl/trx/vc20_regs.vhd", "coreapp/cores/vc20.cc"),\n',
     '         ("cores/vectrex/rtl/trx/vectrex_regs.v", "coreapp/cores/vectrex.cc"),\n')

# 3. image names: build_coreapp.sh and ci/trxapps.sh (both copy the same coreapp.bin to dist/coreapps/<core>.app)
def add_blueprint(path):
    """Append vectrex to the default list of ${BLUEPRINT_CORES:-...} (exactly one such list)."""
    def f(t):
        ms = list(re.finditer(r"BLUEPRINT_CORES:-([^}]*)\}", t))
        if len(ms) != 1:
            sys.exit("%s: %s: BLUEPRINT_CORES default list matched %d times (want 1)" % (ME, path, len(ms)))
        m = ms[0]
        if "vectrex" in m.group(1).split():
            return t
        return t[:m.end(1)] + " vectrex" + t[m.end(1):]
    rw(path, f)


add_blueprint("tools/build_coreapp.sh")
add_blueprint("ci/trxapps.sh")

# 4. tests: cores.txt group, run.sh (every unit list that links vc20.cc after neoset.cc), test_desc.cc table and golden, the goldens
edit("tests/coreapp/cores.txt", "\nvectrex:", "vc20: vc20.cc vc20_regs.h\n", "vectrex: vectrex.cc vectrex_regs.h\n")
sub("tests/coreapp/run.sh", "neoset.cc vc20.cc vectrex.cc c264.cc", "neoset.cc vc20.cc c264.cc", "neoset.cc vc20.cc vectrex.cc c264.cc", count=6)
sub("tests/coreapp/test_desc.cc", "&vectrex_desc", "&vc20_desc, &c264_desc,", "&vc20_desc, &vectrex_desc, &c264_desc,")
edit("tests/coreapp/test_desc.cc", 'golden(&vectrex_desc, "vectrex");', '    golden(&c264_desc, "c264");\n', '    golden(&vectrex_desc, "vectrex");\n', after=False)


def gold(name):
    with open(os.path.join(GOLD, name), encoding="utf-8", newline="") as f:
        return f.read()


def install(path, text):
    if os.path.isfile(path):
        with open(path, encoding="utf-8", newline="") as f:
            if f.read() == text:
                return
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    changed.append(path)


install("tests/coreapp/golden/menu_vectrex.txt", gold("menu_vectrex.txt"))
# the identity and key-walk goldens list the cores in table order: the Vectrex block goes between VIC-20 and the Commodore 264
edit("tests/coreapp/golden/ids.txt", "\nVectrex F1/home 0 ", "VIC-20 F8/expert 13 info:Libraries\n", gold("ids.frag.txt"))
edit("tests/coreapp/golden/keywalk.txt", "\nVectrex F1/home s0 ", "Commodore 264 (C16, Plus/4) F1/home s0 ", gold("keywalk.frag.txt"), after=False)

# 5. ROM table for the host (gen_romreq's line: core name, id, role, names, sizes, required, set)
edit("host-app/software/hostapp/romreq_table.inc", '"vectrex"', '    { "Commodore 264 (C16, Plus/4)", "c16", "KERNAL",',
     '    { "Vectrex", "vectrex", "BIOS (Mine Storm)", "exec_rom.bin|vectrex.bin|system.img|bios.bin", { 8192, 0, 0 }, 1, 0 },\n', after=False)

# 6. icon and release text
P = "tools/core_logos/build.py"
sub(P, '"vectrex": "Vectrex"', '"vc20": "VIC-20", "zx": "ZX Spectrum"', '"vc20": "VIC-20", "vectrex": "Vectrex", "zx": "ZX Spectrum"')
edit(P, 'identity == "vectrex"', '    elif identity == "zxnext":\n', '    elif identity == "vectrex":\n        centred_text(draw, "VX", 123, y_adjust=-3)\n', after=False)
sub(P, '"pet", "vectrex"', '"vc20", "pet", "amiga"', '"vc20", "pet", "vectrex", "amiga"')
R = "tools/release_notes_mc.py"
edit(R, 'id="vectrex"', '    dict(id="c264", match=("commodore 264",',
     '    dict(id="vectrex", match=("vectrex",), title="Vectrex", folder="vectrex",\n'
     '         files="`exec_rom.bin` 8,192 bytes (also `vectrex.bin`, `system.img`, `bios.bin`)", needed="the BIOS",\n'
     '         sources="coreapp/cores/vectrex.cc (roms[], names and sizes); coreapp/cores/vectrex_regs.h"),\n', after=False)
edit(R, '    "vectrex": "exec_rom.bin', '    "c16": "kernal.bin  basic.bin  3plus1lo.bin  3plus1hi.bin",\n',
     '    "vectrex": "exec_rom.bin (8,192 bytes, the BIOS)",\n', after=False)

# 7. licences, provenance, status, ROM manual
edit("LICENSING.md", "| Vectrex (Vectrex_MiSTer) |", "| Atari 800 XL (Atari800_MiSTer) |",
     "| Vectrex (Vectrex_MiSTer) | `cores/vectrex/rtl` | GPL-2.0-or-later as a repository; Dar's vectrex.vhd \"Educational use only\" header; VIA and JT49 GPL-3 | see NOTICE |\n", after=False)
sub("PROVENANCE.md", "vc20, vectrex, zx, zxnext): upstream", "vc20, zx, zxnext): upstream", "vc20, vectrex, zx, zxnext): upstream")
edit("PROVENANCE.md", "| `vectrex` | Vectrex_MiSTer", "| `c264` (C16, Plus/4) | FPGATED",
     "| `vectrex` | Vectrex_MiSTer (MiSTer-devel) `rtl/`: `vectrex.vhd` (Dar, Sorgelig, Videodr0me; trimmed, see `cores/vectrex/rtl/NOTICE`), `vectrex_analog_frontend.vhd`, `via6522.vhd` (Gideon), `mc6809.v`, `mc6809is.v` (Greg Miller), `random_xor.v`, `jt49/` (Jose Tejada) | https://github.com/MiSTer-devel/Vectrex_MiSTer, 33a82999e2ffaede20e50693db469bf9b0f57705 | `vectrex.vhd`: \"Educational use only / Do not redistribute synthetized file with roms / Do not redistribute roms whatever the form\"; repository GPL-2.0-or-later; VIA GPL-3; JT49 GPL-3.0-or-later | see NOTICE |\n", after=False)
edit("PROVENANCE.md", "- **`vectrex`**: Dar's", "- **`atari800`**: Watson's non-commercial terms",
     "- **`vectrex`**: Dar's \"Educational use only\" header on `vectrex.vhd` (the maintainers decide whether that fits the release set; the core is experimental); no ROM tables vendored (both BIOS tables, the SP0256 PROM and the game ROMs are left out)\n", after=False)
edit("CORES.md", "| Vectrex |", "| PET | Commodore PET (2001",
     "| Vectrex | Vectrex (experimental) | Picture (beam rasterised 240 x 320; smooth vectors with bloom and halo), sound, `.vec`/`.bin`/`.gam` cartridges up to 64 KB | not tested on the board | experimental | n/a |\n", after=False)
edit("docs/manual/12-roms.md", "| Vectrex |", "| Commodore 264 | `cores/c264/roms/`",
     "| Vectrex | `cores/vectrex/roms/` | `exec_rom.bin` 8,192 (the BIOS; also `vectrex.bin`, `system.img`, `bios.bin`) |\n", after=False)

# 8. simulations (CI sims list: on demand / integration only)
edit("ci/sims.txt", "vectrex_core", "1|vc20_pixw|1200|sh cores/vc20/sim/run_pixw.sh\n",
     "1|vectrex_core|1200|sh cores/vectrex/sim/run_core.sh\n1|vectrex_strokes|300|sh cores/vectrex/sim/run_strokes.sh\n")

# 9. (c) coreapp/src/video.*: an alternative picture that has its own buffers is flipped, and shown whole
V = "coreapp/src/video.cc"
edit("coreapp/src/video.h", "prim_front_", "    int pic_ = 0, prim_bx_ = 0, prim_by_ = 0;\n",
     "    uint32_t prim_front_ = 0;                      // the descriptor's own shown buffer while the alternative is on\n"
     "    bool alt_flips() const { return d_.nbuf != 0 && d_.pxfmt == 0; }   // an alternative with frame buffers of its own (the Vectrex's smooth picture)\n")
edit(V, "prim_front_ = front_;", "        prim_by_ = bias_y_;\n", "        prim_front_ = front_;\n")


def video_alt(t):
    if "alt_flips()" in t:
        return t
    a = ("        oh_ = d_.h * (uint32_t)(d_.scale ? d_.scale : 1);\n"
         "        alt_height(sys_);\n")
    if t.count(a) != 1:
        sys.exit("%s: %s: select_picture(n) alternative branch matched %d times (want 1)" % (ME, V, t.count(a)))
    t = t.replace(a, "        oh_ = d_.h * (uint32_t)(d_.scale ? d_.scale : 1);\n"
                     "        vw_ = d_.w;                                // all of the alternative: the primary's view (set_view) is not its\n"
                     "        vh_ = d_.h;\n"
                     "        alt_height(sys_);\n"
                     "        if (alt_flips()) {\n"
                     "            front_ = d_.fb_base;                   // its own buffers: buffer 0 until the core names a frame (poll)\n"
                     "        }\n")
    b = ("        vw_ = d_.w;\n"
         "        vh_ = d_.h;\n"
         "    }\n"
         "    if (mode_ >= 0) {\n")
    if t.count(b) != 1:
        sys.exit("%s: %s: select_picture(0) restore branch matched %d times (want 1)" % (ME, V, t.count(b)))
    t = t.replace(b, "        vw_ = d_.w;\n        vh_ = d_.h;\n        front_ = prim_front_;\n    }\n    if (mode_ >= 0) {\n")
    c = "    if (pic_) {                                    // the alternative has no buffers to flip\n"
    if t.count(c) != 1:
        sys.exit("%s: %s: poll() alternative guard matched %d times (want 1)" % (ME, V, t.count(c)))
    return t.replace(c, "    if (pic_ && !alt_flips()) {                    // the alternative has no buffers to flip (the C128's capture)\n")


rw(V, video_alt)

print("changed:" if changed else "no changes", *dict.fromkeys(changed), sep="\n  ")
