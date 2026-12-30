#!/bin/zsh
# Build the app and tests, then run the tests in the simulator:
#   ./test.sh [simulator name] [derived data folder] [FreeParkTests.ClassName | All]
# The build folder can't be under ~/Documents: macOS blocks the simulator from reading it, and the run hangs.
set -o pipefail
cd "${0:a:h}"
sim=${1:-iPhone 17}; dd=${2:-$HOME/Library/Caches/FreePark-build}; only=${3:-All}
python3 ../tools/build_app_streets.py || exit 1
xcodegen generate -q || exit 1
xcrun simctl boot "$sim" 2>/dev/null
xcodebuild build -quiet -project FreePark.xcodeproj -scheme FreePark \
  -destination "platform=iOS Simulator,name=$sim" -derivedDataPath "$dd" 2>&1 | grep -E "error:|warning: |BUILD FAILED"
[[ ${pipestatus[1]} -eq 0 ]] || exit 1
xctest="$(xcode-select -p)/Platforms/iPhoneSimulator.platform/Developer/Library/Xcode/Agents/xctest"
products=$(cd "$dd/Build/Products/Debug-iphonesimulator" && pwd)
# perl's alarm stops a stuck run after 90 seconds.
perl -e 'alarm 90; exec @ARGV' xcrun simctl spawn "$sim" "$xctest" -XCTest "$only" "$products/FreeParkTests.xctest" 2>&1 |
  grep -E "error:|Test Case.*(passed|failed)|Executed|rror"
result=${pipestatus[1]}
[[ $result -eq 0 ]] || echo "TESTS FAILED OR DID NOT FINISH (exit $result)"
exit $result
