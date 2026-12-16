#!/usr/bin/env python3
"""Registers the Vectrex core in a TRX64U-MultiCore 0.3.0 tree (tag v0.3.0, d2c1aff7; cores/<id>/app, docs/dev/sdk-guide.md, .claude/skills/core-move).
Run from the root of the tree the overlay was copied into:  python3 cores/vectrex/tools/register_vectrex.py
Idempotent: every edit is skipped when its marker is already there, and must otherwise match its anchor exactly once (else the script stops
naming the file and the anchor; nothing is written for that file). Files are written only after every edit of the run has been computed
(plan first, write second), so a stop leaves the tree as it was. Large core, like pet and snes, with an app of its own.
Needs from the overlay (copied beforehand, see cores/vectrex/VM_STEPS.md): cores/vectrex/** (app/ = the SDK app: sdk.toml, gateware.toml, desc.toml,
ue2emu.toml, lib/; mono/core.toml is the core's only descriptor, mono/host is made by tools/gen_mono.py).
What 0.3.0 discovers by itself (no edit here): the core's lane (tools/core_toml.py lanes: cores/vectrex/app/sdk.toml + mono/core.toml), its app (tools/sdk_core_app.sh,
ci/lane.sh), its .cor (tools/pack_large_cor.sh), the core table (table.cc is empty: the app's table holds the one core, sdk.toml [app] desc).
Two kinds of edit:
 (b) registration in shared files: identity check, host ROM table, logo and release text, docs, CI sim lists, host/layers.txt
 (c) functional, in Alex's shared code, generic and without a core name (D24): coreapp/src/video.{h,cc}: an alternative picture with frame buffers and frame
     registers of its own is flipped (Video::alt_flips); and its case in tests/coreapp/test_altfb.cc. 0.3.0 already saves/restores the primary's front buffer
     (prim_front_) and shows an alternative frame buffer from its own base; only the flipping is missing.
Not done here: tests of the core's own (cores/vectrex/app/tests, none yet: sdk.toml names no tests), .github/ISSUE_TEMPLATE/experimental.yml, tools/d24_ledger.txt (no ledger line is added)."""
import os
import re
import sys

ME = "register_vectrex"
PENDING = {}      # path -> new text (nothing is written until every edit has been computed)


def cur(path):
    if path in PENDING:
        return PENDING[path]
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def put(path, new):
    if new != cur(path):
        PENDING[path] = new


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
    put(path, once(cur(path), path, marker, anchor, new, after))


def sub(path, marker, old, new, count=1):
    """Replace `old` (exactly `count` occurrences) by `new`; nothing when `marker` is in the text already."""
    t = cur(path)
    if marker in t:
        return
    if t.count(old) != count:
        sys.exit("%s: %s: %r matched %d times (want %d)" % (ME, path, old[:80], t.count(old), count))
    put(path, t.replace(old, new))


def need(path):
    if not os.path.isfile(path):
        sys.exit("%s: missing %s (overlay not copied in?)" % (ME, path))


if not os.path.isdir("coreapp/src") or not os.path.isfile("tools/check_core_id.py") or not os.path.isfile("tools/core_move.py"):
    sys.exit("%s: run from the root of the TRX64U-MultiCore tree (0.3.0)" % ME)
with open("coreapp/version.toml", encoding="utf-8") as f:
    if 'base_api' not in f.read():
        sys.exit("%s: coreapp/version.toml has no base_api: this is not a 0.3.0 tree" % ME)
for p in ("cores/vectrex/app/sdk.toml", "cores/vectrex/app/gateware.toml", "cores/vectrex/app/desc.toml", "cores/vectrex/app/ue2emu.toml",
          "cores/vectrex/app/lib/vectrex.cc", "cores/vectrex/app/lib/vectrex_regs.h", "cores/vectrex/app/lib/hk_defaults.h",
          "cores/vectrex/mono/core.toml", "cores/vectrex/mono/build_mono.tcl", "cores/vectrex/mono/avid_pins.xdc", "cores/vectrex/mono/host/FROM",
          "cores/vectrex/rtl/trx/vectrex_regs.v"):
    need(p)
if os.path.exists("coreapp/cores/vectrex.cc") or os.path.exists("coreapp/cores/vectrex_regs.h"):
    sys.exit("%s: coreapp/cores/vectrex*.{cc,h} is in the tree: the 0.2.1 form of the overlay; D24 forbids it (remove it)" % ME)

# 1. identity check: vectrex_regs.v answers the core's id byte by byte (the form check_core_id.py reads), the app's descriptor names it
edit("tools/check_core_id.py", "vectrex_regs.v", '         ("cores/defender/rtl/trx/def_regs.vhd", "cores/defender/app/lib/defender.cc"),\n',
     '         ("cores/vectrex/rtl/trx/vectrex_regs.v", "cores/vectrex/app/lib/vectrex.cc"),\n')

# 2. the host's ROM table (host/app/lib/romreq_table.inc: core name, id, role, names, sizes, required, set); the shared test only checks the shared app's rows
edit("host/app/lib/romreq_table.inc", '"vectrex"', '    { "Defender", "defender", "Defender", "defender.rom", { 36864, 0, 0 }, 1, 0 },\n',
     '    { "Vectrex", "vectrex", "BIOS (Mine Storm)", "exec_rom.bin|vectrex.bin|system.img|bios.bin", { 8192, 0, 0 }, 1, 0 },\n')

# 3. every tracked file of cores/ is in exactly one section of host/layers.txt (ci/layers_check.sh): a large core is in ignore:, its descriptor is mono/core.toml
edit("host/layers.txt", "\ncores/vectrex\n", "\ncores/pet\n", "cores/vectrex\n")

# 4. icon and release text
P = "tools/core_logos/build.py"
sub(P, '"vectrex": "Vectrex"', '"vc20": "VIC-20", "zx": "ZX Spectrum"', '"vc20": "VIC-20", "vectrex": "Vectrex", "zx": "ZX Spectrum"')
edit(P, 'identity == "vectrex"', '    elif identity == "zx":\n', '    elif identity == "vectrex":\n        centred_text(draw, "VX", 123, y_adjust=-3)\n', after=False)
R = "tools/release_notes_mc.py"
edit(R, 'id="vectrex"', '    dict(id="amiga", match=("amiga (ocs"',
     '    dict(id="vectrex", match=("vectrex",), title="Vectrex", folder="vectrex",\n'
     '         files="`exec_rom.bin` 8,192 bytes (also `vectrex.bin`, `system.img`, `bios.bin`)", needed="the BIOS",\n'
     '         sources="cores/vectrex/app/lib/vectrex.cc (roms[], names and sizes); cores/vectrex/app/lib/vectrex_regs.h"),\n', after=False)
edit(R, '    "vectrex": "exec_rom.bin', '    "amiga": "any name.rom, 256 KB or 512 KB (Kickstart)",\n',
     '    "vectrex": "exec_rom.bin (8,192 bytes, the BIOS)",\n', after=False)
edit(R, '    "vectrex": [\n', '    "apple2": [\n',
     '    "vectrex": [\n'
     '        "Needs the BIOS in `cores/vectrex/roms/`: `exec_rom.bin`, exactly 8,192 bytes (`vectrex.bin`, `system.img` and `bios.bin` work too; a file of another size is refused with its size).",\n'
     '        "It is the Vectrex system ROM with Mine Storm (the `exec_rom.bin` of the MAME `vectrex.zip`).",\n'
     '        "Where to get it: **there is no free legal source for the Vectrex BIOS.** Take it from your own copy of the MAME set. We cannot point you to a download.",\n'
     '    ],\n', after=False)
edit(R, '    "vectrex": "`.vec`', '    "defender": "none (no disk, no tape, no file): the game starts from its ROM image.",\n',
     '    "vectrex": "`.vec` `.gam` `.bin` (Run: a cartridge image of 1 byte to 64 KB), `.art` (Load overlay; `<game>.art` beside a cartridge is loaded with it).",\n')

# 5. licences, provenance, ROM manual (CORES.md is a pointer to the wiki at 0.3.0: no row there) (the Vectrex rows; every anchor is the neighbouring row)
edit("LICENSING.md", "| Vectrex (Vectrex_MiSTer) |", "| Atari 800 XL (Atari800_MiSTer) |",
     "| Vectrex (Vectrex_MiSTer) | `cores/vectrex/rtl` | GPL-2.0-or-later as a repository; Dar's vectrex.vhd \"Educational use only\" header; VIA and JT49 GPL-3 | see NOTICE |\n", after=False)
sub("PROVENANCE.md", "vc20, vectrex, zx, zxnext): upstream", "vc20, zx, zxnext): upstream", "vc20, vectrex, zx, zxnext): upstream")
edit("PROVENANCE.md", "| `vectrex` | Vectrex_MiSTer", "| `c264` (C16, Plus/4) | FPGATED",
     "| `vectrex` | Vectrex_MiSTer (MiSTer-devel) `rtl/`: `vectrex.vhd` (Dar, Sorgelig, Videodr0me; trimmed, see `cores/vectrex/rtl/NOTICE`), `vectrex_analog_frontend.vhd`, `via6522.vhd` (Gideon), `mc6809.v`, `mc6809is.v` (Greg Miller), `random_xor.v`, `jt49/` (Jose Tejada) | https://github.com/MiSTer-devel/Vectrex_MiSTer, 33a82999e2ffaede20e50693db469bf9b0f57705 | `vectrex.vhd`: \"Educational use only / Do not redistribute synthetized file with roms / Do not redistribute roms whatever the form\"; repository GPL-2.0-or-later; VIA GPL-3; JT49 GPL-3.0-or-later | see NOTICE |\n", after=False)
edit("PROVENANCE.md", "- **`vectrex`**: Dar's", "- **`atari800`**: Watson's non-commercial terms",
     "- **`vectrex`**: Dar's \"Educational use only\" header on `vectrex.vhd` (the maintainers decide whether that fits the release set; the core is experimental); no ROM tables vendored (both BIOS tables, the SP0256 PROM and the game ROMs are left out)\n", after=False)
edit("docs/manual/12-roms.md", "| Vectrex |", "| Commodore 264 | `cores/c264/roms/`",
     "| Vectrex | `cores/vectrex/roms/` | `exec_rom.bin` 8,192 (the BIOS; also `vectrex.bin`, `system.img`, `bios.bin`) |\n", after=False)

# 6. simulations (CI sim lists: on demand / integration only; every bench has a row in each of the three files, ci/orchestrate.py check)
edit("ci/sims.txt", "vectrex_core", "1|pet_tape|900|sh cores/pet/sim/run_tape.sh\n",
     "1|vectrex_core|1200|sh cores/vectrex/sim/run_core.sh\n1|vectrex_strokes|300|sh cores/vectrex/sim/run_strokes.sh\n")
edit("ci/sims.deps", "vectrex_core", "pet_tape: cores/pet/sim cores/pet/rtl\n",
     "vectrex_core: cores/vectrex/sim cores/vectrex/rtl\nvectrex_strokes: cores/vectrex/sim cores/vectrex/rtl\n")
edit("ci/sims.lane", "vectrex_core", "pet_tape: large:pet\n", "vectrex_core: large:vectrex\nvectrex_strokes: large:vectrex\n")

# 7. (c) coreapp/src/video.*: an alternative picture with frame buffers and frame registers of its own is flipped like the primary (generic; D24: no core name)
H = "coreapp/src/video.h"
edit(H, "alt_flips()", "    void alt_height(int sys);\n",
     "    // an alternative with frame buffers and frame registers of its own (its reg_seq is not the primary's) is flipped like the primary; one without (a capture, nbuf 0) or one that shares\n"
     "    // the primary's registers (a single buffer) is not\n"
     "    bool alt_flips() const { return pic_ && alt_ && d_.nbuf && d_.reg_seq != prim_.reg_seq; }\n")
V = "coreapp/src/video.cc"
sub(V, "!alt_flips()", "    if (pic_) {                                    // the alternative has no buffers to flip\n",
    "    if (pic_ && !alt_flips()) {                    // the alternative has no buffers to flip (a capture, or one that shares the primary's registers)\n")
sub(V, "if (alt_flips())", "        alt_height(sys_);\n    } else {\n        d_ = prim_;\n",
    "        alt_height(sys_);\n        if (alt_flips()) {\n"
    "            last_seq_ = (uint8_t)(io_->rd(d_.reg_seq) - 1);   // its own frame count: the next poll takes the frame it names\n"
    "        }\n    } else {\n        d_ = prim_;\n")
edit("tests/coreapp/test_altfb.cc", "altb", '    DONE("test_altfb");',
     "    // an alternative with frame buffers and frame registers of its own (0x20 / 0x21, four buffers 0x200000 apart): its frames are flipped, the primary's are not\n"
     "    static const VideoDesc altb = { 848, 1080, 1, 536, 0, 0x01400000u, 0x200000u, 4, 0x20, 0x21, 0, 0, 2, 0, 0 };\n"
     "    FakeIo io2;\n    PxRec px2;\n    Video w(prim, &px2, &io2);\n    w.set_alt(&altb);\n    w.init();\n    w.set_mode(VID_HDMI_1080P, VID_SYS_PAL50);\n    w.show();\n"
     "    io2.regs[0x21] = 5;                            // its frame count is already 5 when it is selected: the first poll still takes its frame\n"
     "    io2.regs[0x20] = 0x82;\n    w.select_picture(1);\n    CHECK_EQ(px2.last(PX_FRONT), 0x01400000u);\n    CHECK(w.poll());\n"
     "    CHECK_EQ(px2.last(PX_BACK), 0x01400000u + 2u * 0x200000u);\n    io2.regs[0x20] = 0x81;\n    io2.regs[0x21] = 6;\n    CHECK(w.poll());\n"
     "    CHECK_EQ(px2.last(PX_BACK), 0x01400000u + 0x200000u);\n    CHECK(!w.poll());                              // no new frame\n"
     "    io2.regs[0x10] = 0x83;                         // the primary's registers do not move the alternative\n    io2.regs[0x11] = 9;\n    CHECK(!w.poll());\n"
     "    w.select_picture(0);\n    CHECK_EQ(px2.last(PX_FRONT), 0x01100000u);\n\n", after=False)

changed = sorted(PENDING)
for p in changed:
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(PENDING[p])
print("changed:" if changed else "no changes", *changed, sep="\n  ")
