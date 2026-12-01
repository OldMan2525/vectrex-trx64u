# Building inside TRX64U-MultiCore

This is a DFX (layer-2) core: it is built by the host project, which is not part of this repository.
Use a checkout of https://github.com/Jondalar/TRX64U-MultiCore at the host version you target, then:

1. Copy `cores/vectrex/`, `coreapp/cores/vectrex.cc`, `coreapp/cores/vectrex_regs.h` and `tests/coreapp/golden/menu_vectrex.txt` into it (same paths).
2. Register the core. At the dev-repo state these are the lines that mention it (add the equivalent to the host checkout):
   - `ci/sims.txt`: `1|vectrex_core|900|sh cores/vectrex/sim/run_core.sh`
   - `ci/trxapps.sh` and `tools/build_coreapp.sh`: `vectrex` in the blueprint core lists
   - `coreapp/cores/cores.h`: `extern const CoreDesc vectrex_desc;`
   - `coreapp/src/table.cc`: `&vectrex_desc,`
   - `host/layers.txt`: `cores/vectrex/sim`
   - `host-app/software/hostapp/romreq_table.inc`, `host-app/target/u64ii/riscv/coreapp/Makefile` (`vectrex.cc`), `tests/coreapp/cores.txt`, `tests/coreapp/test_desc.cc`, `tools/check_core_id.py`, `tools/core_logos/build.py`, `tools/release_notes_mc.py`, `docs/manual/12-roms.md`
3. Build with the host's normal core build (Vivado 2024.1, see the host docs); the core descriptor is `cores/vectrex/core.toml`, the synthesis recipe `cores/vectrex/core_sources.tcl`.

TODO(user): confirm the registration list against the host version you tag (the host's file set changes between releases).
