#!/usr/bin/env bash
set -euo pipefail

# Build, archive, and optionally upload PodLocal iOS to TestFlight.
# Usage:
#   bash apps/ios/scripts/archive_and_upload.sh --archive-only
#   bash apps/ios/scripts/archive_and_upload.sh --upload
#
# Optional headless CI / App Store Connect API Key env vars (never commit secrets!):
#   ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_XXXXXXXXXX.p8
#   ASC_KEY_ID=XXXXXXXXXX
#   ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${IOS_ROOT}/build"
ARCHIVE_PATH="${BUILD_DIR}/PodLocal.xcarchive"
EXPORT_DIR="${BUILD_DIR}/export"
EXPORT_PLIST="${IOS_ROOT}/ExportOptions-TestFlight.plist"

MODE="archive-only"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --archive-only)
      MODE="archive-only"
      shift
      ;;
    --upload)
      MODE="upload"
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      echo "Usage: $0 [--archive-only | --upload]" >&2
      exit 1
      ;;
  esac
done

echo "[1/3] Running static release validation..."
python3 "${SCRIPT_DIR}/validate_ios_release.py"

mkdir -p "${BUILD_DIR}"
rm -rf "${ARCHIVE_PATH}" "${EXPORT_DIR}"

AUTH_ARGS=()
if [[ -n "${ASC_KEY_PATH:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
  AUTH_ARGS=(
    -authenticationKeyPath "${ASC_KEY_PATH}"
    -authenticationKeyID "${ASC_KEY_ID}"
    -authenticationKeyIssuerID "${ASC_ISSUER_ID}"
  )
fi

echo "[2/3] Archiving PodLocal (Release, generic/platform=iOS)..."
ARCHIVE_SIGN_FLAGS=(-allowProvisioningUpdates)
if [[ "${MODE}" == "archive-only" ]]; then
  # Allow local unsigned archive smoke check when App ID isn't yet registered in ASC,
  # or automatically sign if profiles are already provisioned.
  if [[ "${FORCE_UNSIGNED:-0}" == "1" ]]; then
    ARCHIVE_SIGN_FLAGS=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
  fi
fi

xcodebuild archive \
  -project "${IOS_ROOT}/PodLocal.xcodeproj" \
  -scheme PodLocal \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "${ARCHIVE_PATH}" \
  ${ARCHIVE_SIGN_FLAGS[@]+"${ARCHIVE_SIGN_FLAGS[@]}"} \
  ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"}

echo "Archive created at: ${ARCHIVE_PATH}"

if [[ "${MODE}" == "archive-only" ]]; then
  echo "[3/3] Archive-only mode complete. Ready for TestFlight upload once 'madvincent.ai.podlocal' exists in App Store Connect."
  exit 0
fi

echo "[3/3] Uploading archive to App Store Connect / TestFlight..."
xcodebuild -exportArchive \
  -archivePath "${ARCHIVE_PATH}" \
  -exportOptionsPlist "${EXPORT_PLIST}" \
  -exportPath "${EXPORT_DIR}" \
  -allowProvisioningUpdates \
  ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"}

echo "TestFlight upload complete! Check App Store Connect -> TestFlight in ~5-15 minutes."
