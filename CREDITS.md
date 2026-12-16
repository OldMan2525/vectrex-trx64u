# Credits

The Vectrex machine is a port of [MiSTer-devel/Vectrex_MiSTer](https://github.com/MiSTer-devel/Vectrex_MiSTer),
vendored from commit 33a82999e2ffaede20e50693db469bf9b0f57705 (`cores/vectrex/rtl/NOTICE`):

- Dar (darfpga): the original FPGA Vectrex (`vectrex.vhd`); see the licence note in the README.
- Sorgelig: the MiSTer port.
- Videodr0me: the 2026 rebuild with the analog beam model.
- Greg Miller: MC6809 (`mc6809.v`, `mc6809is.v`).
- Gideon Zweijtzer: VIA 6522 (`via6522.vhd`, GPL-3).
- Jose Tejada (jotego): JT49 AY-3-8910/8912 (`rtl/src/jt49`, GPL-3.0-or-later).
- Alex Damhuis (Jondalar): the TRX64U-MultiCore host this core is built for (https://github.com/Jondalar/TRX64U-MultiCore).
- OldMan2525: the TRX64U-MultiCore port (`rtl/trx`, `layer2_vectrex.v`, `cores/vectrex/app/lib/vectrex.cc`).

Every source file's own header is authoritative; see `cores/vectrex/rtl/src/LICENSE-Vectrex_MiSTer.txt`.
