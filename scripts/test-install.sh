#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/maccy-install-check.XXXXXXXX")"
trap '/bin/rm -f "$tmp/check" "$tmp/installer"; /bin/rmdir "$tmp" || true' EXIT
/usr/bin/xcrun swiftc -parse-as-library "$root/scripts/MaccyInstallTransaction.swift" "$root/scripts/InstallMaccy.swift" -o "$tmp/installer"
/usr/bin/xcrun swiftc -parse-as-library "$root/scripts/MaccyInstallTransaction.swift" "$root/scripts/tests/MaccyInstallTests.swift" -o "$tmp/check"
"$tmp/check"
/bin/bash "$root/scripts/tests/check-build-path.sh" "$root/scripts/build-and-install.sh"
