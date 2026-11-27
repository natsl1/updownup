# Field validation on a real desk

For an existing direction-only profile, use the [direction preview and edge-case protocol](motion-checks.ko.md) without recalibrating. The full-preset evaluation below uses a separately validated profile.

Start with the same MacBook placement, sitting preset, standing preset and load used throughout the experiment. Keep detection sensitivity at **1.00×** for the standard offline evaluator. Choose **Exact presets** in Calibration and complete three training pairs and one validation pair. Leave at least one second of quiet before and after each movement. Store the profile before collecting evaluation data. A failed profile is a feasibility result worth retaining along with those raw clips.

## Capture independent evidence

In Diagnostics enable **Collect held-out evaluation trial** after calibration. Select the scenario and confirm the label. Record one scenario per file. For a full trip, press **Record CSV**, leave a quiet lead-in and select **Mark motor start** when travel begins. Press **Mark motor stop** when the desk actually stops. Wait at least one second before **Save CSV**. The markers come from the observer's clock, independently of detector decisions. Human reaction time contributes uncertainty to latency. For negatives, select IDLE or OTHER and record the whole interval with no complete trip. The app writes the CSV and a companion trial JSON. A full trip missing its markers is saved as raw data and excluded from the scored set.

| Scenario | Label | What to do |
| --- | --- | --- |
| Preset rise | UP | From the sitting preset, press the standing preset and let it finish. |
| Preset descent | DOWN | From the standing preset, press the sitting preset and let it finish. |
| Stationary desk | IDLE | Leave the laptop at rest, then collect several ordinary quiet intervals. |
| Normal input | OTHER | Type, click, scroll and use the trackpad with the desk stationary. |
| Bump or lean | OTHER | Include everyday bumps and leaning on the surface. |
| Laptop movement | OTHER | Slide, rotate or pick up and replace the MacBook. |
| Small adjustment | OTHER | Move a few centimeters in each direction and stop. |
| Interrupted travel | OTHER | Release early or interrupt around mid-travel. Include near-complete stops. |

Return to a known starting preset **between** trials. Record those return movements separately if they are to be scored. Vary motor load, desk contents and ordinary disturbances on later days. Use enough negative hours to expose rare false transitions. Calibration and its two validation trips stay out of this dataset.

## Score the recordings

**Show files** opens Recordings. Each profile gets a separate `evaluation/<profile timestamp>/` subdirectory. Substitute that directory’s timestamp in the command below.

```sh
bin=~/Applications/updownup.app/Contents/MacOS
data="$HOME/Library/Application Support/DeskTrace"
"$bin/deskdiag" evaluate "$data/profile.json" "$data/Recordings/evaluation/PROFILE_TIMESTAMP"
```

The command also accepts a single manifest. Entries use paths relative to the manifest and marker times in seconds from the first CSV sample. This example illustrates the manifest format.

```json
[
  {"file":"rise.csv","events":[{"direction":"UP","start":2.1,"stop":8.8}]},
  {"file":"typing.csv","events":[]}
]
```

The evaluator rejects synthetic data, discontinuous input, overlapping recording periods, training directories and recordings made before profile validation. Each full prediction can match one true trip with at least 50% temporal intersection over union. Matching ignores direction so a wrong-way result appears in the direction metric. Read recall as matched/expected, direction accuracy as correct/matched and false transitions per hour as unmatched full predictions divided by observed recording hours. Signed latencies are decision timestamp minus independently marked stop. Review early decisions, individual latencies and missed trips alongside summary metrics. Short recordings omit real downtime between them from the exposure denominator.

Initial targets are ≥95% full-trip recall, ≥95% direction accuracy, <0.125 false transitions per observed hour and a decision within 3 seconds after the motor stops. Report denominators and exposure along with percentages. One negative eight-hour day with zero errors still provides limited evidence about a rare-error rate. With zero false events over 24 observed hours, the one-sided 95% Poisson upper bound is approximately 0.125/h, conditional on a stable rate.

## Lifecycle and energy checks

Confirm a position, lock the Mac, move the desk while locked, unlock and verify the last confirmed position with no locked time credited. Repeat across sleep/wake, quit/relaunch, lost input and laptop relocation. With a short reminder interval and a manual sitting correction, check delivery, dismissal, snooze and a confirmed upward trip. Verify fallback break prompts from Unknown. Run a separate login-start test after installing the bundle in Applications. Return intervals to the user's preference afterward.

Measure the release app with the menu closed using `python3 scripts/measure.py`. To estimate battery impact, disconnect AC and compare alternating baseline (app quit) and live-monitoring periods of at least 30–60 minutes under matched display, power and workload settings. Record battery energy change, duration and Activity Monitor Energy Impact for each run. Repeat across days. The supplied short AC-powered sample cannot establish battery drain.
