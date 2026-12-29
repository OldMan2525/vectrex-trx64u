#!/usr/bin/env python3
"""Registers the Vectrex (a large core, overlay layout) in a TRX64U-MultiCore 0.3.10 tree (tag v0.3.10, 2395b4d8).
Run from the root of the tree the overlay was copied into:  python3 cores/vectrex/tools/register_vectrex.py
One edit: host/layers.txt, section ignore: gets the line cores/vectrex (every tracked file of cores/ is in exactly one section, ci/layers_check.sh; a large
core is in no layer key). Everything else MultiCore needs it finds by itself: mono/core.toml (lane large-vectrex), app/sdk.toml.
Idempotent: a second run says "no changes"; an anchor that does not match exactly once stops the script and nothing is written.
The 0.3.7 form of this script also edited the ROM table, logos, release text, documents and CI lists: since 0.3.8 the released cores live in repositories of their own and that tree lists
none of them. It is at the tag v0.3.7 of vectrex-trx64u."""
import os
import sys

ME = "register_vectrex"
LAYERS, LINE, ANCHOR = "host/layers.txt", "cores/vectrex", "\ncores/diag\n"

if not os.path.isfile("tools/core_toml.py") or not os.path.isfile(LAYERS):
    sys.exit("%s: run from the root of the TRX64U-MultiCore tree (v0.3.10)" % ME)
if os.path.isdir("cores/pet") or os.path.exists("cores/vectrex/core.toml"):
    sys.exit("%s: this tree has cores/pet or cores/vectrex/core.toml: it is a MultiCore before 0.3.8" % ME)
for p in ("cores/vectrex/mono/core.toml", "cores/vectrex/mono/build_mono.tcl", "cores/vectrex/mono/avid_pins.xdc", "cores/vectrex/mono/host/FROM",
          "cores/vectrex/app/sdk.toml", "cores/vectrex/layer2_vectrex.v"):
    if not os.path.isfile(p):
        sys.exit("%s: missing %s (overlay not copied in?)" % (ME, p))

with open(LAYERS, encoding="utf-8", newline="") as f:
    t = f.read()
if LINE in t.split("\n"):
    print("no changes")
    sys.exit(0)
if t.count(ANCHOR) != 1:
    sys.exit("%s: %s: %r matched %d times (want 1)" % (ME, LAYERS, ANCHOR, t.count(ANCHOR)))
with open(LAYERS, "w", encoding="utf-8", newline="") as f:
    f.write(t.replace(ANCHOR, ANCHOR + LINE + "\n"))
print("changed: " + LAYERS)
