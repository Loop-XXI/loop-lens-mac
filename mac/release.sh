#!/bin/bash
# Build the release app for Apple silicon and Intel, zip it and write checksums.
# It signs ad hoc. It does not install, launch, upload or publish anything.
# To check a zip, build the same commit with the same toolchain and compare checksums.
# The Swift compiler does not always give the same machine code for the same source. This can happen in
# either processor half: 1 of 40 arm64 and 3 of 40 x86_64 test compiles differed in a few functions.
# If the zip differs, compare the two halves with PROCESSORS.txt, then build again. Suspect the source only
# if the same half differs each time.
set -euo pipefail
out=${1:?Specify a new output folder}
[[ ! -e $out ]] || { echo 'Use a new output folder.' >&2; exit 1; }
cd "$(dirname "$0")/.."
[[ -z $(git status --porcelain) ]] || { echo 'Commit your changes first. A release needs an exact commit.' >&2; exit 1; }
mkdir -p "$out"; out=$(cd "$out" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/lens-release.XXXXXXXX"); trap '/bin/rm -rf "$work"' EXIT
app="$work/Loop Lens.app"; plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# Both builds use the same sources and flags. Only the processor differs.
pids=()
for arch in arm64 x86_64; do
  xcrun swiftc -O -whole-module-optimization -swift-version 5 -parse-as-library -module-name LoopLens \
    -target "$arch-apple-macosx14.0" apple/LensCore/Sources/LensKit/*.swift mac/*.swift -o "$work/$arch" & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done
lipo -create "$work/arm64" "$work/x86_64" -output "$app/Contents/MacOS/LoopLens"
strip -x "$app/Contents/MacOS/LoopLens" 2>/dev/null

cp mac/Info.plist "$plist"; cp mac/Lens.icns LICENSE "$app/Contents/Resources/"
for pair in 'CFBundleIdentifier=com.loopxxi.lens.mac' 'CFBundleDisplayName=Loop Lens' 'CFBundleName=Loop Lens'; do
  plutil -replace "${pair%%=*}" -string "${pair#*=}" "$plist"
done
plutil -insert CFBundleIconFile -string Lens.icns "$plist"
plutil -lint -s "$plist"
version=$(plutil -extract CFBundleShortVersionString raw "$plist"); build=$(plutil -extract CFBundleVersion raw "$plist")

codesign --sign - --options runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"
lipo "$app/Contents/MacOS/LoopLens" -verify_arch arm64 x86_64
for arch in arm64 x86_64; do
  xcrun vtool -arch "$arch" -show-build "$app/Contents/MacOS/LoopLens" | grep -q 'minos 14.0' || { echo "Wrong minimum macOS for $arch" >&2; exit 1; }
done
# The file is public. It must not carry a folder or user name of the build Mac.
if strings -a - "$app/Contents/MacOS/LoopLens" | grep -E "/Users/|/private/|/var/folders|$(id -un)"; then echo 'The app holds a local path.' >&2; exit 1; fi

# Times come from the commit. Modes, order and entry data are fixed, so the folder, group and umask of
# the build Mac do not change the checksum.
chmod -R u=rwX,go=rX "$app"; find "$app" -type f ! -path "$app/Contents/MacOS/*" -exec chmod 644 {} +
when=$(TZ=UTC git log -1 --date=format-local:%Y%m%d%H%M.%S --format=%cd)
find "$app" -exec env TZ=UTC touch -h -t "$when" {} +
(cd "$work" && find 'Loop Lens.app' | LC_ALL=C sort | TZ=UTC zip -X -q "$out/Loop-Lens-Mac.zip" -@)
(cd "$out" && shasum -a 256 Loop-Lens-Mac.zip > SHA256SUMS.txt)
# The same values come from the app in a zip: lipo LoopLens -thin arm64 -output a; shasum -a 256 a
for arch in arm64 x86_64; do
  lipo "$app/Contents/MacOS/LoopLens" -thin "$arch" -output "$work/$arch.half"
  printf '%s  %s\n' "$(shasum -a 256 < "$work/$arch.half" | cut -d' ' -f1)" "$arch"
done > "$out/PROCESSORS.txt"
printf 'Loop Lens %s (%s), commit %s\n' "$version" "$build" "$(git rev-parse HEAD)"
cat "$out/SHA256SUMS.txt" "$out/PROCESSORS.txt"
