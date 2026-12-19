#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DATA="${REPO_ROOT}/.build/DerivedData"
APP_SRC="${DERIVED_DATA}/Build/Products/Release/Maccy.app"
APP_DST="/Applications/Maccy.app"

# Auto-detect persistent local cert if you created one in Keychain Access ("Maccy Local Dev"),
# otherwise fall back to ad-hoc signing ("-").
SIGN_ID="${SIGN_IDENTITY:-}"
if [[ -z "${SIGN_ID}" ]]; then
  if security find-identity -v -p codesigning | grep -q "Maccy Local Dev"; then
    SIGN_ID="Maccy Local Dev"
  else
    SIGN_ID="-"
  fi
fi

echo "==> Building Maccy (Release) with signing identity: ${SIGN_ID}"
BUILD_LOG="${REPO_ROOT}/.build/last-build.log"
mkdir -p "${REPO_ROOT}/.build"
if ! xcodebuild \
  -project "${REPO_ROOT}/Maccy.xcodeproj" \
  -scheme Maccy \
  -configuration Release \
  -derivedDataPath "${DERIVED_DATA}" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  DEVELOPMENT_TEAM="" \
  build > "${BUILD_LOG}" 2>&1; then
  echo "❌ BUILD FAILED! Errors:" >&2
  grep -C 2 -E "error:|BUILD FAILED" "${BUILD_LOG}" | head -n 60 >&2
  exit 1
fi
echo "✅ BUILD SUCCEEDED"

if [[ ! -d "${APP_SRC}" ]]; then
  echo "ERROR: Built app not found at ${APP_SRC}" >&2
  exit 1
fi

echo "==> Deep-signing bundle (including Sparkle.framework) with identity: ${SIGN_ID}"
codesign --force --deep --sign "${SIGN_ID}" "${APP_SRC}"

echo "==> Stopping running Maccy..."
osascript -e 'tell application "Maccy" to quit' 2>/dev/null || true
sleep 1
pkill -x Maccy 2>/dev/null || true
sleep 0.5

echo "==> Installing to ${APP_DST}..."
rm -rf "${APP_DST}"
ditto "${APP_SRC}" "${APP_DST}"

LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREG}" ]]; then
  "${LSREG}" -u "${APP_SRC}" >/dev/null 2>&1 || true
  "${LSREG}" -f "${APP_DST}" >/dev/null 2>&1 || true
fi
rm -rf "${APP_SRC}"

echo "==> Launching Maccy..."
open -a "${APP_DST}"
echo "✅ Done! Maccy installed and launched."
