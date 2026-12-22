#!/bin/sh
# ./build.sh            universal build/Fennec.app and build/Fennec.zip
# ./build.sh install    the same, then copies it to /Applications and opens it
# ./build.sh release    signed and notarized by Apple, so it opens normally on any Mac (needs the one-time setup below)
#                       (to publish one, use ./release.sh, which calls this)
# ./build.sh scan       only compiles the app's code, once, for GitHub's code scanning (.github/workflows/codeql.yml)
set -e
cd "$(dirname "$0")"
MODE="$1"
ID=earth.nick.fennec
NAME=Fennec
ARCHS="arm64 x86_64"
FLAGS=""
if [ "$MODE" = scan ]; then
  # Code scanning studies every compile in great detail, which takes minutes each. It needs to see the app's code once:
  # not the icon maker, and not a second time for Intel Macs.
  mkdir -p build
  swiftc -swift-version 5 -Onone -whole-module-optimization -target "$(uname -m)-apple-macos15.0" Sources/*.swift -o build/scan
  rm -f build/scan
  exit 0
fi
if [ "$MODE" = release ]; then
  # One-time setup: 1. a "Developer ID Application" certificate for team SWL693359D in the keychain
  # 2. the team's default App Store Connect API key saved for notarizing (one key for every app):
  #    xcrun notarytool store-credentials notary --key AuthKey_XXXX.p8 --key-id XXXX --issuer <issuer-id>
  TEAM="${TEAM:-SWL693359D}"
  PROFILE="${NOTARY_PROFILE:-notary}"
  IDENTITY="$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application: .* ($TEAM)\)\"/\1/p" | head -1)"
  [ -n "$IDENTITY" ] || { echo "No \"Developer ID Application\" certificate for team $TEAM on this Mac." >&2; exit 1; }
  # GitHub Actions passes the key itself (NOTARY_KEY, NOTARY_KEY_ID, NOTARY_ISSUER); on a Mac it's the saved profile.
  if [ -n "$NOTARY_KEY" ]; then
    NOTARY="--key $NOTARY_KEY --key-id $NOTARY_KEY_ID --issuer $NOTARY_ISSUER"
  else
    NOTARY="--keychain-profile $PROFILE"
  fi
  xcrun notarytool history $NOTARY >/dev/null 2>&1 || { echo "Can't reach Apple's notary service with the saved key (see the setup above)." >&2; exit 1; }
  # UPDATE_TEST=1 makes a build whose updater can be pointed at a test feed. Never publish one.
  [ "$UPDATE_TEST" = 1 ] && FLAGS="-D UPDATE_TEST"
fi
# The version comes from the newest tag (v1.2.0 → 1.2.0) unless VERSION is given; the build number is the commit count,
# which only ever goes up, so macOS and the updater can always tell which build is newer.
VERSION="${VERSION:-$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null | sed 's/^v//')}"
VERSION="${VERSION:-1.0.0}"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
APP="build/$NAME.app"
rm -rf "$APP" build/Fennec.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/Fennec.iconset

swiftc -swift-version 5 -parse-as-library Sources/Shapes.swift Sources/Art.swift Tools/make-icon.swift -o build/make-icon
build/make-icon build/Fennec.iconset
iconutil -c icns build/Fennec.iconset -o "$APP/Contents/Resources/Fennec.icns"
# Light, dark and tinted versions (macOS 26+) need actool, which only comes with full Xcode 26 or later.
rm -rf build/Fennec.icon build/icon-out
build/make-icon layers build/Fennec.icon
THEMED=""
if xcrun --find actool >/dev/null 2>&1; then
  mkdir -p build/icon-out
  xcrun actool "$PWD/build/Fennec.icon" --compile "$PWD/build/icon-out" --app-icon Fennec --platform macosx --target-device mac \
    --minimum-deployment-target 15.0 --output-partial-info-plist "$PWD/build/icon-out/partial.plist" \
    --output-format human-readable-text --errors --warnings || true
  # actool can fail and still exit 0, so look for what it should have made.
  if [ -f build/icon-out/Assets.car ]; then
    cp build/icon-out/Assets.car "$APP/Contents/Resources/"
    THEMED="<key>CFBundleIconName</key><string>Fennec</string>"
  else
    echo "actool made no Assets.car" >&2; exit 1
  fi
else
  echo "No Xcode here: using the light icon only"
fi

SLICES=""
JOBS=""
for ARCH in $ARCHS; do   # both at once
  swiftc -swift-version 5 -O -whole-module-optimization $FLAGS -target "$ARCH-apple-macos15.0" Sources/*.swift -o "build/$NAME-$ARCH" &
  JOBS="$JOBS $!"
  SLICES="$SLICES build/$NAME-$ARCH"
done
for JOB in $JOBS; do wait "$JOB"; done
lipo -create $SLICES -output "$APP/Contents/MacOS/$NAME"
rm -f $SLICES

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>Fennec</string>
  $THEMED
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAudioCaptureUsageDescription</key><string>Fennec hears an app's sound so it can play it at the volume and on the speakers you choose. Nothing is recorded or sent anywhere.</string>
  <key>NSHumanReadableCopyright</key><string>© 2026 nick.earth · Free and open source (MIT)</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# The hardened runtime stops other programs tampering with the app while it runs. Apple also requires it for notarizing.
if [ "$MODE" = release ]; then
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
else
  # A development certificate if there is one: macOS ties the audio permission to the signature, and an unsigned build
  # would have to ask again every time it's built.
  DEV="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -1)"
  codesign --force --options runtime --sign "${DEV:--}" "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP"

rm -f build/Fennec.zip
ditto -c -k --keepParent "$APP" build/Fennec.zip
if [ "$MODE" = release ]; then
  echo "Sending to Apple for notarizing, usually a few minutes"
  xcrun notarytool submit build/Fennec.zip $NOTARY --wait | tee build/notarize.txt
  # notarytool can finish happily with a rejected app, so read what it decided.
  grep -q "status: Accepted" build/notarize.txt || { rm -f build/Fennec.zip; echo "Apple didn't accept it. See why: xcrun notarytool log <id above> $NOTARY" >&2; exit 1; }
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose "$APP"
  rm -f build/Fennec.zip
  ditto -c -k --keepParent "$APP" build/Fennec.zip
  # The disk image is for people downloading by hand: it opens as a window with Fennec beside a link to Applications.
  # (The zip is what the built-in updater downloads.)
  rm -rf build/dmg build/Fennec.dmg
  mkdir build/dmg
  cp -R "$APP" build/dmg/
  ln -s /Applications build/dmg/Applications
  # Finder's layout for the window and its picture (Tools/dmg/make.sh explains how they were made)
  cp Tools/dmg/DS_Store build/dmg/.DS_Store
  cp Tools/dmg/background.tiff build/dmg/.background.tiff
  cp Tools/dmg/VolumeIcon.icns build/dmg/.VolumeIcon.icns
  # Made writable first so the disk can be marked as having its own icon, then compressed. The mark is the
  # "has custom icon" bit (0x0400) in the top folder's Finder info.
  hdiutil create -quiet -volname Fennec -srcfolder build/dmg -fs HFS+ -format UDRW -ov build/Fennec-rw.dmg
  MOUNT="$(hdiutil attach -nobrowse -noautoopen build/Fennec-rw.dmg 2>/dev/null | awk -F'\t' '/\/Volumes\//{print $NF}')"
  xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$MOUNT"
  hdiutil detach -quiet "$MOUNT"
  hdiutil convert -quiet build/Fennec-rw.dmg -format ULFO -o build/Fennec.dmg
  rm -rf build/dmg build/Fennec-rw.dmg
  codesign --sign "$IDENTITY" --timestamp build/Fennec.dmg
  xcrun notarytool submit build/Fennec.dmg $NOTARY --wait | tee build/notarize-dmg.txt
  grep -q "status: Accepted" build/notarize-dmg.txt || { rm -f build/Fennec.dmg; echo "Apple didn't accept the disk image." >&2; exit 1; }
  xcrun stapler staple build/Fennec.dmg
  spctl --assess --type open --context context:primary-signature --verbose build/Fennec.dmg
  echo "Made build/Fennec.dmg"
fi
echo "Zipped build/Fennec.zip"

if [ "$MODE" = install ]; then
  pkill -x Fennec 2>/dev/null && sleep 1 || true
  rm -rf /Applications/Fennec.app
  cp -R "$APP" /Applications/
  open /Applications/Fennec.app
  echo "Installed /Applications/Fennec.app"
fi
