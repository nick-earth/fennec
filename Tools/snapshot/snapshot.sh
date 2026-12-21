#!/bin/sh
# Redraws the README pictures in docs/ (panel-dark.png and panel-light.png) from the app's
# own views with made-up apps. Run it after changing how the panel or the face looks.
# Tools/snapshot/snapshot.sh <folder> --menubar draws into another folder, with the menu bar item too (the media pack).
set -e
[ -n "$1" ] && { mkdir -p "$1"; OUT="$(cd "$1" && pwd)"; }
cd "$(dirname "$0")/../.."
OUT="${OUT:-$PWD/docs}"
B=$(mktemp -d)
trap 'rm -rf "$B"' EXIT
for f in Sources/*.swift; do [ "$(basename "$f")" = main.swift ] || cp "$f" "$B/"; done
cp Tools/snapshot/main.swift "$B/main.swift"
swiftc -swift-version 5 -D SNAPSHOT "$B"/*.swift -o "$B/snapshot" 2>&1 | grep -v warning || true
"$B/snapshot" "$OUT" $2
echo "drew the pictures in $OUT"
