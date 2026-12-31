# Vectrex for TRX64U-MultiCore

GCE / Milton Bradley Vectrex core for the C64 Ultimate "TRX64U-MultiCore" host by Alex Damhuis (Jondalar),
ported from [Vectrex_MiSTer](https://github.com/MiSTer-devel/Vectrex_MiSTer). It is a **large core** (its own bitstream; power-cycle the C64U to return
to the menu). Details of the machine, controls and overlays: [`cores/vectrex/README.md`](cores/vectrex/README.md).

Status: working, v0.4.0 (host 0.4.0, SDK 0.10.0) runs on a C64 Ultimate (XC7A50T, 2026-12-30). The XC7A100T file runs on real hardware too (2026-12-31), the same as the other one. Experimental core: please report problems as GitHub issues.

## Features
- Smooth, anti-aliased vectors at 1080p with a Gaussian beam profile
- Bloom and halo around the beam
- `.art` overlays (Vectrex_MiSTer format), loaded beside the game or from the Library
- USB gamepads (pad 1 and 2) next to the C64 joystick ports and the keyboard
- HDMI and the analogue (A/V) port show the game at the same time, at full quality
- Video system: NTSC 60 Hz (default) or PAL 50 Hz; analogue (A/V port) output with the setting 'Analog shape' (Side bars or Stretched)
- Mine Storm (no cartridge) gets its overlay automatically (`minestorm*.art` in the core's roms folder)
- Cartridges `.vec`, `.bin`, `.gam` up to 64 KB

## Versions
The core version follows the host version it was built and tested against. Update the host first
(host `.txu` update, then copy its `.u2a` apps to `/cores/apps/`); a `.cor` runs only on the host it was built for.

| Core release | Host | Notes |
|---|---|---|
| v0.2.0 | 0.2.0 | large core, smooth vectors, bloom, halo; its source here was the older partial (DFX) variant |
| v0.2.1 | 0.2.1 (TRX64U-MultiCore tag v0.2.1) | same features; the source in this repo matches the released core |
| v0.3.3 | 0.3.3 (TRX64U-MultiCore tag v0.3.3) | the core has its own app (still one `.cor`); Video system, analogue output; tested on host 0.3.3 (later hosts should work; older ones untested) |
| v0.3.7 | 0.3.7 (TRX64U-MultiCore tag v0.3.7) | HDMI and the A/V port together, without the HDMI streaks; app on SDK 0.8.1 |
| v0.3.10 | 0.3.10 (TRX64U-MultiCore tag v0.3.10) | app on SDK 0.9.0, `Reset` and `Restart Core` in F1; the machine is unchanged |
| v0.4.0 | 0.4.0 (TRX64U-MultiCore tag v0.4.0) | app on SDK 0.10.0, first file for the XC7A100T; the machine is unchanged |

## ROMs
No ROM or BIOS is in this repository or in the `.cor`. The 8 KB Vectrex BIOS (`exec_rom.bin`, MAME `vectrex.zip`; also `vectrex.bin`, `system.img`, `bios.bin`)
is supplied by you in the core's roms folder on the stick. Without a cartridge the BIOS runs Mine Storm.
Overlays (`.art`): `<game>.art` beside the game's `.vec` loads with it; the Mine Storm overlay is looked for in the core's roms folder (`<BIOS file name>.art`, e.g. `exec_rom.art`,
or a file whose name starts with `minestorm`). On the stick that folder is `/cores/vectrex/roms`.

## Installing
Built for host 0.4.0 (older hosts untested). Download the file for your FPGA: `vectrex.cor` for the XC7A50T (C64 Ultimate), `vectrex_100T.cor` for the XC7A100T; the host refuses the other one. Copy it to `/cores` on the stick as `vectrex.cor`, and put the BIOS in `/cores/vectrex/roms`.
Video settings: 'Video system' (NTSC 60 Hz default / PAL 50 Hz) and 'Analog shape' (Side bars default / Stretched). The host's Analog item (F5 > 2 Video > Analog) switches the A/V port on
(RGB / S-Video) or off; HDMI shows the game either way.

## Building
This repository is an overlay, not a full checkout. You need a [TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore) checkout at tag
`v0.4.0` (commit bc311c3b) with the tag `v0.3.7` fetched too (the host copy comes from it), the host's build tools (Vivado 2024.1, a RISC-V GCC, see the host's documentation) and the SDK package `trx64-sdk-0.10.0.tar.gz`
from https://github.com/trx64-mc/sdk-foundation/releases, then `scripts/v0400.sh all` does every step on our build machine, for both FPGAs. By hand for the XC7A50T (for the XC7A100T `tools/mono_part.py` of the checkout exchanges the chip), from the root of that checkout:

```
cp -r <this repo>/cores/vectrex cores/               # the core and its own app (cores/vectrex/app); nothing goes into coreapp/
python3 cores/vectrex/tools/register_vectrex.py     # registers the core; idempotent, stops naming file and anchor if the tree differs
python3 cores/vectrex/tools/gen_mono.py --check --ref .   # the host copy in cores/vectrex/mono/host must be v0.3.7's PET copy + the listed edits
cores/vectrex/mono/build.sh                          # bitstream (see its header)
python3 cores/vectrex/tools/sdk_alt_flips.py trx64-sdk-0.10.0.tar.gz sdk    # a copy of the SDK package with one change, see below
bash tools/sdk_core_app.sh sdk/trx64-sdk-0.10.0.tar.gz vectrex app-out      # the core's app
tools/pack_large_cor.sh ...                          # bitstream + app -> vectrex.cor; the exact call is in `pack_one` of scripts/both.sh
```
`register_vectrex.py` adds one line to host/layers.txt.
`sdk_alt_flips.py` lets the SDK's video service flip the smooth picture, which has frame buffers of its own; without it that picture stands still. `cores/vectrex/mono/host/` is generated by `gen_mono.py` from
`cores/pet/mono/host` and `host/bootrom_core_pkg.vhd` of the host's tag v0.3.7. Simulation benches: `cores/vectrex/sim/`.

## Licence
Dar's educational / non-commercial terms for the Vectrex_MiSTer files apply to the combination: [DAR-NOTICE](DAR-NOTICE). Do not use this core
commercially or redistribute it with ROMs. Third-party GPL files keep their own licences. Provenance of every upstream file:
[PROVENANCE.md](PROVENANCE.md); credits: [CREDITS.md](CREDITS.md).
