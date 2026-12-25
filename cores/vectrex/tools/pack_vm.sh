#!/bin/bash
# On the VM, after build_core.sh: links the Vectrex app from the published SDK 0.8.1 (with the one change of sdk_alt_flips.py) and packs it with the bitstream of this build.
#   bash cores/vectrex/tools/pack_vm.sh        from the root of the build tree (~/trx-vectrex)      result: ~/trx64-artifacts/vectrex-<commit>.cor
set -euo pipefail
R=$(git rev-parse --show-toplevel); cd "$R"
SDK=trx64-sdk-0.8.1.tar.gz; SHA=09ff85c0be14dd9e28fa8b24c711fdab8380f5cd451c4cdab558064d2a0897d0
BIT=/srv/trx64-build/cache/multicore/runs/local/large-vectrex/vectrex_mono.bit
C=$(git rev-parse --short=8 HEAD); W=$HOME/vectrex-pack; ART=$HOME/trx64-artifacts
fail() { echo "pack_vm: STOP: $*" >&2; exit 1; }
[ -z "$(git status --short)" ] || fail "the tree has uncommitted changes"
[ -s "$BIT" ] || fail "no bitstream at $BIT: run build_core.sh first"
G=$(git log -1 --format=%ct -- cores/vectrex/rtl cores/vectrex/mono cores/vectrex/layer2_vectrex.v)
[ "${1:-}" = --cache-hit ] || [ "$(stat -c %Y "$BIT")" -ge "$G" ] || fail "the bitstream is older than the gateware's last commit: run build_core.sh again (its log said 'mono cache hit' for this tree? then the file is right: run this script with --cache-hit)"
mkdir -p "$HOME/trx64-sdk" "$ART"; rm -rf "$W"; mkdir -p "$W/sdk" "$W/app" "$W/cor"
[ -s "$HOME/trx64-sdk/$SDK" ] || curl -fsSL -o "$HOME/trx64-sdk/$SDK" "https://github.com/trx64-mc/sdk-foundation/releases/download/sdk-0.8.1/$SDK"
python3 cores/vectrex/tools/sdk_alt_flips.py "$HOME/trx64-sdk/$SDK" "$W/sdk" --sha256 $SHA
docker run --rm --entrypoint /bin/bash --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$R:/w" -v "$W/sdk:/sdk:ro" -v "$W/app:/out" -w /w 1541u-build:latest \
  -c "RV_PREFIX=riscv32-unknown-elf- bash tools/sdk_core_app.sh /sdk/$SDK vectrex /out" > "$W/link.log" 2>&1 || { tail -20 "$W/link.log"; fail "the app does not link (log: $W/link.log)"; }
grep 'sdk_core_app: ok' "$W/link.log"
mget() { TRX_CORE_DESC="$R/cores/vectrex/mono/core.toml" python3 tools/core_toml.py get vectrex "$1"; }
tools/pack_large_cor.sh --id vectrex --name "$(mget name)" --short "$(mget short)" --version "$(mget version)" --bit "$BIT" --app-bin "$W/app/vectrex.app" --heap 0 \
  --sizes cores/vectrex/app/sdk.toml --bit-commit "$C" --app-commit "$C" --out "$W/cor" > "$W/pack.log" 2>&1 || { tail -20 "$W/pack.log"; fail "the packer stopped (log: $W/pack.log)"; }
cp "$W/cor/vectrex.cor" "$ART/vectrex-$C.cor"
ls -l "$ART/vectrex-$C.cor"; sha256sum "$ART/vectrex-$C.cor"
echo "pack_vm: OK"
