#!/usr/bin/env bash
# Vectrex on MultiCore v0.4.0 / SDK 0.10.0 for both FPGAs, in a build tree of its own (~/trx-vectrex-040; no other core's tree is touched).
#   bash scripts/v0400.sh all      tree, app, build, pack (one Vivado run at a time: it refuses to start beside another)
#   bash scripts/v0400.sh tree     v0.4.0 + this repository's committed cores/vectrex, registered and checked; one commit
#   bash scripts/v0400.sh app      the core's app from the published SDK 0.10.0 (the same for both FPGAs, from a copy with the smooth picture's page flip, sdk_alt_flips.py)
#   bash scripts/v0400.sh build    the XC7A100T's bitstream (Vivado); the XC7A50T's is the one of the release below (its gateware is unchanged, and that is checked)
#   bash scripts/v0400.sh pack     ~/trx64-artifacts/vectrex-<commit>.cor and vectrex_100T-<commit>.cor
# Every step stops with "STOP:" and the reason. Safe to run again. scripts/both.sh has the steps every core shares.
set -euo pipefail
ID=vectrex; REPO=vectrex-trx64u
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-$ID-040}; TAG=v0.4.0; BR=$ID-0.4.0
UP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}
REL50=v0.3.10; COM50=5ea8a0f7; COR50=c2ebdedd07d1af87ff1a2caca5472da916798cd87b2ca5b2691c4ddeae8ada9c; GW50=150f0d04fc807d5f
source "$W/scripts/both.sh"

tree() {
  [ -z "$(git -C "$W" status --short)" ] || stop "$W has uncommitted changes (git -C $W status --short)"
  [ -d "$T/.git" ] || git -c advice.detachedHead=false clone -q --branch "$TAG" "$UP" "$T" || stop "clone of $UP"
  cd "$T" || stop "no $T"
  local t; for t in "$TAG" v0.3.7; do git rev-parse -q --verify "refs/tags/$t" >/dev/null || git fetch -q "$UP" "refs/tags/$t:refs/tags/$t" || stop "tag $t"; done
  [ -z "$(git status --short)" ] || stop "$T has uncommitted changes (git -C $T status --short)"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then git checkout -q "$BR"; else git checkout -q -b "$BR" "$TAG"; fi
  [ "$(git merge-base HEAD "$TAG")" = "$(git rev-parse "$TAG^{commit}")" ] || stop "$BR is not based on $TAG"
  rm -rf "cores/$ID"; git -C "$W" archive HEAD "cores/$ID" | tar -x || stop "cores/$ID of $W"
  [ "$(git hash-object "cores/$ID/mono/host/bootrom_pkg.vhd")" = 886c4cff075681ba3df1a55db1cf78de51772815 ] || stop "wrong boot ROM in mono/host"
  python3 "cores/$ID/tools/gen_mono.py" --check --ref . || stop "mono/host is not the PET copy of v0.3.7 + the known edits"
  # layer 2 is made from the VC-20's port list, which v0.3.7 has and v0.4.0 has not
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
  git diff --cached --quiet || g commit -q -m "$ID: large core on MultiCore 0.4.0 (work repo $(git -C "$W" rev-parse --short HEAD))"
  echo "tree: OK $(git log --oneline -1)"
}
# the smooth picture has frame buffers of its own; without this one change in a copy of the package it stands still (sim/altflip)
sdk_patch() {
  rm -rf "${OUT:?}/sdk"; mkdir -p "$OUT/sdk"; python3 "$T/cores/$ID/tools/sdk_alt_flips.py" "$SDKFILE" "$OUT/sdk" --sha256 "$SHA" || stop "sdk_alt_flips.py"
  SDKFILE="$OUT/sdk/$SDK"
}
main "$@"
