# updownup

A menu bar meerkat for your standing desk. It tracks how long you sit or stand, reminds you to switch, and shows your daily totals. Click the meerkat to change position manually.

<img src="docs/screenshots/standing-menu.gif" width="352" alt="The standing meerkat looks around and walks across the macOS menu bar.">

![Today shows your desk position, session timer and daily totals](docs/screenshots/today.png)

## Install

[Download updownup for Mac](https://github.com/natsl1/updownup/releases/latest/download/updownup.dmg) · Apple Silicon, macOS 14 or later.

Open the DMG, drag **updownup** to **Applications**, then open the installed app. Updating a copy in `~/Applications`? Quit it first and replace it in the same folder.

**First launch.** This app has no Apple notarization. If macOS cannot verify the developer and you trust the download, dismiss the warning. Go to **System Settings → Privacy & Security → Open Anyway**, then confirm **Open**. [Apple’s guide](https://support.apple.com/en-us/102445)

## How it works

Keep your MacBook on the moving desk. During setup, raise and lower the desk twice so updownup can learn both directions from the built-in sensors. A confirmed rise starts the standing timer and a confirmed descent starts the sitting timer. An unclear movement keeps the current position and timer. Automatic detection has been tested on an M5 Pro MacBook Pro.

## Report a bug

[Open a GitHub issue](https://github.com/natsl1/updownup/issues/new) with what you expected and what happened. To attach diagnostics, choose **Settings → Report a bug… → Save report…**. For a missed or incorrect movement, click **Record motion** first and move the desk once. Review the ZIP before sharing.

## Buy Me a Coffee

[🍪 Buy the meerkat a snack](https://buymeacoffee.com/updownup)
