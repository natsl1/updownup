# updownup

A menu bar meerkat for your standing desk. With a MacBook that moves with the desk, updownup learns its motion, tracks sitting and standing time, and reminds you to switch. You can also change position manually.

![The updownup menu bar controls](docs/screenshots/menu.png)

## Install

1. [Download updownup.dmg](https://github.com/natsl1/updownup/releases/latest/download/updownup.dmg). Requires Apple Silicon and macOS 14 or later. Automatic detection has been tested on an M5 Pro MacBook Pro.
2. Open the DMG, drag **updownup** onto **Applications**, then eject the disk image. If you installed an earlier per-user PKG, quit the app and replace your copy in `~/Applications`.
3. Open **updownup** and follow the setup assistant.

**If macOS blocks the first launch**

This release has no Apple notarization. If you trust the official download and macOS cannot verify the developer, try opening the installed app once. Dismiss the warning, go to **System Settings → Privacy & Security → Security**, click **Open Anyway** beside updownup, then confirm **Open**. Discard the copy if macOS reports damage or malware. [Apple’s instructions](https://support.apple.com/en-us/102445)

## Report a bug

1. Open **Settings → Report a bug…**. For a detection issue, click **Record motion (30 seconds)** and move the desk once.
2. Click **Save report…**. The ZIP contains diagnostic information, recent tracking events, and any motion you recorded. You choose what to share.
3. [Open a GitHub issue](https://github.com/natsl1/updownup/issues/new), describe what you expected and what happened, and attach the ZIP if helpful. If the app won’t open, just include your Mac model, macOS version and the error message.

[Build from source](docs/guide.md#build-and-test) · [🍪 Buy the meerkat a snack](https://buymeacoffee.com/updownup)
