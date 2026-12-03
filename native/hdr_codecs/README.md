# Optional HDR codecs

`viewer_avif_animation` is a persistent libavif decoder for AVIF image sequences.
It uses a bounded metadata handshake followed by frame-index requests on stdin
and premultiplied sRGB RGBA frames on stdout. Little CMS 2.19.1 handles ICC/CICP
color conversion; PQ/HLG sequences use a fixed 203-nit reference white and SDR
tone mapping. Progressive layers are not animation frames.
Windows and macOS app builds provision and bundle the helpers and their notices
automatically. `SHENVIEW_AVIF_ONLY=ON` is for standalone AVIF-only builds: it skips
the RAW and gain-map dependencies and targets. App builds leave it off.

`viewer_gainmap` is an optional helper process for Ultra HDR / ISO 21496 gain-map
JPEG and AVIF files. `viewer_heif_gainmap` handles HEIF `tmap` items by decoding
the two linked HEVC images and applying the ISO 21496 metadata. Both helpers
return bounded linear RGBA float32 pixels over stdout; the
Flutter process treats a missing helper or a failed decode as an SDR fallback.
The helper is intentionally isolated from the UI process so malformed JPEGs and
codec allocation failures cannot take down the viewer.

`viewer_raw` develops full sensor data with LibRaw, camera white balance and
AHD demosaicing. Its SDR and linear HDR outputs share a bounded exposure
normalization from the full-resolution RGB histogram (top 1% excluded, at most
four stops of gain, no gain for empty/near-black frames). The HDR output keeps
unclipped floating-point highlights; the SDR output applies the display curve.
Changing automatic HDR only changes presentation, not the RAW exposure.

The build pins libultrahdr v2.0.2 and libjpeg-turbo 3.2.1. The HEIF helper
loads the bundled ImageMagick/libheif runtime from `codecs/imagemagick` on Windows, so it does
not add a second HEVC library or a process-global decoder. Configure and
build from the repository root with:

```powershell
powershell -ExecutionPolicy Bypass -File tool/build/build_hdr_codecs.ps1
```

Windows x64 uses the locked [dependency SDK](../../docs/development/native-sdk.md)
by default and compiles the current helper sources. Use `-DependencyMode Source`
to build third-party libraries locally. The SDK requires a compatible or newer
MSVC toolchain, x64, Release and the dynamic CRT.

macOS Debug, Profile and Release builds all run
`tool/build/build_hdr_codecs_macos.sh`. To prepare the helpers separately from
the repository root:

```sh
sh tool/build/build_hdr_codecs_macos.sh
```

The script uses the locked sources and writes all four helpers to
`build/hdr-codecs/bin/`. The macOS app bundler copies the helpers, notices and
dynamic dependencies into the app. The HEIF helper loads the bundled libheif
first, with host-library lookup retained for standalone development.

The helper is optional and must be packaged with its dependency notices.
libultrahdr is Apache-2.0 with its documented third-party notices;
libjpeg-turbo is IJG/BSD-style licensed. Keep the upstream `LICENSE` and
`NOTICE` files next to the helper in a release package. FFmpeg/ffprobe used for
Dolby Vision and HEVC are separate optional components and retain their own
license obligations.
