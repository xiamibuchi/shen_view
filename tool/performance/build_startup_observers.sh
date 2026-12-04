#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUTPUT="$ROOT/build/startup-measurement"
mkdir -p "$OUTPUT"

swiftc -O -target arm64-apple-macosx15.0 \
  "$ROOT/native/performance_probe/window_state.swift" -o "$OUTPUT/window_state"
clang -O2 -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc \
  -framework AppKit -framework ScreenCaptureKit -framework CoreMedia \
  -framework CoreVideo -framework ImageIO \
  "$ROOT/native/performance_probe/screen_present.m" \
  "$ROOT/native/performance_probe/metrics.c" -o "$OUTPUT/screen_present"
clang -O2 "$ROOT/native/performance_probe/present_marker_test.c" \
  -o "$OUTPUT/present_marker_test"
"$OUTPUT/present_marker_test"
