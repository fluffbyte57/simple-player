#!/bin/bash
# Downloads the two models: karaoke (MIT licence, see "Karaoke model licence.md") and depth for 3D covers (Apache 2.0, see
# "Depth model licence.md"). Always the same versions, checked before use.
set -euo pipefail
cd "$(dirname "$0")"
get() { # name, where from, checksum of the model, checksum of the weights
  local OUT=model/$1.mlpackage D=Data/com.apple.CoreML
  check() { (cd "$OUT/$D" && printf '%s\n' "$2  model.mlmodel" "$3  weights/weight.bin" | shasum -a 256 -c -) > /dev/null 2>&1; }
  check "$1" "$3" "$4" && return 0
  mkdir -p "$OUT/$D/weights"
  for f in Manifest.json $D/model.mlmodel $D/weights/weight.bin; do curl -sSfL --retry 4 -o "$OUT/$f" "$2/$f"; done
  check "$1" "$3" "$4" || { echo "The $1 model isn't the expected file"; exit 1; }
}
get karaoke https://huggingface.co/gyoom/UVR-MDX-CoreML/resolve/aa27ab16896fdb298cdb73cceb76c950e7580c00/UVR-MDX-NET-Inst_HQ_3.mlpackage \
  fe4055846ccddb4a04765feb20ec7fe6530624383323782a91d125f760f05ac4 0a687c627a66e8dc3dc6947e31d35526164f234757208624506ff2aaf47bd1a5
get depth https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/cfef6f6f2a70783dedc0bfae40cecbc2052285d3/DepthAnythingV2SmallF16P6.mlpackage \
  ee53b8f7e1682a66857b5a3d54cf04a97d89a98cf7b5979b5d726aaf9c24ad70 3e9bcccc9e35ae6f9759551f481a3b77226510bd74536e059ee9780dda618381
