#!/bin/bash
# Verifies a DMG, then installs, optionally launches, and removes an isolated copy.
# shellcheck disable=SC1007,SC1091,SC2115,SC2154
set -euo pipefail

script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$script_directory/../paths.sh"

usage() {
  cat <<'EOF'
Usage: bash tool/check/macos_dmg_smoke.sh [options]

Options:
  --dmg <path>   DMG to verify. Defaults to the newest macOS DMG under artifacts.
  --launch       Start the installed copy and require it to stay alive for 8 seconds.
  --keep         Keep temporary logs and comparison files.
  -h, --help     Show this help.
EOF
}

fail() {
  echo "error: $*" >&2
  exit 1
}

dmg=""
launch=0
keep=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dmg)
      [[ $# -ge 2 ]] || fail '--dmg requires a path'
      dmg=$2
      shift 2
      ;;
    --launch)
      launch=1
      shift
      ;;
    --keep)
      keep=1
      shift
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

[[ $(uname -s) == Darwin ]] || fail 'DMG verification requires macOS'
for command in codesign ditto hdiutil lipo plutil shasum; do
  command -v "$command" >/dev/null || fail "missing required command: $command"
done
command -v python3 >/dev/null || fail 'missing required command: python3'

if [[ -z $dmg ]]; then
  dmg=$(find "$repository_root/artifacts/releases" -path '*/macos-arm64/*/*.dmg' -type f -print0 2>/dev/null |
    xargs -0 stat -f '%m %N' 2>/dev/null | sort -n | tail -n 1 | cut -d' ' -f2-)
fi
[[ -n $dmg ]] || fail 'no macOS DMG found under artifacts/releases'
[[ -f $dmg ]] || fail "DMG not found: $dmg"
dmg=$(CDPATH= cd -- "$(dirname -- "$dmg")" && pwd)/$(basename -- "$dmg")
dmg_sha=$(shasum -a 256 "$dmg" | awk '{ print $1 }')
manifest_dir=$(dirname -- "$dmg")
if [[ -f "$manifest_dir/SHA256SUMS.txt" ]]; then
  expected_sha=$(awk '{ print $1; exit }' "$manifest_dir/SHA256SUMS.txt")
  [[ $expected_sha == "$dmg_sha" ]] || fail 'SHA256SUMS.txt does not match the DMG'
fi
if [[ -f "$manifest_dir/release.json" ]]; then
  python3 - "$manifest_dir/release.json" "$dmg_sha" "$(basename -- "$dmg")" <<'PY'
import json
import sys

manifest, sha, name = sys.argv[1:]
data = json.load(open(manifest, encoding='utf-8'))
if (data.get('sha256') != sha or data.get('dmg') != name
        or data.get('platform') != 'macos-arm64'
        or data.get('architecture') != 'arm64'
        or data.get('minimumMacOS') != '15.0'):
    raise SystemExit('release.json does not match the DMG')
channel = data.get('distributionChannel')
if channel not in (None, 'community-preview', 'signed'):
    raise SystemExit(f'unexpected distribution channel: {channel}')
if channel == 'community-preview' and data.get('firstOpen') != 'FIRST-OPEN.txt':
    raise SystemExit('community preview release.json is missing firstOpen')
PY
fi
distribution_channel=""
first_open_guide=false
if [[ -f "$manifest_dir/release.json" ]]; then
  distribution_channel=$(python3 -c \
    'import json, sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get("distributionChannel", ""))' \
    "$manifest_dir/release.json")
fi
if [[ $distribution_channel == community-preview ]]; then
  [[ -f "$manifest_dir/FIRST-OPEN.txt" ]] ||
    fail 'community preview first-open guide is missing from the artifact directory'
fi

work="$repository_root/build/check/macos-dmg-smoke"
rm -rf "$work"
mkdir -p "$work/mount" "$work/install"
mount_point="$work/mount"
mounted=0
cleanup() {
  if [[ $mounted -eq 1 ]]; then
    hdiutil detach "$mount_point" -quiet 2>/dev/null ||
      hdiutil detach "$mount_point" -force -quiet 2>/dev/null || true
    mounted=0
  fi
  if [[ $keep -eq 0 ]]; then
    if [[ -n $work ]]; then
      rm -rf "$work"
    fi
  fi
}
trap cleanup EXIT

hdiutil verify "$dmg" > "$work/hdiutil-verify.txt"
mounted=1
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount_point" "$dmg" \
  > "$work/hdiutil-attach.txt"

app="$mount_point/ShenView.app"
[[ -d $app ]] || fail 'ShenView.app is missing from the DMG'
[[ -L "$mount_point/Applications" ]] || fail 'Applications link is missing from the DMG'
[[ $(readlink "$mount_point/Applications") == /Applications ]] || fail 'Applications link has an unexpected target'
[[ -f "$mount_point/Licenses/LICENSE" ]] || fail 'project license is missing from the DMG'
[[ -s "$mount_point/Licenses/NOTICES" ]] || fail 'Flutter notices are missing from the DMG'
[[ -s "$mount_point/Licenses/README.txt" ]] || fail 'license README is missing from the DMG'
[[ -n $(find "$mount_point/Licenses/codecs" -type f -print -quit) ]] ||
  fail 'native licenses are missing from the DMG'
cmp -s "$mount_point/Licenses/LICENSE" "$repository_root/LICENSE" ||
  fail 'project license does not match the repository license'
if [[ -f "$mount_point/FIRST-OPEN.txt" ]]; then
  first_open="$mount_point/FIRST-OPEN.txt"
  [[ -s $first_open ]] || fail 'community preview first-open guide is empty'
  grep -q 'Open Anyway' "$first_open" || fail 'first-open guide is missing the English approval step'
  grep -q '仍要打开' "$first_open" || fail 'first-open guide is missing the Chinese approval step'
  if [[ -f "$manifest_dir/FIRST-OPEN.txt" ]]; then
    cmp -s "$manifest_dir/FIRST-OPEN.txt" "$first_open" ||
      fail 'first-open guide in the DMG does not match the artifact directory'
  fi
  first_open_guide=true
elif [[ $distribution_channel == community-preview ]]; then
  fail 'community preview first-open guide is missing from the DMG'
fi

executable="$app/Contents/MacOS/ShenView"
info="$app/Contents/Info.plist"
[[ -x $executable ]] || fail 'ShenView executable is missing'
[[ "$(plutil -extract LSMinimumSystemVersion raw -o - "$info")" == 15.0 ]] ||
  fail 'DMG app does not target macOS 15.0'
[[ "$(lipo -archs "$executable")" == arm64 ]] || fail 'DMG app is not arm64-only'
codesign --verify --deep --strict "$app" || fail 'DMG app signature verification failed'
[[ -f "$app/Contents/Resources/LICENSE" ]] || fail 'project license is missing from the app bundle'
cmp -s "$app/Contents/Resources/LICENSE" "$repository_root/LICENSE" ||
  fail 'app project license does not match the repository license'
entitlements=$(codesign -d --entitlements :- "$app" 2>/dev/null || true)
if grep -q 'com.apple.security.app-sandbox' <<<"$entitlements"; then
  fail 'DMG app must not enable App Sandbox'
fi
if grep -q 'com.apple.security.get-task-allow' <<<"$entitlements"; then
  fail 'DMG app must not carry get-task-allow'
fi
[[ -d "$app/Contents/Resources/codecs/licenses" ]] || fail 'app native license directory is missing'
python3 "$repository_root/tool/release/compare_macos_trees.py" \
  "$mount_point/Licenses/codecs" "$app/Contents/Resources/codecs/licenses" \
  > "$work/codecs-licenses-compare.json"

install_root="$work/install"
ditto "$app" "$install_root/ShenView.app"
codesign --verify --deep --strict "$install_root/ShenView.app" ||
  fail 'installed app signature verification failed'
python3 "$repository_root/tool/release/compare_macos_trees.py" \
  "$app" "$install_root/ShenView.app" > "$work/install-compare.json"

hdiutil detach "$mount_point" -quiet
mounted=0

launched=false
if [[ $launch -eq 1 ]]; then
  test_home="$work/home"
  mkdir -p "$test_home" "$test_home/tmp"
  if ! (
    HOME="$test_home" CFFIXED_USER_HOME="$test_home" TMPDIR="$test_home/tmp" \
      "$install_root/ShenView.app/Contents/MacOS/ShenView" &
    pid=$!
    sleep 8
    if ! kill -0 "$pid" 2>/dev/null; then
      wait "$pid" 2>/dev/null || true
      exit 1
    fi
    kill "$pid" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.5
    done
    kill -9 "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  ) > "$work/launch.log" 2>&1; then
    cat "$work/launch.log" >&2
    fail 'installed app exited during the launch window'
  fi
  launched=true
fi

if [[ -n $work ]]; then
  rm -rf "$install_root/ShenView.app" "$work/home"
fi
[[ ! -e "$install_root/ShenView.app" ]] || fail 'installed app was not removed'

receipt_directory="$repository_root/artifacts/check/macos-dmg-smoke"
mkdir -p "$receipt_directory"
receipt="$receipt_directory/receipt.json"
python3 - "$receipt" "$dmg" "$dmg_sha" "$launched" "$work/install-compare.json" \
  "$distribution_channel" "$first_open_guide" <<'PY'
import json
import sys

receipt, dmg, sha, launched, compare, channel, first_open = sys.argv[1:]
comparison = json.load(open(compare, encoding='utf-8'))
payload = {
    'dmg': dmg,
    'sha256': sha,
    'distributionChannel': channel or None,
    'firstOpenGuide': first_open == 'true',
    'mountedAppVerified': True,
    'installedAppVerified': comparison['identical'],
    'entries': comparison['entries'],
    'launched': launched == 'true',
    'uninstalled': True,
    'cleanDevice': False,
    'note': 'Isolated install, launch and uninstall check on the build host. '
            'Clean-device acceptance still needs a fresh macOS 15+ Apple silicon Mac.',
}
with open(receipt, 'w', encoding='utf-8') as stream:
    json.dump(payload, stream, indent=2)
    stream.write('\n')
print(json.dumps(payload, indent=2))
PY

echo "Receipt: $receipt"
