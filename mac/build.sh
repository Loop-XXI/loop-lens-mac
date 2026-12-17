#!/bin/bash
# Compile a separate local development app. No install, launch, signing identity or network access.
set -euo pipefail
out=${1:?Specify an output folder}
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
cd "$(dirname "$0")/.."
name='Loop Lens Dev.app'
[[ ! -e "$out/$name" && ! -L "$out/$name" ]] || { echo 'Use a new output folder.' >&2;exit 1; }
stage=$(mktemp -d "$out/.lens-build.XXXXXXXX")
trap '/bin/rm -rf "$stage"' EXIT
app="$stage/$name"; bin="$app/Contents/MacOS"; res="$app/Contents/Resources"
mkdir -p "$bin" "$res"
cp mac/Info.plist "$app/Contents/";cp LICENSE "$res/"
plutil -lint "$app/Contents/Info.plist"
xcrun swiftc -O -whole-module-optimization -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" apple/LensCore/Sources/LensKit/*.swift mac/*.swift -o "$bin/LoopLens"
/usr/bin/codesign --sign - --options runtime --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict "$app"
/bin/mv -n "$app" "$out/"
[[ ! -e "$app" ]] || exit 1
printf 'Built %s/%s\n' "$out" "$name"
