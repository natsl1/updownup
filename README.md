# updownup

A menu bar meerkat for your standing desk. It tracks how long you sit or stand, reminds you to switch, and shows your daily totals. Click the meerkat to change position manually.

<img src="docs/screenshots/standing-menu.gif" width="352" alt="The standing meerkat looks around and walks across the macOS menu bar.">

![Today shows your desk position, session timer and daily totals](docs/screenshots/today.png)

## Install

[Download updownup for Mac](https://github.com/natsl1/updownup/releases/download/v1.2.5/updownup-1.2.5.dmg) · Apple Silicon, macOS 14 or later.

Open the DMG, drag **updownup** to **Applications**, then open the installed app. Later updates can install themselves from Settings → Updates, where you also choose how often updownup checks GitHub.

**First launch.** This app has no Apple notarization. If macOS cannot verify the developer and you trust the download, dismiss the warning. Go to **System Settings → Privacy & Security → Open Anyway**, then confirm **Open**. [Apple’s guide](https://support.apple.com/en-us/102445)

## How it works

Keep your MacBook on the moving desk. During setup, raise and lower the desk once so updownup can learn its speed and travel. Detection measures how fast and how far the desk moves instead of relying on motor vibration. Moving the display lid is ignored. Automatic detection has been tested on an M5 Pro MacBook Pro.

```mermaid
flowchart TD
    A["Desk moves with the MacBook"] --> B["Measure speed and distance travelled<br/>and compare them with setup"]
    B -->|Rise matches| C["Start standing timer"]
    B -->|Descent matches| D["Start sitting timer"]
    B -->|Unclear| E["Keep posture and timer"]
```

## Break reminders

<img src="docs/screenshots/stand-break.gif" width="400" alt="The walking meerkat stretches once as the Stand break badge and a short reminder bubble appear. It resumes walking, the bubble fades, and the sitting timer returns.">

![ACSM suggests getting up about every 30 minutes to stretch or walk. updownup pairs that reminder with an adjustable five-minute standing or moving break.](docs/images/desk-break.svg)

Change either interval or preview the menu bar reminder in **Settings → Break reminders**. [American College of Sports Medicine · Sit Less. Move More. (PDF)](https://www.exerciseismedicine.org/wp-content/uploads/2021/04/EIM_Rx-for-Health_Sit-Less-Move-More.pdf)

## Report a bug

[Open a GitHub issue](https://github.com/natsl1/updownup/issues/new) with what you expected and what happened. To attach diagnostics, choose **Settings → Report a bug… → Save report…**. For a missed or incorrect movement, click **Record motion** first and move the desk once. Review the ZIP before sharing.

## Buy Me a Coffee

[🍪 Buy the meerkat a snack](https://buymeacoffee.com/updownup)
