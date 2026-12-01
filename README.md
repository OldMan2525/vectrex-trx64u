# Vectrex for TRX64U-MultiCore

GCE / Milton Bradley Vectrex core for the Commander/C64 Ultimate "TRX64U-MultiCore" host by Alex Damhuis (Jondalar),
ported from [Vectrex_MiSTer](https://github.com/MiSTer-devel/Vectrex_MiSTer). Details of the machine, controls and
overlays: [`cores/vectrex/README.md`](cores/vectrex/README.md).

**Status: experimental, not yet tested on hardware.**

## Install
Download `vectrex.cor` from the [Releases](../../releases/latest) page and copy it to the stick as the host instructs
(TODO(user): confirm the folder and the host's install steps).

## BIOS and cartridges (not included)
No ROM is in this repository or in the `.cor`. You must supply the 8 KB Vectrex BIOS yourself, named `exec_rom.bin`
(also accepted: `vectrex.bin`, `system.img`, `bios.bin`), in the core's ROM folder on the stick
(TODO(user): confirm exact folder; the host manual lists `cores/vectrex/roms/`). Without a cartridge the BIOS runs Mine Storm.
Cartridges: `.vec`, `.bin`, `.gam` up to 64 KB; optional `.art` overlays beside the game.

## Build
This is a layer-2 (DFX) core built inside the host project, see [`docs/host-integration.md`](docs/host-integration.md).
No host files are copied into this repository.

## Versioning
Tag `vX.Y.Z` = built and tested against host `X.Y.Z`. Host upgrades get a branch (`host-X.Y.Z`) and a tag in this repo;
pre-releases use `vX.Y.Z-rc.N`.

## Credits and licence
This core is for non-commercial use, under the terms of Dar (darfpga) quoted in [DAR-NOTICE](DAR-NOTICE). Provenance of every upstream file: [PROVENANCE.md](PROVENANCE.md).
`tools/check_no_roms.sh` checks that no ROM content is in the tree (run it before every release).

See [CREDITS.md](CREDITS.md). Licence: GPL-3.0 ([LICENSE](LICENSE), copied from `cores/vectrex/rtl/src/GPL-3.0.txt`), the
licence of the Vectrex_MiSTer integration (GPL-2.0-or-later parts combine into GPL-3), JT49 and the VIA 6522.
Each vendored file keeps its own header, which is authoritative.

Licence caveat: Dar's `vectrex.vhd` carries "Educational use only / Do not redistribute synthetized file with roms /
Do not redistribute roms whatever the form" (see `cores/vectrex/rtl/NOTICE`). The `.cor` contains no ROM.
TODO(user): decide whether to ask Dar (darfpga@aol.fr) / Alex before publishing a `.cor` or the source (cf. decision D7 for Defender).
