# Hardware validation and performance

**Initial probe, before physical calibration on 2026-11-25.** Built-in IMU acquisition is feasible on this Mac. It delivered repeatable live samples through a separately launched CLI and the actual menu bar app as an ordinary user. Whether this desk produces distinguishable full raises and lowers remains unresolved. No person performed and independently labeled physical desk travel during development. updownup ships with automatic live direction confirmation gated by physical calibration.

Four subsequently confirmed physical clips and the revised detector are evaluated in the [four-trip replay report](desk-trip-replay.ko.md). The measurements below describe the initial implementation.

## Measured on the target machine

MacBook Pro Mac17,8, Apple M5 Pro, 24 GB, macOS 27.0.1 (26A434), native arm64. The package targets macOS 14+. Compatibility on earlier systems and other Mac models is untested.

| Check | Observation |
| --- | --- |
| I/O Registry | SPU accel and gyro endpoints present on vendor page 0xFF00, usages 3 and 9. Device ReportInterval was 8,000 µs. |
| Sandboxed open | Both opens returned 0xe00002e2. |
| Ordinary-user open, passive | Both opens succeeded. No callbacks during the four-second startup watchdog. |
| Ordinary-user open, activated | All six motion-driver property writes succeeded. The eight-second reader run received 1,070 acceleration reports and 1,064 gyro reports. Zero rejected packets. |
| Saved capture | 8.0355 s from first to last sample, 133.0348 Hz. Median spacing 7.517 ms, range 7.500–7.518 ms. Six rows have empty gyro fields. Median acceleration magnitude 0.9821 g. |
| Processed capture | updownup measured vertical RMS 0.000669 g and peak vibration envelope 0.002581 g. Unlabeled conditions preclude treating those values as calibrated sensor noise. |
| Packaged recording CLI | A separate four-second OTHER capture delivered 535 acceleration and 535 gyro reports at 133.06 Hz, zero rejected. The recording command exported and reread the CSV for summary statistics. |
| App | The release GUI displayed changing live data at about 133 Hz. Menu and diagnostics captures are native app view snapshots. A separate synthetic run classified a full upward trip and showed Standing in its temporary session. |
| Build and test | Release bundle and two nested CLIs are arm64 Mach-O binaries. Ad-hoc signature verification passed. Twelve XCTest cases passed with zero failures. |

The registry and raw capture are independently inspectable. [Host inspection](host.md) · [Source-tagged hardware CSV](../recordings/m5-pro-unlabeled.csv) · [Live diagnostics](screenshots/diagnostics.png) · [Demo popover](screenshots/menu.png)

## Resource use

The release app ran for 35 seconds with both sensors active, no calibration profile, the popover and diagnostics window closed, and an isolated data directory. A separate process sampled `ps` every two seconds and summed CPU and RSS for the app and its reader. Seventeen observations included both processes. A final status check confirmed live data at 133.06 Hz. AC was attached. Normal background workload was uncontrolled.

| Measure | Mean | Maximum observed |
| --- | ---: | ---: |
| Sampled process CPU, percent of one core | 0.63% | 2.7% |
| Summed resident memory | 63.0 MiB | 67.6 MiB |

The RSS sum can include shared pages twice. The short run characterizes a connected, closed-menu acquisition session. Open charts, repeated classifications, long-term memory and energy use need longer, matched runs. No battery-drain or negligible-impact claim follows from this sample. [Raw measurements](live-performance.json) · [Measurement script](../scripts/measure.py)

## Detector evidence

| Outcome | Engineering target | Physical result |
| --- | --- | --- |
| Complete-trip recall | ≥95% | No labeled full trips available |
| Direction accuracy among matched trips | ≥95% | No labeled up/down trials available |
| False full transitions | <1 per eight observed hours | No scored negative exposure with a calibrated hardware profile |
| Decision latency from physical stop | Within 3 s | No independently marked motor stops available |
| Battery impact | Negligible in normal use | On-battery A/B comparison pending |

Synthetic fixtures verified both directions, interrupted and short travel, impulse/rotation and typing rejection, withheld validation failure and quiet-tail decision timing. Tests also exercise partial and uncertain state recovery, timers, snooze, idle/lock/sleep accounting, day boundaries, JSON persistence, real CSV replay and evaluation data guards. The synthetic waveform was constructed to exercise the detector's hypothesis. Its outcomes cannot estimate real-world performance.

## What to test next

1. Calibrate one desk with three full up/down training pairs and a subsequent validation pair. Keep rejected clips to identify whether edge direction, motor vibration, duration or consistent placement is the limiting factor.
2. Record new departures, arrivals, false-positive scenarios and prolonged ordinary work. Score the separate dataset with manual motor markers. Inspect the false positives and misses before tuning thresholds. Reserve another held-out set after tuning. [Field protocol](field-protocol.md)
3. Measure energy on battery, long-session memory and behavior across actual screen lock, system sleep and login. Notification delivery and login-item registration depend on user settings and were not exercised against the user's account. This build uses a local ad-hoc signature. Distribution and notarization require separate work. [Feasibility and distribution](feasibility.md)
