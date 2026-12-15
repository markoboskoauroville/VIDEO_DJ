#!/bin/sh
# Built ONLY by GitHub Actions (.github/workflows/build.yml). Never run on the Mac: the Mac installs the release.
set -e
cd "$(dirname "$0")"
NAME="Video DJ (Mantra)"
V=$(sed -n 's/^let VERSION = \([0-9]*\)/\1/p' app/App.swift)
APP="build/$NAME.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset
./tools/check_one_title.sh
# TARGET (e.g. arm64-apple-macos15.0) makes the same app on any build machine, also an Intel one
swiftc -O -swift-version 5 -parse-as-library ${TARGET:+-target "$TARGET"} -o "$APP/Contents/MacOS/$NAME" app/*.swift \
  -framework AppKit -framework AVFoundation -framework CoreMIDI -framework QuartzCore -framework CoreVideo -framework CoreMedia
swift tools/make_icon.swift build/icon_1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon_1024.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2)); sips -z $d $d build/icon_1024.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp build/icon_1024.png "$APP/Contents/Resources/six_1024.png"
cp resources/* "$APP/Contents/Resources/"
sed "s/__VERSION__/$V/g" Info.plist > "$APP/Contents/Info.plist"
codesign --force -s "${SIGN:-Mantra Apps}" "$APP"
echo "built $APP (v$V)"
