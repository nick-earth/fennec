#!/bin/sh
# Runs Fennec's checks (Tests/main.swift) with the app's own code: ./test.sh
# Needs build/Fennec.app (./build.sh) for the signature checks. The newest published Fennec.zip is downloaded from
# GitHub so updates are also checked against a real signed, notarized release; without network those checks are skipped.
set -e
cd "$(dirname "$0")"
[ -d build/Fennec.app ] || ./build.sh
B="$(mktemp -d)"
trap 'rm -rf "$B"' EXIT
for f in Sources/*.swift; do [ "$(basename "$f")" = main.swift ] || cp "$f" "$B/"; done
cp Tests/main.swift "$B/main.swift"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos15.0" "$B"/*.swift -o build/fennec-test
ZIP=""
if curl -fsSL --max-time 60 -o build/published.zip https://github.com/nick-earth/fennec/releases/latest/download/Fennec.zip; then ZIP=build/published.zip; fi
build/fennec-test "$B/work" $ZIP
