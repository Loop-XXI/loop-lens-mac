#!/bin/bash
# Fails if the app sources gain a way to collect, save or send user data.
# It reads source text only: no build, no network. Runs on macOS and Linux.
#   bash mac/privacy-check.sh              check the sources
#   bash mac/privacy-check.sh --self-test  prove the check catches planted leaks
set -euo pipefail
export LC_ALL=C
self=$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")
cd "${LENS_ROOT:-$(dirname "$self")/..}"

if [[ ${1:-} == --self-test ]]; then
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  fresh() { rm -rf "$tmp/r"; mkdir -p "$tmp/r/apple/LensCore/Sources" "$tmp/r/mac"
            cp -R apple/LensCore/Sources/LensKit "$tmp/r/apple/LensCore/Sources/"
            cp apple/LensCore/Package.swift "$tmp/r/apple/LensCore/"; cp mac/*.swift "$tmp/r/mac/"; }
  fresh; LENS_ROOT="$tmp/r" bash "$self" >/dev/null || { echo 'Self-test: the clean copy must pass.' >&2; exit 1; }
  n=0
  while IFS='|' read -r file line; do
    fresh; printf '%s\n' "$line" >> "$tmp/r/$file"
    if LENS_ROOT="$tmp/r" bash "$self" >/dev/null 2>&1; then echo "Self-test: not caught in $file: $line" >&2; exit 1; fi
    n=$((n+1))
  done <<'LEAKS'
mac/Lens.swift|let extra = "https://example.com/collect"
mac/Lens.swift|let built = "https://mempool.space/api?q=\(amount)"
mac/Overlay.swift|let task = URLSession.shared.dataTask(with: u)
mac/Prices.swift|func send(_ r: inout URLRequest) { r.httpBody = Data() }
mac/Prices.swift|func tag(_ r: inout URLRequest) { r.setValue("x", forHTTPHeaderField: "X-Device") }
mac/Capture.swift|let folder = FileManager.default.temporaryDirectory
mac/Capture.swift|func keep(_ i: CGImage) { _ = NSBitmapImageRep(cgImage: i) }
mac/Capture.swift|func sound(_ c: SCStreamConfiguration) { c.capturesAudio = true }
mac/Capture.swift|let saved = UserDefaults.standard.string(forKey: "last")
mac/Settings.swift|import WebKit
mac/Settings.swift|let clip = NSPasteboard.general.string(forType: .string)
mac/Toggle.swift|let who = NSUserName()
mac/Lens.swift|func note(_ s: String) { log.notice("Read \(s, privacy: .public)") }
mac/Lens.swift|func say(_ s: String) { print(s) }
apple/LensCore/Package.swift|let extra = [Package.Dependency.package(url: "https://example.com/sdk", from: "1.0.0")]
LEAKS
  echo "PASS: self-test caught $n planted leaks and passed the clean copy"
  exit 0
fi

shopt -s nullglob
app=(apple/LensCore/Sources/LensKit/*.swift mac/*.swift) # exactly what mac/build.sh compiles
[[ ${#app[@]} -gt 0 ]] || { echo 'No app sources found.' >&2; exit 1; }
fail=0
bad() { echo "FAIL: $1" >&2; printf '%s\n' "$2" | sed 's/^/  /' >&2; fail=1; }
find_in() { grep -HnE "$1" "${app[@]}" || true; }               # every hit, with file and line
outside() { find_in "$1" | grep -vE "^($2):" || true; }          # hits in files other than $2
forbid() { local hits; hits=$(find_in "$2"); [[ -z $hits ]] || bad "$1" "$hits"; }

# 1. Network: three public price feeds, fixed addresses, nothing else.
feeds='"https://api.coinbase.com/v2/exchange-rates?currency=BTC"
"https://api.kraken.com/0/public/Ticker?pair=XBTUSD,XBTEUR,XBTGBP,XBTCAD,XBTAUD,XBTJPY,XBTCHF"
"https://mempool.space/api/v1/prices"'
found=$(grep -ohE '"[A-Za-z][A-Za-z0-9+.-]*://[^"]*"' "${app[@]}" | sort -u || true)
[[ $found == "$feeds" ]] || bad 'The addresses in the app are not exactly the three price feeds.' "$found"
hosts=$(grep -ohE '[A-Za-z][A-Za-z0-9+.-]*://[A-Za-z0-9.-]+' "${app[@]}" | sort -u | tr '\n' ' ' || true)
[[ $hosts == 'https://api.coinbase.com https://api.kraken.com https://mempool.space ' ]] || bad 'A host other than the three price feeds is named.' "$hosts"
hits=$(outside 'URLSession|URLRequest|NWConnection|NWPathMonitor|import +Network|WebKit|WKWebView|NSURLConnection|CFStream|CFSocket|InputStream|OutputStream' 'mac/Prices\.swift')
[[ -z $hits ]] || bad 'Network code is outside mac/Prices.swift.' "$hits"

# 2. Requests carry nothing: GET only, no body, cookies, saved state or added headers.
forbid 'A request can carry data, or the session can keep state.' 'httpBody|httpMethod|uploadTask|\.upload\(|"(POST|PUT|PATCH|DELETE)"|URLSession\.shared|URLSessionConfiguration\.(default|background)|HTTPCookie\(|URLCredential\('
headers=$(find_in '(setValue|addValue)\(.*forHTTPHeaderField|allHTTPHeaderFields|httpAdditionalHeaders')
[[ $(printf '%s\n' "$headers" | grep -c .) == 1 && $headers == *'"LoopLens/'*'forHTTPHeaderField: "User-Agent"'* ]] || bad 'The only request header set by the app must be the fixed User-Agent.' "$headers"
grep -q 'URLSessionConfiguration\.ephemeral' mac/Prices.swift || bad 'The price session must be ephemeral.' 'mac/Prices.swift'

# 3. Nothing is saved except appearance and placement settings.
hits=$(outside 'UserDefaults' 'mac/(Preference|Colors)\.swift')
[[ -z $hits ]] || bad 'Settings storage is outside the appearance and placement files.' "$hits"
forbid 'The app can write, export or share data.' 'FileManager|FileHandle|\.write\(to|createFile|NSTemporaryDirectory|temporaryDirectory|NSSavePanel|NSOpenPanel|(Data|String)\(contentsOf|CGImageDestination|NSBitmapImageRep|tiffRepresentation|pngData|SCScreenshotManager|SCRecordingOutput|AVAssetWriter|NSPasteboard|NSSharingService|SecItem|Keychain|NSUbiquitousKeyValueStore|CloudKit|CKContainer'

# 4. No sound, no input monitoring, no identity, no other sensors, no helper processes.
forbid 'The app can read more than the screen, or identify the person or the Mac.' 'capturesAudio *= *true|captureMicrophone|type: *\.(audio|microphone)|AVCaptureDevice|AVAudioEngine|AVAudioRecorder|CGEventTap|CGEvent\.tapCreate|addGlobalMonitorForEvents|addLocalMonitorForEvents|IOHIDManager|AXUIElement|AXIsProcessTrusted|IOPlatformUUID|IOPlatformSerial|identifierForVendor|NSUserName|NSFullUserName|Host\.current|processInfo\.(hostName|userName|fullUserName|environment)|CLLocationManager|CNContactStore|EKEventStore|PHPhotoLibrary|Process\(\)|NSTask|NSAppleScript|NSXPCConnection|dlopen'
grep -q 'capturesAudio = false' mac/Capture.swift || bad 'Screen reading must turn audio off.' 'mac/Capture.swift'

# 5. Logs hold fixed status words. The one number allowed is a count of exchange rates.
values=$(find_in 'log\.[A-Za-z]+\("[^"]*\\\(')
[[ $(printf '%s\n' "$values" | grep -c .) == 1 && $values == *'fresh.rates.count'* ]] || bad 'A log line carries a value other than the rate count.' "$values"
forbid 'The app prints or logs outside its one logger.' '(^|[^A-Za-z0-9_.])(print|debugPrint|dump|NSLog|os_log)\('

# 6. Apple system frameworks only. No added libraries.
imports=$(grep -ohE '^ *(@[A-Za-z_]+ +)*import +[A-Za-z_]+' "${app[@]}" | awk '{print $NF}' | sort -u | tr '\n' ' ')
[[ $imports == 'AppKit Carbon CoreGraphics CoreVideo Foundation OSLog ScreenCaptureKit Vision ' ]] || bad 'The import list changed.' "$imports"
if grep -nE '\.package\(' apple/LensCore/Package.swift >/dev/null; then bad 'The package has an outside dependency.' 'apple/LensCore/Package.swift'; fi

[[ $fail == 0 ]] || { echo 'Loop Lens must not collect user data. Change the code, or change this check and PRIVACY.md in the same pull request.' >&2; exit 1; }
echo "PASS: ${#app[@]} app source files. Network is three fixed price feeds with GET only. No saved or sent screen content, no sound, no identifiers, no added libraries."
