#!/usr/bin/env bash
# Vectrex on MultiCore v0.3.10 / SDK 0.9.0, in a build tree of its own (~/trx-vectrex-0310; no other core's tree is touched).
#   bash scripts/v0310.sh all      tree, build, pack (one Vivado run at a time: it refuses to start beside another)
#   bash scripts/v0310.sh tree     v0.3.10 + this repository's committed cores/vectrex, registered and checked; one commit
#   bash scripts/v0310.sh build    build_core.sh (the bitstream; its own pack uses the shared app and may stop: ignored, `pack` makes the real .cor)
#   bash scripts/v0310.sh pack     the core's app from SDK 0.9.0 (a copy with the smooth picture's page flip, sdk_alt_flips.py) + this build's bitstream -> ~/trx64-artifacts/vectrex-<commit>.cor
# Every step stops with "STOP:" and the reason. Safe to run again.
set -euo pipefail
ID=vectrex
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-$ID-0310}; TAG=v0.3.10; BR=$ID-0.3.10
UP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}
SDK=trx64-sdk-0.9.0.tar.gz; SHA=9f5d1c6199bc913cee6baf3ccb0f3ca20aab9eefbb5f16f5b9890484e3b279b6
SDKDIR=${SDKDIR:-$HOME/trx64-sdk}; OUT=${OUT:-$W/v0310_out}; ART=${ART:-$HOME/trx64-artifacts}; mkdir -p "$OUT"
stop() { echo "STOP: $*"; exit 1; }
g() { git -c user.name=OldMan2525 -c user.email=81668787+OldMan2525@users.noreply.github.com "$@"; }

tree() {
  [ -z "$(git -C "$W" status --short)" ] || stop "$W has uncommitted changes (git -C $W status --short)"
  [ -d "$T/.git" ] || git -c advice.detachedHead=false clone -q --branch "$TAG" "$UP" "$T" || stop "clone of $UP"
  cd "$T" || stop "no $T"
  local t; for t in "$TAG" v0.3.7; do git rev-parse -q --verify "refs/tags/$t" >/dev/null || git fetch -q "$UP" "refs/tags/$t:refs/tags/$t" || stop "tag $t"; done
  [ -z "$(git status --short)" ] || stop "$T has uncommitted changes (git -C $T status --short)"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then git checkout -q "$BR"; else git checkout -q -b "$BR" "$TAG"; fi
  [ "$(git merge-base HEAD "$TAG")" = "$(git rev-parse "$TAG^{commit}")" ] || stop "$BR is not based on $TAG"
  rm -rf "cores/$ID"; git -C "$W" archive HEAD "cores/$ID" | tar -x || stop "cores/$ID of $W"
  python3 "cores/$ID/tools/gen_mono.py" --check --ref . || stop "mono/host is not the PET copy of v0.3.7 + the known edits"
  [ "$(git hash-object "cores/$ID/mono/host/bootrom_pkg.vhd")" = 886c4cff075681ba3df1a55db1cf78de51772815 ] || stop "wrong boot ROM in mono/host"
  # layer 2 is made from the VC-20's port list, which v0.3.7 has and v0.3.10 has not
  git show v0.3.7:cores/vc20/layer2_vc20.v > "$OUT/layer2_vc20.v" && python3 "cores/$ID/gen_layer2_vectrex.py" "$OUT/layer2_vc20.v" "$OUT/layer2_vectrex.v" >/dev/null || stop "gen_layer2_vectrex.py"
  cmp "$OUT/layer2_vectrex.v" "cores/$ID/layer2_vectrex.v" || stop "layer2_vectrex.v is not what gen_layer2_vectrex.py makes"
  python3 "cores/$ID/tools/register_$ID.py" || stop "register_$ID.py"
  [ -z "$(git status --short --ignored "cores/$ID" | grep '^!!')" ] || stop ".gitignore of $T hides a file of cores/$ID"
  git add -A "cores/$ID" host/layers.txt
  [ -z "$(git status --porcelain | grep -v '^[AMDR]  ' || true)" ] || stop "unexpected changes in $T (git -C $T status --short)"
  python3 tools/core_toml.py --check || stop "core_toml.py --check"
  python3 tools/toml_a_list.py check "$ID" || stop "toml_a_list.py check $ID"
  python3 tools/check_core_id.py || stop "check_core_id.py"
  bash ci/layers_check.sh || stop "layers_check.sh"
  git diff --cached --quiet || g commit -q -m "$ID: large core on MultiCore 0.3.10 (work repo $(git -C "$W" rev-parse --short HEAD))"
  echo "tree: OK $(git log --oneline -1)"
}
build() {
  cd "$T" || stop "no $T: run tree first"
  [ "$(git branch --show-current)" = "$BR" ] && [ -d "cores/$ID" ] && [ -z "$(git status --short)" ] || stop "$T is not clean on $BR: run tree first"
  local dps; dps=$(docker ps --format '{{.Image}}') || stop "docker ps failed: cannot tell whether another Vivado run is on"
  ! grep -q vivado <<<"$dps" || stop "another Vivado run is on (docker ps): wait for it, then: bash $W/scripts/v0310.sh build, then pack"
  export PATH="$HOME/bin:$PATH"; command -v build_core.sh >/dev/null || stop "no build_core.sh in ~/bin"
  rm -f "$OUT/build.ok"; date +%s > "$OUT/build.start"
  echo "build: started $(date +%H:%M), log $OUT/build.log"
  TRX_REPO="$T" build_core.sh "$ID" > "$OUT/build.log" 2>&1 || true
  grep -nE 'mono cache|WNS|timing failed|no bitstream|=== impl' "$OUT/build.log" | tail -8 || true
  ! grep -q 'timing failed' "$OUT/build.log" || stop "timing failed: keep $OUT/build.log"
  ! grep -q 'no bitstream' "$OUT/build.log" || { tail -25 "$OUT/build.log"; stop "no bitstream was made"; }
  grep -qE 'mono cache hit|WNS' "$OUT/build.log" || { tail -25 "$OUT/build.log"; stop "no bitstream was made"; }
  # a file Vivado could not read or a dropped constraint gives only a warning, and a wrong core
  if grep -nE 'CRITICAL WARNING.*(Synth 8-4445|Synth 8-2898|Designutils 20-1307|could not open|cannot open)' "$OUT/build.log" | head -5 | grep .; then stop "Vivado skipped a file or a constraint"; fi
  local bit; bit=$(bitfile)
  [ -s "$bit" ] || stop "no bitstream at $bit"
  grep -q 'mono cache hit' "$OUT/build.log" || [ "$(stat -c %Y "$bit")" -ge "$(cat "$OUT/build.start")" ] || stop "$bit is older than this build"
  echo "$(git rev-parse HEAD) $(sha256sum < "$bit" | cut -d' ' -f1)" > "$OUT/build.ok"
  echo "build: OK"
}
bitfile() { echo "${BIT:-/srv/trx64-build/cache/multicore/runs/local/large-$ID/${ID}_mono.bit}"; }
pack() {
  cd "$T" || stop "no $T"
  [ -z "$(git status --short)" ] || stop "$T has uncommitted changes"
  local bit C; bit=$(bitfile); C=$(git rev-parse --short=8 HEAD)
  [ -s "$OUT/build.ok" ] && [ -s "$bit" ] || stop "no finished build ($OUT/build.ok, $bit): run build first"
  [ "$(cat "$OUT/build.ok")" = "$(git rev-parse HEAD) $(sha256sum < "$bit" | cut -d' ' -f1)" ] || stop "the bitstream is not the one this script built from $C: run build again (unchanged gateware comes from the cache)"
  mkdir -p "$SDKDIR" "$ART"; rm -rf "$OUT/app" "$OUT/cor"; mkdir -p "$OUT/app" "$OUT/cor"
  [ -s "$SDKDIR/$SDK" ] || curl -fsSL -o "$SDKDIR/$SDK" "https://github.com/trx64-mc/sdk-foundation/releases/download/sdk-0.9.0/$SDK" || stop "download of $SDK"
  echo "$SHA  $SDKDIR/$SDK" | sha256sum -c --quiet || stop "the SDK file is not sdk-0.9.0's (delete $SDKDIR/$SDK)"
  # the smooth picture has frame buffers of its own; without this one change in a copy of the package it stands still
  rm -rf "$OUT/sdk"; mkdir -p "$OUT/sdk"; python3 "cores/$ID/tools/sdk_alt_flips.py" "$SDKDIR/$SDK" "$OUT/sdk" --sha256 "$SHA" || stop "sdk_alt_flips.py"
  if command -v riscv32-unknown-elf-gcc >/dev/null; then bash tools/sdk_core_app.sh "$OUT/sdk/$SDK" "$ID" "$OUT/app" > "$OUT/link.log" 2>&1 || { tail -20 "$OUT/link.log"; stop "the app does not link"; }
  else docker run --rm --init --entrypoint /bin/bash --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$T:/w" -v "$OUT/sdk:/sdk:ro" -v "$OUT/app:/out" -w /w 1541u-build:latest \
    -c "RV_PREFIX=riscv32-unknown-elf- bash tools/sdk_core_app.sh /sdk/$SDK $ID /out" > "$OUT/link.log" 2>&1 || { tail -20 "$OUT/link.log"; stop "the app does not link"; }; fi
  grep 'sdk_core_app: ok' "$OUT/link.log" | cut -c1-80
  mget() { TRX_CORE_DESC="$T/cores/$ID/mono/core.toml" python3 tools/core_toml.py get "$ID" "$1"; }
  bash tools/pack_large_cor.sh --id "$ID" --name "$(mget name)" --short "$(mget short)" --version "$(mget version)" --bit "$bit" --app-bin "$OUT/app/$ID.app" --heap 0 \
    --sizes "cores/$ID/app/sdk.toml" --bit-commit "$C" --app-commit "$C" --out "$OUT/cor" > "$OUT/pack.log" 2>&1 || { tail -20 "$OUT/pack.log"; stop "the packer stopped"; }
  cp "$OUT/cor/$ID.cor" "$ART/$ID-$C.cor"; ls -l "$ART/$ID-$C.cor" | awk '{print $5, $9}'; sha256sum "$ART/$ID-$C.cor"
  echo "pack: OK"
}
case "${1:-}" in tree|build|pack) "$1" ;; all) tree; build; pack ;; *) sed -n '2,7p' "$0"; exit 2 ;; esac
