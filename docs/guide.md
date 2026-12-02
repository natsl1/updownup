# Using and building updownup

## Hardware and example recordings

Automatic motion detection uses the MacBook’s built-in accelerometer and gyroscope. See the [Mac model evidence](motion-checks.ko.md) and [four-trip replay results](desk-trip-replay.ko.md). The [MIT license](../LICENSE) covers the source and included example recordings. Each published CSV starts at zero seconds. [Third-party notices](../THIRD-PARTY-NOTICES.txt) accompany the sensor implementation.

## Run on this Mac

Double-click the downloaded **updownup** PKG to install or update **~/Applications/updownup.app**, then open it from Finder. Reusing the installer replaces the same app. First launch opens a three-step assistant for desk devices, motion setup and reminders. A new user can open guided calibration on completion or use manual tracking. Existing users can reopen the assistant in Settings. Click the menu bar meerkat to see the current timer and switch between Sitting and Standing. Click the status, timer, or empty space in the popover to open the app. Use the pause or play button beside the timer to pause or resume tracking. Right-click or Control-click for the native menu. Double-click to open the app. Press ⌘Q or ⌘W in the main window to close it and keep tracking in the menu bar. Choose Quit to stop updownup. A manual pause stops the sensor, clock and reminders until you resume, including after relaunch. Daily totals are in Today. Sensor tools are in **Settings → Diagnostics**. The app connects to live hardware by default. **Live hardware**, a nonzero rate and changing axis values together indicate an active sensor stream. The sensor helper runs as your user.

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
version=$(plutil -extract CFBundleShortVersionString raw scripts/Info.plist)
open "dist/updownup-$version.dmg"
```

Drag **updownup.app** onto **Applications** in the disk image, eject the image, then open the installed app. To replace an existing per-user installation, quit it and drag the new app into `~/Applications` instead.

The bundle includes the SwiftUI app, the C motion reader and the Swift diagnostic CLI. Rebuild from source when transferring to another Mac if that machine's local execution policy requires it.

[First-release usability checks, regression results and performance measurements (한국어)](pre-release-qa.ko.md)

## Track only while docked

Choose devices that stay at your desk in the first-run assistant or in **Settings → Desk detection**. Examples include an HDMI or USB-C external display, an enumerated USB component inside a dock, a USB keyboard or webcam, and a Bluetooth keyboard exposed by macOS HID. Any one of the selected devices keeps live tracking active. When all disconnect, sensing, session accounting and reminders pause. Reconnection starts a new timer at the last known position. An empty selection enables tracking anywhere.

updownup uses local USB/Bluetooth vendor and product IDs and macOS external display UUIDs. It reads connection metadata without opening the camera or reading keystrokes. Two USB devices of the same model can match. Wireless keyboards can stay connected at a distance, so prefer a wired accessory or fixed monitor when that matters. An existing single-dock selection carries forward.

## Calibrate the physical desk

The setup assistant offers **Direction** tracking by default when the live sensor is available. Existing installations keep their saved profile. To calibrate again, open **Settings → Sensor sensitivity → Calibrate desk** and choose **Recalibrate…** if a profile is already saved.

1. Keep the MacBook in its usual place and start at sitting height. Select **Desk is at sitting height**.
2. Select **Start recording**. Wait for the movement prompt, move the desk once, wait one second after the motor stops, then choose **Save this trip**.
3. Follow the prompts for rise, descent, rise, descent. Each direction must be consistent, with opposite starting pulses between directions. If a trip fails, return to its starting height and retry it. The guide keeps earlier accepted direction examples.
4. The fourth accepted trip saves the profile and starts tracking from sitting. **Exact presets** remains available for the longer four-round-trip calibration. Recalibration pauses tracking and replaces the previous profile only after the new one passes and is saved.

A provisional move shows **Rising** or **Lowering**. On a quiet desk, direction tracking looks for a sustained vertical start, a steady interval and an opposite braking pulse. Their strength, shape and spacing must match the saved examples. Motor vibration provides additional evidence when available. Immediately after a confirmed trip, a weak start in the same direction is ignored. A fresh launch in the opposite direction can show as soon as the previous brake subsides. Only a confirmed trip starts a new posture timer. A partial or uncertain movement returns to the last confirmed position and continues the same session. Confirmed live trips update the mean travel time for each direction, which paces the meerkat animation. Direction templates change only during explicit calibration.

A weakly coupled desk may never produce usable signatures. Keep manual correction and reminders available in that case. For the experiment that establishes real accuracy, follow the [field protocol](field-protocol.md).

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

New installations use 30 minutes sitting, 5 minutes standing or moving, and a 2-minute input-idle threshold. The American College of Sports Medicine suggests desk workers get up around every 30 minutes to stretch or walk. Choose Relaxed (45/5 minutes), Medical guidance (30/5), or Frequent (20/5) in Settings or the setup assistant. Each uses a five-minute break chosen by updownup. Both durations are adjustable. [ACSM desk-break guidance](https://www.exerciseismedicine.org/wp-content/uploads/2021/04/EIM_Rx-for-Health_Sit-Less-Move-More.pdf) **Settings** also controls idle accounting, menu bar reminders, detection sensitivity and login startup. **Snooze 10 min** postpones the prompt by ten counted minutes. A quiet break cue appears in the menu bar for 12 seconds. Stand and Sit breaks show a five-second bubble. The meerkat stretches once for a Stand break. Use the switch at the top of **Settings → Break reminders** to turn automatic reminders on or off. Select either break under **Preview** to see it. Preview keeps your timer and next reminder on schedule. Click the widget for the reminder and a ten-minute snooze. Today also displays due reminders.

Lock and sleep pause accounting. With **Pause when keyboard and mouse are idle** enabled, the menu bar shows **Away** once the idle timeout expires. On entering Away the meerkat settles onto its paws and closes its eyes in both Today and the menu bar. On return it stretches once. Reduce Motion skips both animations. The next input starts the current position's timer at **00:00** with a fresh reminder interval. History keeps the time counted before the break. With idle pausing off, idle time counts toward the same session. Waking, unlocking or reconnecting a desk accessory also starts a fresh timer at the last stable position. Returning adds no posture transition. If the desk moved while the Mac was asleep, choose **Sitting** or **Standing** to correct it. Closing a notification has no position effect.

Open **History** using the tab beside **Today**. It shows counted intervals by date, totals, the longest uninterrupted counted sitting interval and completed automatic transitions. Use the position selector in Today to correct the current state in one click. Manual corrections have no transition count. The Today timer shows the current counted session, or the break timer while position is unknown.

## Local storage and troubleshooting

Data lives under `~/Library/Application Support/DeskTrace/`. The app writes settings, the validated profile and session history as JSON. Raw recordings are opt-in CSV files under `Recordings/`, including separate calibration and evaluation folders. The last confirmed position is retained for history. Startup restores the saved desk state. A new installation starts at Unknown. Session history checkpoints every 30 seconds and on state changes and orderly quit. A crash can lose the latest uncheckpointed seconds or an in-progress raw capture.

If diagnostics reports no samples, use **Reconnect sensors**, then run the eight-second probe above in Terminal. Inspect its exit status and stderr. Exit 3 means the accelerometer could not be opened. Exit 4 means it opened but produced zero valid reports. On this machine, the ordinary-user Terminal probe with activation worked, while a sandboxed probe failed at open. A manual experiment on a system that genuinely requires elevation can be confined to `sudo "$bin/desk-sensor" --activate --seconds 8 > probe.csv`; the ordinary shell creates the file, and the ordinary-user app can replay it. The GUI rejects root execution.

- [Research, upstream licenses and distribution](feasibility.md)
- [Architecture and detector decisions](architecture.md)
- [Measured results and outstanding validation](validation.md)
- [Settings and the support card](screenshots/settings.png) · [Diagnostics](screenshots/diagnostics.png)

### Profile the running app for one hour

Keep updownup running and use your Mac as usual. From the repository root, run:

```sh
python3 scripts/profile-live.py --output "$HOME/Library/Logs/updownup/performance/$(date +%Y%m%d-%H%M%S)-manual"
```

The collector samples every five seconds for one hour. Keep the terminal open for this command. Each run needs a new output directory. Use `--app /Applications/updownup.app` if the app is installed system-wide. `samples.csv` contains readings for the app, its bundled sensor helper, and their total. `summary.json` updates during the run and ends with status `finished`.

CPU is calculated from user and system CPU time, with 100% equal to one fully occupied core. Physical footprint includes compressed memory charged to the process. RSS measures resident memory and is reported separately. A sleeping Mac, missing process or process restart can leave gaps. Use `coverage_s` alongside the mean CPU figure.
