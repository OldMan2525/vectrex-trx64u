# Standalone out-of-context synthesis of the Vectrex core (no registration needed): run from the repo's host/ directory, e.g.
#   docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v <TRX64U-MultiCore checkout>:/w -w /w/host vivado-env:2024.1 \
#     vivado -mode batch -nojournal -nolog -source /w/cores/vectrex/synth_check.tcl 2>&1 | grep -E "ERROR|CRITICAL|=== vectrex|Finished Synth"
set part xc7a50tfgg484-1
set bdir /w/vectrex-synth-out
file mkdir $bdir
source ../cores/vectrex/core_sources.tcl
