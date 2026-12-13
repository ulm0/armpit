#!/bin/bash
# Local CI: regenerate the project, start the test stubs, run iOS/tvOS/watchOS tests and the Mac Catalyst build.
# Usage: scripts/test-all.sh [build-dir]   (own build dir avoids the shared DerivedData lock)
set -uo pipefail
cd "$(dirname "$0")/.."
X="/Volumes/External Data/Xcode/armpit-test-all" # the bigger volume when mounted
[ -d "/Volumes/External Data" ] || X="$PWD/build/test-all"
B="${1:-$X}"; mkdir -p "$B"
sim() { # newest available simulator of a device-type pattern; created on first use
  local id; id=$(xcrun simctl list devices available | grep "armpit-test-$1 " | grep -oE '[0-9A-F-]{36}' | head -1)
  [ -n "$id" ] || id=$(xcrun simctl create "armpit-test-$1" \
    "$(xcrun simctl list devicetypes | grep -oE "com.apple.CoreSimulator.SimDeviceType.$2[^)]*" | tail -1)" \
    "$(xcrun simctl list runtimes available | grep -oE "com.apple.CoreSimulator.SimRuntime.$3-[0-9-]+" | tail -1)")
  xcrun simctl bootstatus "$id" -b >/dev/null 2>&1 # a cold first boot otherwise fails the app launch
  echo "$id"
}
# the armpit-test-* sims and stub ports are shared by every checkout: one run at a time
L=/tmp/armpit-test-all.lock # fixed path: TMPDIR differs per session
until mkdir "$L" 2>/dev/null; do
  [ -n "$(find "$L" -maxdepth 0 -mmin +30 2>/dev/null)" ] && rmdir "$L" # stale lock from a killed run
  sleep 5
done
STUBS=; trap '[ -n "$STUBS" ] && kill $STUBS 2>/dev/null; rmdir "$L"' EXIT
xcodegen generate -q || exit 1
bash scripts/check-strings-dupes.sh || exit 1
# same gate as the PR's swiftlint job: error-severity violations fail
if command -v swiftlint >/dev/null; then e=$(swiftlint lint --quiet 2>/dev/null | grep ' error: '); [ -z "$e" ] || { echo "$e"; exit 1; }; fi
python3 -I scripts/test-stubs.py >/dev/null 2>&1 & STUBS=$!
fail=0
run() { echo "== $1 ($3)"
  xcodebuild -project Armpit.xcodeproj -scheme "$1" -destination "$2" -derivedDataPath "$B/dd" \
    SYMROOT="$B/sym" OBJROOT="$B/obj" "$3" 2>&1 | grep -E 'error:|TEST (SUCCEEDED|FAILED)|BUILD (SUCCEEDED|FAILED)' | tail -3
  [ "${PIPESTATUS[0]}" -eq 0 ] || fail=1; }
run Armpit "id=$(sim iphone iPhone-18-Pro iOS)" test
run ArmpitTV "id=$(sim tv Apple-TV-4K-3rd-generation-4K tvOS)" test
run ArmpitWatch "id=$(sim watch Apple-Watch-Series-12-46mm watchOS)" test
run Armpit "platform=macOS,variant=Mac Catalyst" build
exit $fail
