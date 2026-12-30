#!/bin/sh
# sh run.sh <tree> <trx64-sdk-x.y.z.tar.gz>   Tests the video service of an SDK package (video.cc / video.h from the package, the test's fakes from the tree). With the published 0.10.0 (and 0.9.0, 0.8.1) it FAILS (the
# smooth picture would stand still); with the copy made by tools/sdk_alt_flips.py it passes, and so does Alex's own test_altfb.cc.
set -e
here=$(cd "$(dirname "$0")" && pwd); tree=$(cd "$1" && pwd); tgz=$2
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
tar xzf "$tgz" -C "$W"; P=$(echo "$W"/trx64-sdk-*)
echo 'bool video_gateware_vic_scale(void){return false;}' > "$W/vic_stub.cc"
for t in "$tree/tests/coreapp/test_altfb.cc" "$here/test_altflip.cc"; do
  g++ -std=gnu++14 -w -DVIDEOMODE_NO_BOARD=1 -DTRX_COREAPP=1 -I"$P/base/inc/coreapp/src" -I"$tree/coreapp/src" -I"$tree/tests/coreapp" -I"$tree/uicore" -I"$tree/coreapp/cores" -I"$tree/app/video" \
    -I"$tree/host-app/software/io/c64" -o "$W/t" "$t" "$P/base/src/coreapp/src/video.cc" "$tree/app/video/videomode.cc" "$tree/app/video/edid.cc" "$W/vic_stub.cc"
  "$W/t" | tail -3
done
