#!/bin/bash
# Downloads the karaoke model (MIT licence, see "Karaoke model licence.md"). Always the same version, checked before use.
set -euo pipefail
cd "$(dirname "$0")"; OUT=model/karaoke.mlpackage
FROM="https://huggingface.co/gyoom/UVR-MDX-CoreML/resolve/aa27ab16896fdb298cdb73cceb76c950e7580c00/UVR-MDX-NET-Inst_HQ_3.mlpackage"
check() { (cd "$OUT/Data/com.apple.CoreML" && printf '%s\n' "fe4055846ccddb4a04765feb20ec7fe6530624383323782a91d125f760f05ac4  model.mlmodel" "0a687c627a66e8dc3dc6947e31d35526164f234757208624506ff2aaf47bd1a5  weights/weight.bin" | shasum -a 256 -c -) > /dev/null 2>&1; }
check && exit 0
mkdir -p "$OUT/Data/com.apple.CoreML/weights"
for f in Manifest.json Data/com.apple.CoreML/model.mlmodel Data/com.apple.CoreML/weights/weight.bin; do curl -sSfL --retry 4 -o "$OUT/$f" "$FROM/$f"; done
check || { echo "The karaoke model isn't the expected file"; exit 1; }
