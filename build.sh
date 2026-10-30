#!/bin/sh
# Regenerates the Xcode project from project.yml, then:
#   ./build.sh        build for a generic iOS device (unsigned) and for the iOS Simulator
#   ./build.sh test   run the unit tests on an available iPhone simulator (headless)
set -e
cd "$(dirname "$0")"
xcodegen generate --quiet

PROJECT=Prompter.xcodeproj
SCHEME=Prompter

simulator_id() {
    xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["devices"]
for runtime, devices in sorted(runtimes.items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for device in devices:
        if device["name"].startswith("iPhone"):
            print(device["udid"])
            sys.exit(0)
sys.exit("No available iPhone simulator. Install one in Xcode > Settings > Components.")
'
}

case "$1" in
    test)
        SIM=$(simulator_id)
        echo "Testing on simulator $SIM"
        xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination "id=$SIM" test
        ;;
    "")
        xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination 'generic/platform=iOS' -configuration Debug CODE_SIGNING_ALLOWED=NO build
        xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build
        ;;
    *)
        echo "Usage: ./build.sh [test]" >&2
        exit 2
        ;;
esac
