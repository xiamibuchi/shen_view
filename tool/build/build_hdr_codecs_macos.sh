#!/bin/sh
set -eu
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export PATH
script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$script_directory/../paths.sh"
architectures=$(printf '%s' "${ARCHS:-$(uname -m)}" | tr ' ' ';')
cmake -S "$repository_root/native/hdr_codecs" -B "$native_build_root/hdr-codecs" \
  -DSHENVIEW_AVIF_ONLY=OFF -DCMAKE_BUILD_TYPE=Release \
  "-DCMAKE_OSX_ARCHITECTURES=$architectures" \
  "-DCMAKE_OSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-15.0}"
cmake --build "$native_build_root/hdr-codecs" --config Release \
  --target viewer_hdr_helpers --parallel "${SHENVIEW_BUILD_JOBS:-4}"
