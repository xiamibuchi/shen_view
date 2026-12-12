#!/bin/bash
# Builds the Release app, signs it, and produces a verified DMG.
# shellcheck disable=SC1007,SC1091,SC2154
set -euo pipefail

script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$script_directory/../paths.sh"

usage() {
  cat <<'EOF'
Usage: bash tool/release/package_macos.sh [options]

The default build is an ad-hoc signed community preview with FIRST-OPEN.txt.
Use --sign-identity for a Developer ID build, optionally with --notarize.

Options:
  --skip-build              Package the existing Release app without building.
  --app <path>              App bundle to package; implies --skip-build.
  --sign-identity <name>    Developer ID Application identity. Default: ad-hoc.
  --notarize                Submit the DMG to Apple and staple the ticket.
  --notary-profile <name>   Keychain profile from notarytool store-credentials.
  --require-clean           Refuse a working tree with uncommitted changes.
  --output <directory>      Override the artifact directory.
  -h, --help                Show this help.
EOF
}

fail() {
  echo "error: $*" >&2
  exit 1
}

skip_build=0
app_path=""
sign_identity=-
notarize=0
notary_profile=""
require_clean=0
output_override=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build)
      skip_build=1
      shift
      ;;
    --app)
      [[ $# -ge 2 ]] || fail '--app requires a path'
      app_path=$2
      skip_build=1
      shift 2
      ;;
    --sign-identity)
      [[ $# -ge 2 ]] || fail '--sign-identity requires an identity'
      sign_identity=$2
      shift 2
      ;;
    --notarize)
      notarize=1
      shift
      ;;
    --notary-profile)
      [[ $# -ge 2 ]] || fail '--notary-profile requires a keychain profile name'
      notary_profile=$2
      shift 2
      ;;
    --require-clean)
      require_clean=1
      shift
      ;;
    --output)
      [[ $# -ge 2 ]] || fail '--output requires a directory'
      output_override=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      fail "unknown option: $1"
      ;;
  esac
done

[[ $(uname -s) == Darwin ]] || fail 'packaging requires macOS'
[[ $(uname -m) == arm64 ]] || fail 'packaging requires an Apple silicon (arm64) Mac'
for command in codesign ditto gunzip hdiutil lipo plutil shasum vtool; do
  command -v "$command" >/dev/null || fail "missing required command: $command"
done
command -v python3 >/dev/null || fail 'missing required command: python3'

version=$(awk '/^version: / { print $2; exit }' "$viewer_root/pubspec.yaml")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+[+][0-9]+$ ]] ||
  fail "pubspec.yaml must use major.minor.patch+build: $version"
release_version=$(printf '%s' "$version" | tr '+' '.')
short_version=$(printf '%s' "$version" | cut -d+ -f1)
build_number=$(printf '%s' "$version" | cut -d+ -f2)

if [[ $sign_identity == - ]]; then
  flavor=community-preview
  distribution_channel=community-preview
  first_open=FIRST-OPEN.txt
else
  flavor=signed
  distribution_channel=signed
  first_open=""
fi
default_output="$repository_root/artifacts/releases/$release_version/macos-arm64/$flavor"
if [[ -n $output_override ]]; then
  output_root=$output_override
else
  output_root=$default_output
fi
mkdir -p "$output_root"
output_root=$(CDPATH= cd -- "$output_root" && pwd)
rm -f "$output_root/FIRST-OPEN.txt"

source_commit=$(git -C "$repository_root" rev-parse HEAD) || fail 'cannot determine the source commit'
check_clean_tree() {
  if [[ -n $(git -C "$repository_root" status --porcelain --untracked-files=normal) ]]; then
    return 1
  fi
  return 0
}
# Build and test outputs are often untracked; only tracked source changes
# invalidate the release source state.
check_clean_source() {
  local tracked
  # CocoaPods rewrites its lockfile during the app build; it is not source.
  tracked=$(git -C "$repository_root" status --porcelain --untracked-files=no -- . ':(exclude)apps/viewer/macos/Podfile.lock')
  if [[ -n $tracked ]]; then
    printf '%s\n' "$tracked" >&2
    return 1
  fi
  return 0
}
if [[ $require_clean -eq 1 ]] && ! check_clean_tree; then
  fail 'working tree has uncommitted changes; commit or remove them before a release build'
fi

work="$repository_root/build/packaging/macos-arm64"
mkdir -p "$work"

if [[ $skip_build -eq 0 ]]; then
  flutter_root=$(printenv FLUTTER_ROOT 2>/dev/null || true)
  if [[ -n $flutter_root ]]; then
    flutter="$flutter_root/bin/flutter"
  else
    flutter=$(command -v flutter || true)
  fi
  [[ -n $flutter && -x $flutter ]] ||
    fail 'flutter not found; set FLUTTER_ROOT or pass --skip-build'
  echo "Building macOS Release with $flutter"
  (cd "$viewer_root" && "$flutter" pub get --enforce-lockfile) 2>&1 | tee "$work/pub-get.log"
  (cd "$viewer_root" && "$flutter" build macos --release --no-pub) 2>&1 | tee "$work/build.log"
  app_path="$viewer_root/build/macos/Build/Products/Release/ShenView.app"
fi

[[ -n $app_path ]] || app_path="$viewer_root/build/macos/Build/Products/Release/ShenView.app"
[[ -d $app_path ]] || fail "app bundle not found: $app_path"
app_path=$(CDPATH= cd -- "$(dirname -- "$app_path")" && pwd)/$(basename -- "$app_path")
case "$app_path" in
  "$work"/*) fail "input app must not live in the packaging work directory: $app_path" ;;
esac

if [[ $sign_identity != - ]]; then
  [[ $sign_identity == *"Developer ID Application"* ]] ||
    fail '--sign-identity must be a Developer ID Application identity'
  identities=$(security find-identity -v -p codesigning 2>/dev/null || true)
  grep -Fq -- "$sign_identity" <<<"$identities" ||
    fail "Developer ID identity not found in the keychain: $sign_identity"
fi
if [[ $notarize -eq 1 ]]; then
  [[ $sign_identity != - ]] || fail '--notarize requires --sign-identity'
  [[ -n $notary_profile ]] || fail '--notarize requires --notary-profile'
  check_clean_tree || fail '--notarize requires a clean working tree; commit changes first'
  command -v xcrun >/dev/null || fail 'missing required command: xcrun'
elif [[ -n $notary_profile ]]; then
  fail '--notary-profile requires --notarize'
fi

rm -rf "$work/stage" "$work/mount" "$work/verify"
mkdir -p "$work/stage" "$work/verify"
stage="$work/stage"
app="$stage/ShenView.app"
ditto "$app_path" "$app"
cp "$repository_root/LICENSE" "$app/Contents/Resources/LICENSE"

verify_codecs() {
  python3 - "$1" <<'PY'
import hashlib
import json
from pathlib import Path
import sys

app = Path(sys.argv[1])
root = app / 'Contents/MacOS/codecs'
manifest_path = app / 'Contents/Resources/codecs/manifest.json'
if not manifest_path.is_file():
    raise SystemExit(f'Missing codec manifest: {manifest_path}')
files = json.loads(manifest_path.read_text())['files']
required = {
    'ffmpeg/ffmpeg', 'ffmpeg/ffprobe', 'imagemagick/magick',
    'imagemagick/modules/coders/info.so',
    'imagemagick/modules/coders/jpeg.so',
    'imagemagick/modules/coders/rgb.so',
}
listed = {entry['path'] for entry in files}
if not required <= listed:
    raise SystemExit(f'Missing bundled codecs: {sorted(required - listed)}')
for entry in files:
    binary = root / entry['path']
    if not binary.is_file() or hashlib.sha256(binary.read_bytes()).hexdigest() != entry['sha256']:
        raise SystemExit(f'Bundled codec hash mismatch: {binary}')
    if entry['archs'] != ['arm64']:
        raise SystemExit(f'Unexpected codec architecture: {binary}')
    if tuple(map(int, entry['minimumMacOS'].split('.'))) > (15, 0):
        raise SystemExit(f'Codec requires a newer macOS: {binary}')
print(len(files))
PY
}

verify_app() {
  local bundle=$1
  local executable="$bundle/Contents/MacOS/ShenView"
  local info="$bundle/Contents/Info.plist"
  local entitlements
  [[ -x $executable ]] || fail "missing app executable: $executable"
  [[ "$(plutil -extract LSMinimumSystemVersion raw -o - "$info")" == 15.0 ]] ||
    fail "unexpected minimum macOS in $info"
  [[ "$(plutil -extract CFBundleShortVersionString raw -o - "$info")" == "$short_version" ]] ||
    fail "app version does not match pubspec.yaml: $short_version"
  [[ "$(plutil -extract CFBundleVersion raw -o - "$info")" == "$build_number" ]] ||
    fail "app build number does not match pubspec.yaml: $build_number"
  [[ "$(lipo -archs "$executable")" == arm64 ]] ||
    fail "unexpected app architecture: $(lipo -archs "$executable")"
  vtool -show-build "$executable" | grep -Eq 'minos 15[.]0' ||
    fail 'app deployment target is not macOS 15.0'
  codesign --verify --deep --strict "$bundle" || fail 'code signature verification failed'
  entitlements=$(codesign -d --entitlements :- "$bundle" 2>/dev/null || true)
  if grep -q 'com.apple.security.app-sandbox' <<<"$entitlements"; then
    fail 'release app must not enable App Sandbox'
  fi
  if grep -q 'com.apple.security.get-task-allow' <<<"$entitlements"; then
    fail 'release app must not carry get-task-allow'
  fi
  [[ -d "$bundle/Contents/Resources/codecs/licenses" ]] || fail 'native license directory is missing'
  [[ -f "$bundle/Contents/Resources/LICENSE" ]] || fail 'project license is missing from the app bundle'
  [[ -n $(find "$bundle/Contents/Resources/codecs/licenses" -type f -print -quit) ]] ||
    fail 'native license directory is empty'
  codec_count=$(verify_codecs "$bundle")
}

sign_code() {
  local path=$1
  if [[ $sign_identity == - ]]; then
    codesign --force --sign - "$path"
  else
    codesign --force --sign "$sign_identity" --options runtime --timestamp "$path"
  fi
}

sign_nested_code() {
  local bundle=$1
  local signed=0
  while IFS= read -r -d '' file; do
    [[ $file == "$bundle/Contents/MacOS/ShenView" ]] && continue
    if file -b "$file" | grep -q 'Mach-O'; then
      sign_code "$file"
      signed=$((signed + 1))
    fi
  done < <(find "$bundle/Contents" -depth -type f -print0)
  while IFS= read -r -d '' directory; do
    sign_code "$directory"
  done < <(find "$bundle/Contents" -depth -type d \( -name '*.framework' -o -name '*.app' -o -name '*.xpc' \) -print0)
  echo "Signed $signed nested Mach-O files"
}

entitlements="$viewer_root/macos/Runner/Release.entitlements"
[[ -f $entitlements ]] || fail "missing Release entitlements: $entitlements"
if [[ $sign_identity != - ]]; then
  sign_nested_code "$app"
fi
if [[ $sign_identity == - ]]; then
  codesign --force --sign - --entitlements "$entitlements" "$app"
else
  codesign --force --sign "$sign_identity" --options runtime --timestamp \
    --entitlements "$entitlements" "$app"
fi
verify_app "$app"
if [[ $require_clean -eq 1 || $notarize -eq 1 ]] && ! check_clean_tree; then
  fail 'build changed the working tree; commit generated files before a release build'
fi

codesign -dvvv "$app" > "$work/verify/signing.txt" 2>&1 || true
codesign -d --entitlements :- "$app" > "$work/verify/entitlements.plist" 2>/dev/null || true

license_dir="$stage/Licenses"
mkdir -p "$license_dir"
cp "$repository_root/LICENSE" "$license_dir/LICENSE"
notices_z=$(find "$app/Contents" -name NOTICES.Z -type f -print -quit)
notices=$(find "$app/Contents" -name NOTICES -type f -print -quit)
if [[ -n $notices_z ]]; then
  gunzip -c "$notices_z" > "$license_dir/NOTICES"
elif [[ -n $notices ]]; then
  cp "$notices" "$license_dir/NOTICES"
else
  fail 'Flutter NOTICES were not found in the app bundle'
fi
[[ -s $license_dir/NOTICES ]] || fail 'Flutter NOTICES are empty'
ditto "$app/Contents/Resources/codecs/licenses" "$license_dir/codecs"
cat > "$license_dir/README.txt" <<EOF
ShenView $short_version (build $build_number)

Project license: LICENSE
Flutter and Dart package notices: NOTICES
Bundled native components: codecs/
Source commit: $source_commit
Project: https://github.com/xiamibuchi/shen_view

The application license page shows the runtime components. This directory keeps
the raw notices shipped inside ShenView.app, including development-only entries.
EOF

if [[ $distribution_channel == community-preview ]]; then
  first_open_template="$repository_root/packaging/macos/community-preview/FIRST-OPEN.txt"
  [[ -f $first_open_template ]] || fail "missing first-open guide template: $first_open_template"
  sed \
    -e "s|@SHORT_VERSION@|$short_version|g" \
    -e "s|@RELEASE_VERSION@|$release_version|g" \
    -e "s|@BUILD_NUMBER@|$build_number|g" \
    -e "s|@SOURCE_COMMIT@|$source_commit|g" \
    "$first_open_template" > "$stage/FIRST-OPEN.txt"
  [[ -s "$stage/FIRST-OPEN.txt" ]] || fail 'first-open guide is empty'
  cp "$stage/FIRST-OPEN.txt" "$output_root/FIRST-OPEN.txt"
fi

rm -f "$stage/Applications"
ln -s /Applications "$stage/Applications"

dmg_name="ShenView-$release_version-macos-arm64.dmg"
dmg="$output_root/$dmg_name"
rm -f "$dmg"
hdiutil create -volname "ShenView $short_version" -srcfolder "$stage" -format UDZO -fs HFS+ -ov "$dmg" \
  > "$work/verify/hdiutil-create.txt"
hdiutil verify "$dmg" > "$work/verify/hdiutil-verify.txt"

mount_point="$work/mount"
mounted=0
cleanup() {
  if [[ $mounted -eq 1 ]]; then
    hdiutil detach "$mount_point" -quiet 2>/dev/null ||
      hdiutil detach "$mount_point" -force -quiet 2>/dev/null || true
    mounted=0
  fi
}
trap cleanup EXIT

rm -rf "$mount_point"
mkdir -p "$mount_point"
mounted=1
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount_point" "$dmg" \
  > "$work/verify/hdiutil-attach.txt"

[[ -d "$mount_point/ShenView.app" ]] || fail 'ShenView.app is missing from the DMG'
[[ -L "$mount_point/Applications" ]] || fail 'Applications link is missing from the DMG'
[[ $(readlink "$mount_point/Applications") == /Applications ]] || fail 'Applications link has an unexpected target'
[[ -f "$mount_point/Licenses/LICENSE" ]] || fail 'project license is missing from the DMG'
[[ -s "$mount_point/Licenses/NOTICES" ]] || fail 'Flutter notices are missing from the DMG'
[[ -n $(find "$mount_point/Licenses/codecs" -type f -print -quit) ]] ||
  fail 'native licenses are missing from the DMG'
if [[ $distribution_channel == community-preview ]]; then
  [[ -f "$mount_point/FIRST-OPEN.txt" ]] || fail 'first-open guide is missing from the community preview DMG'
  [[ -s "$mount_point/FIRST-OPEN.txt" ]] || fail 'first-open guide is empty'
  grep -q 'Open Anyway' "$mount_point/FIRST-OPEN.txt" ||
    fail 'first-open guide is missing the English approval step'
  grep -q '仍要打开' "$mount_point/FIRST-OPEN.txt" ||
    fail 'first-open guide is missing the Chinese approval step'
fi
verify_app "$mount_point/ShenView.app"
python3 "$script_directory/compare_macos_trees.py" "$app" "$mount_point/ShenView.app" \
  > "$work/verify/bundle-compare.json"
python3 "$script_directory/compare_macos_trees.py" "$license_dir" "$mount_point/Licenses" \
  > "$work/verify/licenses-compare.json"

hdiutil detach "$mount_point" -quiet
mounted=0

if [[ $sign_identity != - ]]; then
  codesign --force --sign "$sign_identity" --timestamp "$dmg"
  codesign -dvvv "$dmg" > "$work/verify/signing-dmg.txt" 2>&1 || true
fi

notarization_id=""
notarized=false
gatekeeper=not-assessed
if [[ $distribution_channel == community-preview ]]; then
  gatekeeper=manual-approval
fi
if [[ $notarize -eq 1 ]]; then
  echo 'Submitting DMG for notarization'
  if ! xcrun notarytool submit "$dmg" --keychain-profile "$notary_profile" --wait \
      --output-format json > "$work/verify/notarization.json" 2> "$work/verify/notarization-error.txt"; then
    cat "$work/verify/notarization-error.txt" >&2
    fail 'notarytool submission failed'
  fi
  notarization_status=$(python3 - "$work/verify/notarization.json" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding='utf-8'))
print(data.get('status', ''))
PY
  )
  notarization_id=$(python3 - "$work/verify/notarization.json" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding='utf-8'))
print(data.get('id', ''))
PY
  )
  if [[ $notarization_status != Accepted ]]; then
    if [[ -n $notarization_id ]]; then
      xcrun notarytool log "$notarization_id" --keychain-profile "$notary_profile" \
        "$work/verify/notarization-log.json" >/dev/null 2>&1 || true
    fi
    fail "notarization status: $notarization_status"
  fi
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  notarized=true
  if ! spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg" \
      > "$work/verify/gatekeeper.txt" 2>&1; then
    cat "$work/verify/gatekeeper.txt" >&2
    fail 'Gatekeeper assessment failed for the notarized DMG'
  fi
  gatekeeper=accepted
elif [[ $sign_identity != - ]]; then
  if spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg" \
      > "$work/verify/gatekeeper.txt" 2>&1; then
    gatekeeper=accepted
  else
    gatekeeper=rejected
  fi
fi

hdiutil verify "$dmg" > "$work/verify/hdiutil-verify-final.txt"
dmg_sha=$(shasum -a 256 "$dmg" | awk '{ print $1 }')
(cd "$output_root" && shasum -a 256 "$dmg_name" > SHA256SUMS.txt)

cask_dir="$output_root/channel-templates/homebrew"
mkdir -p "$cask_dir"
rm -f "$cask_dir/shenview.rb"
cp "$repository_root/packaging/channels/homebrew/shenview.rb.in" "$cask_dir/shenview.rb.in"
if [[ $notarize -eq 1 && $notarized == true ]]; then
  sed \
    -e "s|@VERSION@|$release_version|g" \
    -e "s|@TAG_VERSION@|$short_version|g" \
    -e "s|@RELEASE_VERSION@|$release_version|g" \
    -e "s|@SHA256@|$dmg_sha|g" \
    "$repository_root/packaging/channels/homebrew/shenview.rb.in" > "$cask_dir/shenview.rb"
fi

if check_clean_source; then
  source_dirty=false
else
  source_dirty=true
fi
bundle_identifier=$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")
created_at=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
dmg_size=$(stat -f%z "$dmg")
macos_version=$(sw_vers -productVersion)
if command -v xcodebuild >/dev/null; then
  xcode_version=$(xcodebuild -version 2>/dev/null | head -n 1 || true)
else
  xcode_version=unavailable
fi
if [[ $sign_identity == - ]]; then
  signing=ad-hoc
else
  signing=developer-id
fi

SOURCE_COMMIT="$source_commit" SOURCE_DIRTY="$source_dirty" VERSION="$version" \
RELEASE_VERSION="$release_version" SHORT_VERSION="$short_version" BUILD_NUMBER="$build_number" \
DMG="$dmg_name" DMG_SHA="$dmg_sha" DMG_SIZE="$dmg_size" NOTARIZED="$notarized" \
NOTARIZATION_ID="$notarization_id" GATEKEEPER="$gatekeeper" CODEC_COUNT="$codec_count" \
CREATED_AT="$created_at" MACOS_VERSION="$macos_version" XCODE_VERSION="$xcode_version" \
SIGNING="$signing" BUNDLE_IDENTIFIER="$bundle_identifier" \
DISTRIBUTION_CHANNEL="$distribution_channel" FIRST_OPEN="$first_open" \
python3 - "$output_root/release.json" <<'PY'
import json
import os
import sys

payload = {
    'version': os.environ['VERSION'],
    'releaseVersion': os.environ['RELEASE_VERSION'],
    'shortVersion': os.environ['SHORT_VERSION'],
    'buildNumber': os.environ['BUILD_NUMBER'],
    'platform': 'macos-arm64',
    'architecture': 'arm64',
    'minimumMacOS': '15.0',
    'bundleIdentifier': os.environ['BUNDLE_IDENTIFIER'],
    'distributionChannel': os.environ['DISTRIBUTION_CHANNEL'],
    'firstOpen': os.environ['FIRST_OPEN'] or None,
    'dmg': os.environ['DMG'],
    'sha256': os.environ['DMG_SHA'],
    'sizeBytes': int(os.environ['DMG_SIZE']),
    'bundledCodecs': int(os.environ['CODEC_COUNT']),
    'sourceCommit': os.environ['SOURCE_COMMIT'],
    'sourceDirty': os.environ['SOURCE_DIRTY'] == 'true',
    'signing': os.environ['SIGNING'],
    'notarized': os.environ['NOTARIZED'] == 'true',
    'notarizationId': os.environ['NOTARIZATION_ID'] or None,
    'gatekeeper': os.environ['GATEKEEPER'],
    'macOSVersion': os.environ['MACOS_VERSION'],
    'xcodeVersion': os.environ['XCODE_VERSION'],
    'createdAt': os.environ['CREATED_AT'],
}
with open(sys.argv[1], 'w', encoding='utf-8') as stream:
    json.dump(payload, stream, indent=2)
    stream.write('\n')
PY

cp "$work/verify/signing.txt" "$output_root/signing.txt"
cp "$work/verify/entitlements.plist" "$output_root/entitlements.plist"
cp "$work/verify/bundle-compare.json" "$output_root/bundle-compare.json"
cp "$work/verify/licenses-compare.json" "$output_root/licenses-compare.json"
cp "$work/verify/hdiutil-verify-final.txt" "$output_root/dmg-verify.txt"
rm -f "$output_root/gatekeeper.txt" "$output_root/notarization.json" \
  "$output_root/notarization-log.json" "$output_root/signing-dmg.txt"
for evidence in gatekeeper.txt notarization.json notarization-log.json signing-dmg.txt; do
  if [[ -f "$work/verify/$evidence" ]]; then
    cp "$work/verify/$evidence" "$output_root/$evidence"
  fi
done

echo "DMG: $dmg"
echo "SHA256: $dmg_sha"
echo "Output: $output_root"
