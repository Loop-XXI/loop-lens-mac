# Loop Lens for Mac

See estimated sats in place of dollar prices on your screen. Loop Lens is a macOS menu-bar app, not a browser extension. It draws a click-through overlay without changing the page, checkout or payment amount.

**0.6.2 (28) · Source preview · MIT**. This download is for people who can build a Mac app. It does not include a notarized installer. The development build uses its own name and bundle identifier so it won't replace an installed copy.

## Build and run

Use macOS 14 or later with the Apple Swift toolchain and macOS 14.4 SDK or newer. Extract the ZIP, open Terminal in the extracted folder, then run:

```sh
swift test --package-path apple/LensCore
OFFLINE_FIXTURE=1 bash mac/check.sh
bash mac/build.sh ./out
open './out/Loop Lens Dev.app'
```

Use a fresh output directory if you rebuild. Quit other copies before launching to avoid shortcut conflicts. Do not distribute the local ad hoc build.

## Try the overlay

1. Choose **Cover Fiat Prices** in Settings. The fixed preview needs no screen permission.
2. Open [the sample shop](mac/acceptance.html) locally in a browser. Close sensitive windows on all displays.
3. Click **Show Sats** and grant screen recording access if you agree. Reopen the app if macOS asks. An internet connection is needed for exchange rates.
4. Press **Control + Option + L** or click the menu-bar icon to switch back to dollars. Toggle again to restore estimates. Closing Settings alone does not stop reading the screen.
5. Check the original price before paying. Labels can be missed, incorrect or stale. Right-click the menu-bar icon for Settings or Quit.

See [placement, contrast, currency and recognition details](mac/README.md), [privacy](PRIVACY.md), [contributing](CONTRIBUTING.md) and [license](LICENSE).
