#!/bin/bash
# Run the real wrapper in a disposable checkout. Sentinels never build, sign, or launch an app.
set -euo pipefail
source_wrapper="$1"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/maccy-path-check.XXXXXXXX")"
trap '/bin/rm -rf "$tmp"' EXIT
for mode in prebuild presign; do
  repo="$tmp/$mode"; mkdir -p "$repo/scripts" "$repo/.build" "$repo/mock" "$repo/unrelated"
  cp "$source_wrapper" "$repo/scripts/build-and-install.sh"
  printf 'keep\n' >"$repo/unrelated/note"
  if [[ "$mode" == prebuild ]]; then ln -s "$repo/unrelated" "$repo/.build/DerivedData"; fi
  cat >"$repo/mock/xcodebuild" <<'MOCK'
#!/bin/bash
set -eu
printf 'called\n' > "$FIXTURE/build-called"
[[ "$MODE" == presign ]] || exit 59
d="$FIXTURE/.build/DerivedData/Build/Products/Release"
mkdir -p "$d"
ln -s "$FIXTURE/unrelated" "$d/Maccy.app"
MOCK
  cat >"$repo/mock/codesign" <<'MOCK'
#!/bin/bash
printf 'called\n' > "$FIXTURE/sign-called"
exit 60
MOCK
  chmod +x "$repo/mock/xcodebuild" "$repo/mock/codesign"
  if MODE="$mode" FIXTURE="$repo" SIGN_IDENTITY=- PATH="$repo/mock:/usr/bin:/bin" /bin/bash "$repo/scripts/build-and-install.sh" >"$repo/check.log" 2>&1; then
    echo "unexpected success: $mode"; exit 1
  fi
  if [[ "$mode" == prebuild && -e "$repo/build-called" ]]; then echo "FAIL: build followed pre-existing linked output"; exit 1; fi
  if [[ "$mode" == presign && ! -e "$repo/build-called" ]]; then echo "FAIL: did not reach simulated build"; exit 1; fi
  [[ ! -e "$repo/sign-called" && "$(/bin/cat "$repo/unrelated/note")" == keep ]]
  /usr/bin/grep -q 'Refusing.*symbolic link' "$repo/check.log"
  echo "PASS wrapper refuses linked output: $mode"
done
