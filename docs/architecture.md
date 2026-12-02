# Architecture and technical decisions

## Acquisition and provenance

```text
desk-sensor (ordinary-user IOKit process) ─┐
recorded CSV + original timing            ├─ SensorProvider → Sample batches → SignalProcessor
deterministic synthetic generator         ─┘                                     │
                                      CalibrationEngine ← labeled clips          ↓
                                         validated profile → TransitionDetector
                                                                      │
                                 ActivityMonitor → DeskStateManager ← classified event
                                                        │
                                        ReminderEngine + SessionStore → SwiftUI
```

**SensorProvider** delivers batches and an end reason. HardwareProvider launches the bundled reader with `--binary` to receive a `DTS2` header followed by fixed-size rows. Each row contains eight little-endian doubles in timestamp, acceleration XYZ, gyro XYZ and lid angle order. Three NaNs mark an unavailable gyro and a NaN lid angle marks a Mac without a hinge sensor or a reading older than 0.5 s. The decoder still accepts seven-column `DTS1` streams. The decoder reassembles split rows, validates measurements and reports a partial row at EOF. The reader flushes at the same 100 ms interval in both binary and default CSV modes and emits status to stderr. Its scope is the two SPU motion endpoints plus the lid angle sensor (HID page 0x20, usage 0x8A), polled as a feature report every 50 ms. CSV recordings append an optional `lid_deg` column; files without it still load. Closing the pipe or terminating the process releases the handles. It installs no service or privileged daemon. Additional mechanisms can supply the same timestamped acceleration stream when meaningful. A direct Bluetooth height source would instead supply authoritative position observations to the state manager. Microphone features would need their own feature type and calibration before fusion.

**Time and units.** Hardware samples carry the HID report's Mach timestamp mapped once per acquisition to Unix seconds. Acceleration uses g and gyroscope values use degrees per second. A gyro vector is optional when no report is within 50 ms. Frequency displays use delivered sample counts and timestamps. Replay preserves timestamps and origin while a separate mode identifies replay. The source picker invalidates in-flight callbacks and rebuilds temporary state. Only live sessions write physical history. Switching back to hardware restores its saved position.

**Processing cost.** The reader permits OS batching, flushes around every 100 ms and uses a run loop. Swift processes batches serially. Diagnostics renders a decimated chart of at most 240 points per series at about 7 refreshes per second with the window open. The menu refreshes once per second. An event stores at most about 55 seconds or 60,000 frames. Raw GUI captures auto-save at 100,000 samples.

## Signal processing and classification

**Travel detection (signal version 3).** New direction profiles do not depend on motor vibration. TravelDetector tracks gravity only while the windowed velocity change over 0.6, 1.5 and 3 s stays below half of its trigger level, so a gentle launch is not absorbed. A change beyond max(floor, 5σ of the resting noise) opens a candidate and freezes the gravity from just before it. The buffered vertical velocity, in 50 ms bins, is explained by a trapezoid (rest, ramp up, steady travel, ramp down, rest) with ramps from 0.2 to 3 s plus a drift that begins with the motion and is clamped to about 0.6 mg. Prefix sums make each candidate fit constant time. The travel hint appears once a launch holding at least 10 mm/s for 0.6 s fits without drift. A trip closes when the trapezoid beats both pure drift and "still travelling with drift" by a wide margin and its stop stays put across consecutive fits with 1.5 s of rest. It needs at least 10 mm/s, 8 cm and 2 s. The sign of the speed gives the direction. Calibration records one rise and one descent and stores their speed and distance; live trips must fall within 65–135% of that range. A hinge change beyond 3° or rotation beyond 18 °/s discards the candidate. Version 1 and 2 profiles keep their original detectors.

On the M5 Pro recordings and synthetic softer variants (1–3 s ramps, motor vibration scaled to 20% or 0%, speed scaled to 60%), the Python prototype found 137 of 144 trips with no wrong direction. The two false trips appeared only with 3 s ramps at 60% speed and little vibration.

SignalProcessor uses elapsed-time exponential smoothing to estimate gravity (3 s time constant). The signed residual projected onto the estimated gravity axis is the vertical signal. Polarity comes from each desk's labeled exemplars. The high-frequency residual of a 35 ms low-pass filter feeds a 65 ms smoothed vector RMS envelope. Tilt deviation and gyro magnitude provide relocation evidence. Signal versions 1 and 2 use no acceleration integration.

New profiles use a causal pulse-pair detector. After 0.5 s of warm-up it averages signed vertical acceleration in four consecutive 0.1 s bins. The average and at least two constituent bins must support the same sign. A pulse with vibration starts a candidate. Direction tracking also accepts a sustained signed launch that matches saved acceleration examples, even with a quiet motor. An opposite pulse at least one second later and at least a quarter of the onset amplitude supplies braking evidence. The detector observes the next 0.4 s to characterize braking before emitting one event. A quiet launch can coast until the calibrated braking window expires. A gap or rotation discards the candidate. Confirmation from acceleration alone requires a steady interval, a sustained opposite pulse, low tilt and rotation, and a matching vertical waveform. Pulse strengths and travel time must agree with a majority of the direction examples, including both examples in a two-trip profile. Absolute height is unobservable. The original vibration-segmentation path remains available for previously saved v1 profiles. Features retain motor duty, vibration RMS, orientation, a 16-bin waveform and the dominant frequency estimate.

CalibrationEngine checks quiet margins and a single candidate per trip. It rejects weak or same-signed onset and braking, excessive rotation, gaps and inconsistent timing. Up and down templates must have opposite polarities. The default direction profile requires two consistent round trips. The optional exact-preset profile scores three training trips in each direction against the remaining exemplars and checks a fourth round trip before saving.

Full classifications require adequate motor duty, opposite-signed endpoints, duration within 79–124% of the selected direction's median, similarity of at least 0.79 and a directional score margin of 0.15. For new profiles the score uses 45% duration, 20% onset/braking amplitude ratio, 15% RMS, 10% duty and 10% waveform correlation. Legacy profiles retain their original scoring. Duration and amplitude ratios penalize mismatch. These are initial engineering thresholds; confidence is a heuristic match or rejection score. Field data must establish their operating range. Closely spaced presets, an interrupted trip near full duration, similar motor sources and gentle laptop movement can produce indistinguishable observations.

## State, activity and durability

DeskStateManager holds the last stable position plus a provisional moving direction when an onset matches calibration. A confirmed direction or full preset match starts a new session. Partial trips, uncertain signals and unrelated movement retain the last stable position and its timer. Detection of an unexpected repeated full direction starts a fresh session at its observed destination. A silent missed trip has no sensor evidence; the next unambiguous full trip can re-establish state.

ActivityMonitor uses aggregate Core Graphics seconds-since-input. The app observes workspace sleep/wake and session-activation notifications, plus distributed screen-lock notifications. The latter and the initial session dictionary lock key are macOS implementation details. Physical lock/wake checks remain part of field validation. It reads no individual key or mouse events. The session timer advances only in countable activity states. Unknown time can trigger breaks and contributes zero sitting or standing history. Dates use the local calendar and interval clipping at midnight. [Apple aggregate idle API](https://developer.apple.com/documentation/coregraphics/cgeventsource/secondssincelasteventtype%28_%3Aeventtype%3A%29)

ReminderEngine calculates due time in counted seconds. Continued activity after a reminder produces another prompt after ten counted minutes unless the position changes. updownup shows a quiet cue in the menu bar and offers snooze in the widget. SessionStore uses atomic JSON replacement. An advisory file lock prevents simultaneous GUI writers to the same directory. A damaged data file pauses history/settings writes and surfaces the read error. A hardware interruption restarts the session timer and retains the last stable desk state. Interruptions add no transitions.

## Layout

| Path | Responsibility |
| --- | --- |
| `Sources/desk-sensor` | Native reader, device activation, timestamped CSV |
| `Sources/DeskCore` | SensorProvider implementations, CSV schema, features, detector, calibration, state, reminders, storage and evaluation |
| `Sources/DeskTrace` | Menu item, SwiftUI views, notifications, lifecycle, login settings and calibration controller |
| `Sources/deskdiag` | Capture, inspect, synthetic generation and held-out evaluation commands |
| `Tests/DeskCoreTests` | Deterministic tests and replay of the actual saved M5 Pro capture |
| `scripts` | Bundle assembly, signing and repeatable resource measurement |
