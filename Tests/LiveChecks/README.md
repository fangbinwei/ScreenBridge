# Actual cursor integration check

`PointerProbe.swift` sends only mouse-move events; it never clicks or types. It moves the real desktop pointer and can open Mission Control through ScreenBridge, so obtain explicit authorization before running it. Do not move the physical mouse during a run.

```sh
swiftc Tests/LiveChecks/PointerProbe.swift -o /tmp/screenbridge-pointer-probe
/tmp/screenbridge-pointer-probe --move-pointer
```

Prerequisites: ScreenBridge enabled, position correction off, main top-right corner assigned to Mission Control, a display adjacent to its right, protection radius at least 25 pt. The probe enters the main top-right area, waits for the animation, then pushes right 40 times and reads the actual global pointer position after each move. It also checks that moving inward releases the barrier and ordinary crossing remains possible. It restores the initial pointer position afterward. Press Escape to dismiss Mission Control if it remains open.

Exit 0 requires zero escaped samples and normal crossing allowed. Exit 1 indicates failure; exit 2 indicates missing permission or explicit execution flag. This verifies real WindowServer pointer state under synthetic input, not physical-device acceleration or latency. Sampling after each move does not rule out sub-frame flicker.

Keep before/after output with version numbers. Geometry unit checks or an enabled UI state are not substitutes for this check.

## Relative input probe

The second probe uses IOHID relative mouse movement, checks existing event-posting permission without requesting broader access, and sends no buttons or keys. The app now also uses the legacy absolute-position variant to synchronize the relative-input origin. Obtain the same explicit authorization before running it.

```sh
clang Tests/LiveChecks/RelativePointerProbe.c -framework ApplicationServices -framework IOKit -o /tmp/screenbridge-relative-probe -Wno-deprecated-declarations
/tmp/screenbridge-relative-probe --move-pointer
/tmp/screenbridge-relative-probe --move-pointer --stress
```

Use `--down-exit` instead of `--stress` to check downward release. Both release variants require movement on the very first inward step, a total inward displacement over 100 pt, and an exact hold 24 pt inside the main screen. The observer’s `unexpectedMotionEvents` count also includes app-generated positioning echoes; it does not identify user interference.

Default: 40 movements spaced 25 ms apart. Stress: 400 movements spaced 2 ms apart. WindowServer may coalesce events, so submitted movements and app callback counts can differ.

## Archived test results

The JSON reports retain test geometry and timing measurements. Display names have been generalized and wall-clock timestamps reduced to dates. Remove device identifiers and unrelated desktop information before sharing new results.

## 2026-09-28 results

See `results-2026-09-28.json`. Both automated input methods passed on 0.2.4 despite reports of escapes with a physical mouse. Thus these probes do **not** reproduce that bug. Version 0.2.5 additionally updates the actual cursor using CGWarpMouseCursorPosition during protected holds, and passed 400 relative inputs with zero sampled escapes and normal crossing after release. Its session recorded 303 cursor warps and no failure. This is a regression check, not proof that the physical-mouse issue or perceived lag is resolved. Mission Control visibility was not independently verified by these scripts.

## 0.2.7 release regression

The older probes used absolute relocation to leave the corner and missed accumulated relative-input displacement. The updated probe performs 20 relative inward steps and checks the first step as well as overall release. Clean engine-harness runs in both directions held at (2024, 24), then moved exactly 12 pt on every inward step. The harness does not independently measure Mission Control visibility or physical-device latency. Production-app results are recorded separately from harness results.

Packaged 0.2.7 production app: both left and down runs passed, 40 outward pushes each, zero sampled escapes, hold (2024, 24), immediate 12 pt inward response, and normal crossing afterward. Correction remained disabled and the app remained enabled after the tests.

## Mission Control transition audit

`OverviewState.swift` resolves Dock by bundle identifier and PID (its visible name is localized). It only counts on-screen layer-18 Dock windows matching active display bounds; it records no window titles or screenshots. This is an observed OS detail, not a supported Mission Control state API, so it must be interpreted with a paired transition. Compile with `swiftc Tests/LiveChecks/OverviewState.swift -o /tmp/screenbridge-overview-state`.

On packaged 0.2.7, count was 0 before entry, 2 after the protected corner opened Mission Control, 2 during outward pushes and after inward release, then 0 after invoking the system Mission Control app again. The concurrent 40-push probe passed with zero escaped samples and immediate inward response. System shortcuts sent via the UI tool did not dismiss Mission Control; invoking its app did. Final production diagnostics: 160 holds, 0 position corrections, no failure, longest event callback 1.291 ms. This callback timing does not measure physical-device latency.

## 0.2.8 crossing correction acceptance

The earlier crossing experiment was inconclusive: its trace included motion outside the scripted horizontal steps. A four-millisecond position poll can also observe normal event coalescing. Those outputs are not evidence that the original jitter is fixed.

Preparation performs no mouse movement, does not start the live engine, and does not replace the installed app:

```sh
python3 scripts/check-crossing.py
```

This runs the 65 core checks, compiles the exact candidate engine and the relative-input probe, and runs eight acceptance-validator cases. The cases reject native/unadjusted landing heights, a missing reverse correction, a missing crossing, extra vertical motion, an invalid start, and failed pointer restoration.

Before running the desktop test, get permission from anyone using the Mac, agree on a hands-off interval and quit the installed copy of ScreenBridge. Keep the mouse and trackpad idle throughout the run.

```sh
python3 scripts/check-crossing.py --move-pointer
```

The runner refuses to start a second filter alongside a running ScreenBridge. It compares a baseline with correction disabled and a run with correction enabled. Both use the current display dimensions, default physical center alignment, and a point 30% down the main display. A display must be adjacent on the right at that height. The expected corrected height is calculated independently from physical display dimensions, not by the production Mapper. If it is indistinguishable from native height, the fixture is rejected. It checks the first corrected landing, immediate movement after crossing, no sampled reversal or extra vertical movement, reverse mapping, pointer restoration, and engine liveness through the entire test. Each engine has a 12-second fallback exit and the runner terminates it in `finally`.

Results and traces are saved under `.build/live-checks/`. Investigate failures and rerun interrupted tests. Restore the installed app's previous settings and let anyone waiting know the test has finished. A passing harness run still requires installing and checking the final packaged app before release. Tests sample real desktop state under synthetic input; they do not establish physical-device acceleration, perceived smoothness, or absence of sub-frame flicker.

Both the native and corrected harness runs passed, as did the installed 0.2.8 package. Each run had zero sampled stalls, backtracks, extra vertical changes, and return-height error. Corrected landing was 430.000 pt vs 430.192 pt expected. Packaged diagnostics confirm two corrections and no failure. A subsequent physical-mouse test still showed jumps, with 1303 stale-event discards after only 2 corrections. Its synthetic acceptance is insufficient; do not treat this version as fixed.

## 0.2.9 clock regression

A passive 271-event sample from source PID 0 showed all event timestamps about 30,120–30,134 seconds behind Dispatch uptime when treated as nanoseconds. The machine Mach timebase is 125/3 nanoseconds per tick. The candidate normalizes the two supported representations against callback arrival time and uses no ordering cutoff for unrecognized clocks. Unit cases cover mixed hardware/synthetic representations, 2000 consecutive fresh hardware events, genuinely queued input, unknown timestamps, and Intel’s unit timebase. Hardware clock observations and regression results are recorded below.

A second passive physical-input sample confirmed the conversion: 891 source-PID-0 events had ages 0.130–10.883 ms (mean 1.835 ms), with no future or over-50-ms timestamps after scaling by 125/3. This establishes the timestamp representation, not physical crossing behavior. Subsequent automatic regression results follow.


## 0.2.9 causal reproduction and packaged acceptance

See `correction-0.2.9-results.json` for preserved results, including failures. The runner now also compiles a control harness whose only functional difference is bypassing clock normalization. `--mach-timestamps` uses a bounded event tap to give scripted relative steps the raw Mach clock observed from the physical device. It requires at least 75 stamped movements, so ordinary synthetic timestamps cannot stand in for this check. A separate sampler requests cursor state every millisecond; that is a sampling interval, not guaranteed measurement resolution.

- Native baseline with Mach timestamps: passed.
- Control engine with standard timestamps: passed, showing why the earlier synthetic test missed the defect.
- Control engine with Mach timestamps: reproduced 74 stationary samples, one backtrack, and a failed return crossing (84 pt height error).
- Fixed engine with both timestamp formats: clean runs passed, two corrections each, zero stale discards, zero backtracks or extra vertical changes, correct landing within 0.192 pt and zero return-height error.
- Installed 0.2.9 with Mach timestamps: passed; two corrections, 79 converted timestamps, zero stale discards, callback maximum 1.529 ms, no engine failure. Its 1820 cursor samples had no unexpected height. The app was then restored to running with correction disabled and corner protection enabled.

An earlier fixed-engine run had one stationary sample at the first crossing; it remains recorded as failed. Later instrumented clean runs passed without changing acceptance thresholds. A separate 8 ms sampling investigation had six stationary endpoints in the native baseline and three in the corrected run, with no backtracking or height error; **neither passed the strict zero-stall validator**. Those faster samples cannot by themselves distinguish event/display scheduling from a lost input. Instrumented engine callbacks reached 19.143 ms in one run, so these results do not establish latency equivalence to native input.

`CrossingProbe --interval-us N` accepts 1000–25000 microseconds for scheduling investigations. The acceptance default stays 25000. `EngineHarness` explicitly starts a recording, reads the summary in a temporary directory and clears it after the run. Its conversion, discard, correction and failure counts are independent of the installed app’s log. Test-only pointer traces stay under `.build/live-checks/`. No automated test clicks or types, and all pointer-moving checks require the explicit flag and advance notice to the user.


## 0.2.10 configured-corner regression

The generic shared-edge guard previously protected both ends even when Dock had no action at one end. Routing now defaults to no protected corners; the running session passes only its configured, covered main-screen Mission Control targets with satisfied modifiers. The existing corner activation and sustained barrier use those same targets. Native and unsupported actions remain under macOS control.

67 core checks pass, including top-right protected while bottom-right passes, an empty target set passing, horizontal reverse-edge selection, and vertical corner selection. On this machine Dock reports top-right action 2 and bottom-right action 1 (none). The packaged diagnostic identifies only top-right as a fallback target. This regression was checked without moving the user's pointer; deployment requires refreshing the existing Accessibility grant after the ad-hoc signature changes.

## 0.2.13 packaged acceptance

See `results-0.2.13.json`. Packaged app with correction enabled, 48 pt band, top-right covered by a portrait display on the right. All five pointer probes passed: zero escaped samples, hold at (2024, 24), immediate inward release left and down. The new `--diagonal` mode (combined (12,1) alternating with single-axis (0,1) after the corner triggers) slid to (2024, 43) inside the band and never crossed.

Free movement 28–40 pt from the corner did not open Mission Control; sliding to the corner point (2046, 0) and pushing into the covered corner did (verified by screenshot). `OverviewState` reported 0 while Mission Control was visibly open, so its layer-18 heuristic no longer works on macOS 27.2; use a screenshot or another signal instead.

The first crossing run failed one native step (the next event arrived 59 ms late; the engine passed events unchanged) after the previous test had left the pointer at the corner. It is preserved as a failure. With the pointer parked mid-screen the rerun met all five expectations, including the intentional control failure. `check-crossing.py` now links against the Swift 6.4 build layout (`.build/out/Products`) and refuses build products older than the current build; previously it could have picked up stale September objects.

## 0.2.14 packaged acceptance

See `results-0.2.14.json`. The hold moved from 24 pt inside the main display to its own edge, so the relative probe now expects (edge - 1, top + 24). Relative probes left, down, diagonal and stress passed with zero escaped samples; the pointer position changed only twice per run (approach to the edge, then held), including 400 pushes. A new release-and-return probe (trigger, 36 pt inward, cross right, straight back left) crossed to (2106, 166) with position correction and returned to (1818, 30); before the fix a native crossing at that height landed where a straight return stopped at the right display's left edge (reproduced at y = 100).

Known difference: `PointerProbe.swift` (synthetic absolute moves) sampled 3 and then 1 of 40 positions outside the main display by 11 pt. Session counters for the second run show every outward event held (39 holds, 0 released crossings, no failure), and the excursion did not accumulate, so this is a transient read of the dropped event's position rather than an escape. It did not occur with 0.2.13's inset hold, where every other push stayed inside. Shift could not be exercised: the `IOHIDPostEvent` flags argument does not set the event's modifier flags.


## 0.2.15 packaged acceptance

See `results-0.2.15.json`. Returning left from the parts of the portrait display beyond the main display's physical height (y = 100, 0, -200 above; 1400 below) now enters the main display at y = 5 or 1146 instead of stopping. After a trigger, pushing down-right slides along the edge and crosses once out of the 48 pt band, landing with position correction; a diagonal that stays inside the band is still held. All relative corner probes passed with zero escapes.
