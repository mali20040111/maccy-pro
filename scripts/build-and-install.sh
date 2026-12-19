#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DATA="${REPO_ROOT}/.build/DerivedData"
APP_SRC="${DERIVED_DATA}/Build/Products/Release/Maccy.app"
# Never build over, log into, or deep-sign a redirected output. Recheck the
# product after Xcode returns: it may not have existed during the first check.
verify_build_path() {
  local path
  for path in "${REPO_ROOT}/.build" "${REPO_ROOT}/.build/last-build.log" "${DERIVED_DATA}" \
    "${DERIVED_DATA}/Build" "${DERIVED_DATA}/Build/Products" "${DERIVED_DATA}/Build/Products/Release" "${APP_SRC}"; do
    if [[ -L "${path}" ]]; then
      printf 'Refusing build output through symbolic link: %s\n' "${path}" >&2
      return 1
    fi
  done
}
verify_build_path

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
verify_build_path

if [[ ! -d "${APP_SRC}" ]]; then
  echo "ERROR: Built app not found at ${APP_SRC}" >&2
  exit 1
fi

echo "==> Deep-signing bundle (including Sparkle.framework) with identity: ${SIGN_ID}"
codesign --force --deep --sign "${SIGN_ID}" "${APP_SRC}"

# Build before touching the installed copy. The installer stages and verifies the
# new signed bundle alongside the destination, then exchanges the two atomically.
INSTALLER="$(mktemp -d "${TMPDIR:-/tmp}/maccy-installer.XXXXXXXX")"
trap '/bin/rm -f "$INSTALLER/install-maccy"; /bin/rmdir "$INSTALLER" || true' EXIT
/usr/bin/xcrun swiftc -parse-as-library \
  "${REPO_ROOT}/scripts/MaccyInstallTransaction.swift" \
  "${REPO_ROOT}/scripts/InstallMaccy.swift" -o "${INSTALLER}/install-maccy"
"${INSTALLER}/install-maccy" "${APP_SRC}"
