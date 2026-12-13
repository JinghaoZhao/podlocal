#!/usr/bin/env bash
set -euo pipefail

# Package a compiled native PodLocal.app into a clean drag-to-Applications .dmg
# Usage:
#   bash packaging/macos/build_macos_dmg.sh <path/to/PodLocal.app> [out.dmg]

APP_PATH="${1:?Usage: build_macos_dmg.sh <path/to/PodLocal.app> [output.dmg]}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
OUT_DMG="${2:-${REPO_ROOT}/dist/PodLocal-macOS-Universal.dmg}"

if [[ ! -d "${APP_PATH}" ]]; then
  echo "App bundle not found: ${APP_PATH}" >&2
  exit 1
fi

mkdir -p "$(dirname "${OUT_DMG}")"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

cp -a "${APP_PATH}" "${STAGE_DIR}/PodLocal.app"
ln -s /Applications "${STAGE_DIR}/Applications"

rm -f "${OUT_DMG}"
hdiutil create \
  -volname "PodLocal" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${OUT_DMG}"

ls -lh "${OUT_DMG}"
