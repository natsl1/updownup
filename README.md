# updownup

A local macOS menu bar app for a motorized standing desk. It reads the MacBook's built-in motion sensors, learns the two preset trips from examples and reminds the user to change position. It measures desk movement. A person's posture and presence remain unobserved.

## Install on macOS

1. [Download updownup.dmg for Apple Silicon](https://github.com/natsl1/updownup/releases/download/v0.1.1/updownup.dmg). Requires macOS 14 or later.
2. Open the DMG and drag the meerkat icon onto **Applications**. Eject the disk image, then open **updownup** from Applications. If you already installed the per-user package, quit updownup and drag the new app into `~/Applications` to replace that copy.
3. Choose your desk accessories in the setup assistant. Set your starting position, then calibrate for automatic detection or use the menu bar controls manually.

### If macOS blocks the first launch

updownup is ad-hoc signed and has no Apple notarization. If macOS says it cannot verify the developer or check the app for malware, use these steps only if you trust the copy you downloaded from the official updownup release.

1. In Finder, double-click the installed **updownup** app once, then dismiss the warning.
2. Open **System Settings → Privacy & Security**. Scroll to **Security**, find the message naming **updownup**, and click **Open Anyway**.
3. Authenticate if prompted, then confirm **Open**. macOS remembers this choice for this copy of updownup.

If macOS reports that the app is damaged or will harm your computer, stop and discard that copy. [Apple’s guide to opening Mac apps](https://support.apple.com/en-us/102445)

The [release page](https://github.com/natsl1/updownup/releases/tag/v0.1.1) includes checksums and the per-user PKG. You can also [build from source](#build-and-test).

![Drag the meerkat app to the Applications folder in the desert installer window](docs/screenshots/installer.jpg)

![Today showing the meerkat, current session and manual position controls](docs/screenshots/today.png)

![Menu bar controls for posture, timer and pause](docs/screenshots/menu.png)

**Hardware access works on the development M5 Pro.** Four confirmed desk trips now serve as replay regressions. Fitting a reference on either pair and testing the other produced exactly one correctly directed event per clip. Live accuracy and daily false positives remain unmeasured. [Four-trip replay results (한국어)](docs/desk-trip-replay.ko.md) · [Initial hardware measurements](docs/validation.md)

**Motion sensor compatibility.** updownup reads the built-in three-axis accelerometer and gyroscope via AppleSPUHIDDevice (usage page 0xFF00, usages 3 and 9). The earliest MacBook Pro generation with third-party operating reports is the 2021 M1 Pro/Max. On MacBook Air, the six-axis part is documented on the 2022 M2 board. updownup itself has been hardware-tested on the M5 Pro MacBook Pro. The app targets arm64 and macOS 14 or later. [Model evidence and motion test procedure (한국어)](docs/motion-checks.ko.md)

Upgrading from **DeskTrace**? Quit the old app from its menu bar widget and rename `~/Applications/DeskTrace.app` to `updownup.app` before installing. The installer updates that copy, and updownup reads your existing calibration, settings and session history.

## Run on this Mac

Double-click **updownup.pkg** to install or update **~/Applications/updownup.app**, then open it from Finder. Reusing the installer replaces the same app. First launch opens a three-step assistant for desk devices, motion setup and reminders. A new user can open guided calibration on completion or use manual tracking. Existing users can reopen the assistant in Settings. Click the menu bar meerkat to see the current timer and switch between Sitting and Standing. Click the status, timer, or empty space in the popover to open the app. Use the pause or play button beside the timer to pause or resume tracking. Right-click or Control-click for the native menu. Double-click to open the app. Press ⌘Q or ⌘W in the main window to close it and keep tracking in the menu bar. Choose Quit to stop updownup. A manual pause stops the sensor, clock and reminders until you resume, including after relaunch. Daily totals are in Today. Sensor tools are in **Settings → Diagnostics**. The app connects to live hardware by default. **Live hardware**, a nonzero rate and changing axis values together indicate an active sensor stream. The sensor helper runs as your user.

For a guided first look, use **Diagnostics → Data source → Run synthetic demo**. In about eight seconds the menu shows **Demo · Standing**. A lowering trip follows. Choose **Connect live hardware** to return. Demo and replay sessions have separate, temporary history. To inspect this Mac's saved capture, choose **Open recorded CSV…** and select `recordings/m5-pro-unlabeled.csv`.

To launch from a terminal, run the following in the source directory.

```sh
open "$HOME/Applications/updownup.app"
# Fresh launch directly into the labeled demonstration
open "$HOME/Applications/updownup.app" --args --demo --diagnostics
```

Quit the running instance before changing launch arguments. For login startup, open the installed app and enable **Start updownup at login** in Settings. macOS may request approval in Login Items. This local build is ad-hoc signed.

## Build and test

Use an Apple Silicon Mac with Xcode or a Swift 5.9+ toolchain and a macOS 14+ SDK. The tested machine ran macOS 27.0.1 with Swift 6.4.2. macOS 14 is the deployment target. Other OS and hardware combinations need their own device test. The package uses Apple frameworks and has no external package dependencies.

```sh
swift test

# One-time setup for building the DMG
python3 -m venv .build/dmg-tools
.build/dmg-tools/bin/pip install dmgbuild==1.6.7

./scripts/package.sh
open dist/updownup.dmg
```

Drag **updownup.app** onto **Applications** in the disk image, eject the image, then open the installed app. To replace an existing per-user installation, quit it and drag the new app into `~/Applications` instead.

The bundle includes the SwiftUI app, the C motion reader and the Swift diagnostic CLI. Rebuild from source when transferring to another Mac if that machine's local execution policy requires it.

[First-release usability checks, regression results and performance measurements (한국어)](docs/pre-release-qa.ko.md)

## Track only while docked

Choose devices that stay at your desk in the first-run assistant or in **Settings → Desk detection**. Examples include an HDMI or USB-C external display, an enumerated USB component inside a dock, a USB keyboard or webcam, and a Bluetooth keyboard exposed by macOS HID. Any one of the selected devices keeps live tracking active. When all disconnect, sensing, session accounting and reminders pause. Reconnection starts a new timer at the last known position. An empty selection enables tracking anywhere.

updownup uses local USB/Bluetooth vendor and product IDs and macOS external display UUIDs. It reads connection metadata without opening the camera or reading keystrokes. Two USB devices of the same model can match. Wireless keyboards can stay connected at a distance, so prefer a wired accessory or fixed monitor when that matters. An existing single-dock selection carries forward.

## Calibrate the physical desk

This Mac can use the four saved desk trips for direction tracking without further calibration. **Direction tracking** in Diagnostics means the app uses the start pulse, motor vibration and braking pulse to infer Standing after a rise and Sitting after a descent. During a likely trip, the menu bar and Today show **Rising** or **Lowering**. During travel the meerkat gradually changes posture using the mean duration for that direction. The active profile’s example trips seed the mean, and each confirmed live trip adds one observation. Diagnostics shows the two means. The animation waits just short of the final pose until the sensor confirms arrival. The current session continues until a matching braking pulse confirms the destination. Ambiguous motion keeps the current session. Startup restores the saved desk state. A new installation starts at Unknown. This mode does not estimate height. The preset workflow below is optional.

To recreate the directional profile for this desk, run `~/Applications/updownup.app/Contents/MacOS/deskdiag fit-direction direction.json recordings/desk-trips/{B,A,C,D}.csv` in zsh. The arguments are two rise/descent pairs. The app loads the chosen profile from `~/Library/Application Support/DeskTrace/profile.json` at startup.

1. Place the MacBook where it will normally sit. Select the desk's sitting preset and wait for it to stop. Open **Settings → Sensor sensitivity → Calibrate desk**. If a profile is already saved, choose **Calibrate presets…** to review the setup. Check the **Sensor reading** card, then select **Desk is at sitting height**.
2. Select **Start recording** and keep still until **Raise to standing height** appears. Run the standing preset. One second after the motor stops, select **Save this trip**.
3. Follow the downward prompt using the sitting preset. Alternate directions for three pairs. The final, fourth pair validates both directions against the first six captures.
4. A successful validation saves the profile and starts a sitting session. A failed individual capture identifies the missing signal. Return the desk to that trip's starting height and retry. Cross-run inconsistency or failed validation rejects the candidate.
5. Repeat calibration after changing presets, desk, MacBook placement or hardware. Automatic tracking pauses during calibration. Cancelling or interrupting it keeps the saved profile. A new profile replaces it only after the final pair passes and the file is saved.

A weakly coupled desk may never produce usable signatures. Keep manual correction and reminders available in that case. For the experiment that establishes real accuracy, follow the [field protocol](docs/field-protocol.md).

## Record and inspect

In **Diagnostics**, choose a scenario and a label, select **Record CSV**, perform the action and select **Save CSV**. **Show files** opens the local recordings directory. The seven presets cover full travel, typing/trackpad use, a bump or lean, moving the laptop, a short adjustment and an interrupted trip. Ground-truth marker controls appear for held-out trials after successful calibration.

The CLI can also record the real sensor without opening the app. Run the commands in the project directory.

```sh
bin=~/Applications/updownup.app/Contents/MacOS
"$bin/desk-sensor" --activate --seconds 8 > probe.csv
"$bin/deskdiag" inspect probe.csv
"$bin/deskdiag" record UP 20 full-rise.csv
"$bin/deskdiag" synthetic synthetic-demo.csv
```

The first command emits timestamped hardware CSV on stdout and open, activation and packet counts on stderr. For an UP capture, allow a quiet lead-in, raise the desk, then allow a quiet tail. The CLI applies the chosen label to the clip. Synthetic output retains its source tag. Replaying it cannot install a hardware profile.

## Reminders and history

New installations use 30 minutes sitting, 5 minutes standing or moving, and a 5-minute input-idle threshold. The American College of Sports Medicine suggests desk workers get up around every 30 minutes to stretch or walk. Choose Relaxed (45/5 minutes), Medical guidance (30/5), or Frequent (20/5) in Settings or the setup assistant. Each uses a five-minute break chosen by updownup. Both durations are adjustable. [ACSM desk-break guidance](https://www.exerciseismedicine.org/wp-content/uploads/2021/04/EIM_Rx-for-Health_Sit-Less-Move-More.pdf) **Settings** also controls idle accounting, menu bar reminders, detection sensitivity and login startup. **Snooze 10 min** postpones the prompt by ten counted minutes. A quiet break cue appears in the menu bar for 12 seconds. Click the widget for the reminder and a ten-minute snooze. Today also displays due reminders.

Lock and sleep pause accounting. With **Pause when keyboard and mouse are idle** enabled, the menu bar shows **Away** once the idle timeout expires. On entering Away the meerkat settles onto its paws and closes its eyes in both Today and the menu bar. On return it stretches once. Reduce Motion skips both animations. The next input starts the current position's timer at **00:00** with a fresh reminder interval. History keeps the time counted before the break. With idle pausing off, idle time counts toward the same session. Waking, unlocking or reconnecting a desk accessory also starts a fresh timer at the last stable position. Returning adds no posture transition. If the desk moved while the Mac was asleep, choose **Sitting** or **Standing** to correct it. Closing a notification has no position effect.

Open **History** using the tab beside **Today**. It shows counted intervals by date, totals, the longest uninterrupted counted sitting interval and completed automatic transitions. Use the position selector in Today to correct the current state in one click. Manual corrections have no transition count. The Today timer shows the current counted session, or the break timer while position is unknown.

## Local storage and troubleshooting

Data lives under `~/Library/Application Support/DeskTrace/`. The app writes settings, the validated profile and session history as JSON. Raw recordings are opt-in CSV files under `Recordings/`, including separate calibration and evaluation folders. The last confirmed position is retained for history. Startup restores the saved desk state. A new installation starts at Unknown. Session history checkpoints every 30 seconds and on state changes and orderly quit. A crash can lose the latest uncheckpointed seconds or an in-progress raw capture.

If diagnostics reports no samples, use **Reconnect sensors**, then run the eight-second probe above in Terminal. Inspect its exit status and stderr. Exit 3 means the accelerometer could not be opened. Exit 4 means it opened but produced zero valid reports. On this machine, the ordinary-user Terminal probe with activation worked, while a sandboxed probe failed at open. A manual experiment on a system that genuinely requires elevation can be confined to `sudo "$bin/desk-sensor" --activate --seconds 8 > probe.csv`; the ordinary shell creates the file, and the ordinary-user app can replay it. The GUI rejects root execution.

- [Research, upstream licenses and distribution](docs/feasibility.md)
- [Architecture and detector decisions](docs/architecture.md)
- [Measured results and outstanding validation](docs/validation.md)
- [Settings and the support card](docs/screenshots/settings.png) · [Diagnostics](docs/screenshots/diagnostics.png)

## Support updownup

[🍪 Buy the meerkat a snack](https://buymeacoffee.com/updownup)

## License and sample data

The source and included example recordings are available under the [MIT License](LICENSE). [Third-party notices](THIRD-PARTY-NOTICES.txt) accompany the sensor implementation. Each published CSV starts at 0 seconds. The replay profile uses 0 as a placeholder for its required creation field.
