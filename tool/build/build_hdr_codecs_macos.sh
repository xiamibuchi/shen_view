#!/bin/sh
set -eu
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export PATH
script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$script_directory/../paths.sh"
architectures=$(printf '%s' "${ARCHS:-$(uname -m)}" | tr ' ' ';')
if [ "$architectures" != arm64 ] || [ "$(uname -m)" != arm64 ]; then
  echo "macOS HDR helpers require an Apple silicon arm64 build host and target" >&2
  exit 1
fi
# ExternalProject's libjpeg configure runs later, in the build environment.
MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-15.0}
export MACOSX_DEPLOYMENT_TARGET
cache="$script_directory/macos_native_cache.py"
if python3 "$cache" check hdr; then exit 0; fi
python3 "$cache" prepare hdr
cmake -S "$repository_root/native/hdr_codecs" -B "$native_build_root/hdr-codecs" \
  -DSHENVIEW_AVIF_ONLY=OFF -DCMAKE_BUILD_TYPE=Release \
  "-DCMAKE_OSX_ARCHITECTURES=$architectures" \
  "-DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET"
cmake --build "$native_build_root/hdr-codecs" --config Release \
  --target viewer_hdr_helpers --parallel "${SHENVIEW_BUILD_JOBS:-4}"
python3 "$cache" save hdr
