#!/bin/bash
# CI entry: package the community preview DMG from the Release app.
# shellcheck disable=SC1007
set -euo pipefail

script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec bash "$script_directory/../release/package_macos.sh" --skip-build "$@"
