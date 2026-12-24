#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Source rules first: the app must not gain a way to collect, save or send user data.
bash mac/privacy-check.sh
# The fixture executable below supplies its own main. Check the real entry point too.
xcrun swiftc -typecheck -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" apple/LensCore/Sources/LensKit/*.swift mac/*.swift
tmp=$(mktemp -d);trap 'rm -f "$tmp/check"; rmdir "$tmp"' EXIT
flags=()
if [[ ${OFFLINE_FIXTURE:-0} == 1 ]]; then flags+=(-D OFFLINE_FIXTURE); fi
xcrun swiftc ${flags[@]+"${flags[@]}"} -swift-version 5 -O -parse-as-library apple/LensCore/Sources/LensKit/*.swift mac/{Capture,Overlay,Prices,Preference,Settings,Colors,Contrast,Fiat,Glyphs,Toggle}.swift mac/Tests/{Check,Safety,Stability,Adaptive,ContactSheet,Markets,Qualification,Shortcut,Storefront,Samples,Clearance,Replacement}.swift -o "$tmp/check"
"$tmp/check" "$@"
