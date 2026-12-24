# Loop Lens for Mac

See estimated sats in place of dollar prices on your screen. Loop Lens is a macOS menu-bar app, not a browser extension. It draws a click-through overlay without changing the page, checkout or payment amount.

## Download

**[Download Loop Lens for Mac](https://github.com/Loop-XXI/loop-lens-mac/releases/latest/download/Loop-Lens-Mac.zip)** · 0.6.3 (29) · Apple silicon and Intel · macOS 14 or later · MIT

1. Unzip the download and drag **Loop Lens** into Applications.
2. Open it. This build is not notarized by Apple yet, so macOS blocks the first launch. Click **Done**, then go to **System Settings → Privacy & Security** and click **Open Anyway** next to Loop Lens.
3. The Loop Lens window opens. Click **Show Sats** and allow screen recording if you agree. If macOS asks to quit and reopen the app, do that and click **Show Sats** once more.

Estimates appear below each price. To put them over the prices, choose **Cover Fiat Prices** in the same window. Later, click the menu-bar icon to switch between dollars and sats.

Verify the download against `SHA256SUMS.txt` on the [release page](https://github.com/Loop-XXI/loop-lens-mac/releases/latest).

## Build from source

The development build below uses its own name and bundle identifier so it won't replace an installed copy.

Use macOS 14 or later with the Apple Swift toolchain and macOS 14.4 SDK or newer. Clone this repository, open Terminal in its folder, then run:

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
