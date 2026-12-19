# What Loop Lens reads

When enabled, Loop Lens reads all displays using ScreenCaptureKit and uses Apple Vision locally. It does not capture audio, upload screenshots or send recognized text or prices to rate providers. Images are processed in memory. Appearance and placement preferences are saved locally.

Public exchange-rate requests go to Coinbase, Kraken and mempool.space. These services see normal network metadata including your IP address. Loop Lens does not require a wallet. It cannot alter checkout.

Pause with the menu-bar icon or Control + Option + L before opening sensitive material. Closing Settings does not pause the overlay. Overlays are not a privacy filter.

Loop Lens has no analytics, no crash reporter, no account and no update check. The only saved data is your appearance and placement settings, and they stay on your Mac.

`mac/privacy-check.sh` fails if a change adds a network address, a request that carries data, a saved file, sound capture, an identifier or an outside library. It runs on every change to this repository.
