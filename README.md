# ScreenBridge

**English** · [简体中文](README.zh-CN.md)

**Move between Mac displays as if they were one.** ScreenBridge is a menu bar app that keeps the pointer on a straight path across displays of different sizes and makes hot corners easier to reach.

![The pointer drops at the seam by default and travels straight across with ScreenBridge.](docs/assets/crossing.gif)

[Try the demo](https://screenbridge.nicelittle.app/en/) · [Download for Mac](https://github.com/fangbinwei/ScreenBridge/releases/latest) · [Install](#install) · [Build from source](#build-from-source) · [Contribute](CONTRIBUTING.md) · [Report a security issue](SECURITY.md)

## Why does my pointer jump up or down when I move between screens?

Two displays can have different sizes or scaling settings. When you move your mouse straight across, the pointer can land higher or lower than you expect. ScreenBridge uses the physical dimensions of each display to line up the pointer’s path. When you drag a file or window, macOS handles the crossing as usual.

## Get started

1. Open ScreenBridge and grant Accessibility access when prompted. Turn on ScreenBridge in **General**.
2. Move the pointer between displays. If it goes where you expect, you’re all set.
3. If the pointer still jumps, open **ScreenBridge Settings → Displays**. In the diagram, drag the display next to your main display to match its position on your desk. Line up the guides with the same number on both screens. Release the mouse to update the display arrangement in macOS.
4. To use a corner next to another display, open **Hot Corners** and choose an action for that corner.

Click the curved left arrow (**Undo Last Change**) to undo one adjustment. Click the clock with a backward arrow and confirm to restore the layout and calibration you had when you opened Settings. Closing Settings keeps your changes. The next time you open Settings, both buttons start out disabled.

## Install

ScreenBridge runs on **macOS 13 or later** on Apple silicon and Intel Macs. It follows your Mac’s preferred languages and supports English and Simplified Chinese. You can set a language just for ScreenBridge in **System Settings → General → Language & Region → Applications**, then reopen the app.

Download the [latest release](https://github.com/fangbinwei/ScreenBridge/releases/latest) and choose the file ending in `-universal.zip`, or [build from source](#build-from-source). Release builds use an ad hoc signature and haven’t been notarized by Apple. macOS may block them on first launch. [Read Apple’s guidance](https://support.apple.com/en-us/102445) and only run a build you trust.

1. Unzip the download, move `ScreenBridge.app` to Applications and open it there.
2. In **General**, click **Open System Settings**. Turn on ScreenBridge under **Privacy & Security → Accessibility** so it can reposition the pointer.
3. Return to **General** and turn on **Enable ScreenBridge**. Try moving the pointer across your displays.

If access looks enabled but the app still asks for it after an update, quit ScreenBridge, remove the old entry from Accessibility, then add and enable the copy in Applications. Reopen it and turn on **Enable ScreenBridge**.

Closing Settings leaves the app running. If you hide its menu bar icon, open ScreenBridge from Spotlight. It remembers whether you left it on. It doesn’t add itself to your login items.

## Updates

Choose **Check for Updates** from the menu bar or **Settings → General**. To check daily while the app is running, turn on **Automatically check for updates** in General. It’s off by default. If a check fails, the app retries after an hour. A dot next to the menu bar icon indicates a new version. If you hide the icon, you can still see updates in General.

**View on GitHub** opens the release notes and downloads in your browser. Quit ScreenBridge before replacing your copy. The app never downloads or installs updates itself. **Skip This Version** silences reminders for that release only. You can still find it with a manual check.

## Fine-tune your displays

![Display settings for a laptop, a main display and a portrait display.](docs/assets/displays-en.png)

- **Check the path.** Drag the arrow in the diagram to preview a crossing. The first time you open **Displays** for a new setup, click **Watch Calibration Demo** below the diagram. After you adjust the layout or close Settings, you can replay it from **How to Calibrate…**, or turn on **Show alignment guides** to check the actual screens. If all the lines are off by the same amount, move the display a little. If only the outer lines drift apart, check the diagonal size under **Displays → Display Sizes**. Pointer alignment is on by default when the display sizes are reliable. Otherwise, enter the sizes and turn on **Align the pointer across displays**.
- **Move a display.** Drag a side-by-side display up or down, or a stacked display left or right. The main display stays put. Displays attached farther along the same chain may move together. Hold Option to skip snapping to edges and centers. Press Esc to cancel a drag.
- **Enter a position.** Click a neighboring display and edit the number below it. It measures the distance between centers in millimeters. Positive moves down, or right for stacked displays. Zero aligns the centers. Each step moves 1 mm. On macOS 14 or later you can also select a display and use the arrow keys, or Shift with an arrow for 10 mm. Repeated steps are applied together after a half-second pause.
- **Check the limits.** Side-by-side, stacked, portrait and grid layouts are supported. A crossing needs a shared edge. You can’t jump over a display or cross at a single point of contact. For loops such as a 2×2 grid, use **System Settings → Displays → Arrange** to move displays and **Adjust Offsets…** to calibrate individual edges without moving them. Mirrored displays can’t be rearranged here.
- **Reach a shorter screen.** An open circle shows where the pointer can enter beyond the next display’s edge. Keep pushing to cross from the main display. From a secondary display, reaching the edge is enough. Turn off **Allow crossing beyond the next display’s edge** to leave those crossings to macOS.

**Changes to the arrangement persist in macOS**, even if you pause or quit ScreenBridge. Dragging a display, editing its position, undoing, and restoring can change the arrangement even when ScreenBridge is paused or pointer alignment is off. macOS may move windows too. Neither undo nor restore moves windows back. Changing the arrangement outside ScreenBridge resets both history buttons. Calibration is saved for each display connection and survives unplugging a display.

## Hot corners

ScreenBridge imports supported macOS actions the first time you use it. Choose an action and an optional modifier for each corner of the main display. You can still use hot corners with one display.

- Slide along a shared edge into the corner. The guard keeps the pointer on the main display for the last 48 pt by default. The action fires once when the pointer reaches the trigger area (4 pt by default). You can set it to 1–48 pt independently of the guard area. Move away to trigger it again.
- Hold Shift to cross a guarded corner unless the action itself requires Shift. Set **Guard area** to 0 to turn off the guard. Unassigned corners let the pointer cross normally.
- If an exposed corner also has an action in System Settings, macOS handles it. To use ScreenBridge’s action there, turn off that corner in **System Settings → Desktop & Dock → Hot Corners**.

## Privacy and troubleshooting

Pointer correction and hot corners work offline. Update checks fetch `https://screenbridge.nicelittle.app/appcast.json` and compare versions on your Mac. The request doesn’t include your installed version, display layout, preferences or diagnostics. ScreenBridge doesn’t change mouse speed or record keystrokes or pointer paths. When tracking stops, it saves session counters and timing data to `~/Library/Logs/ScreenBridge/last-session.json`. Preferences live in the `local.screenbridge.app` domain.

If a display change temporarily makes protection unavailable, ScreenBridge pauses and resumes when the layout is usable again. A manual pause stays in effect. Losing Accessibility access or repeated tracking failures returns pointer movement to macOS.

## Build from source

Use Swift 6.2 or later. The app has no third-party dependencies. With full Xcode selected, the default build targets Apple silicon and Intel. With only the Command Line Tools, it builds for your Mac. You can also request `--native` or require both architectures with `--universal`. From the project root, run

```sh
swift run MappingChecks
bash scripts/build-app.sh
open dist/ScreenBridge.app
```

For the full test suite, select full Xcode and run `swift test`.

The build uses the local ScreenBridge Local Signing identity if available, otherwise an ad hoc signature. Set `SCREENBRIDGE_SIGN_IDENTITY` to select a different identity. Use `bash scripts/build-app.sh --install` to replace the copy in Applications and launch it.

To inspect the current layout without changing it, run `dist/ScreenBridge.app/Contents/MacOS/ScreenBridge --diagnose`. To try practice mode with a temporary copy of your preferences, quit the app and run `open dist/ScreenBridge.app --args --dry-arrange`. Displays snap back when you release the mouse. Quit and reopen normally when you’re done.

### Preview the website

Run `python3 scripts/render-site.py` and open `dist/preview/index.html`. In a clean Git checkout with full Xcode, run `bash scripts/build-app.sh --universal` followed by `bash scripts/build-site.sh` for the complete site in `dist/site/` with the app and a source archive of the current commit. Both commands generate local files only.

### Contributing

`Sources/BridgeCore` handles display geometry, routing and undo. `Sources/ScreenBridge` contains the menu bar app, settings, display transactions and pointer tracking. `Sources/PointerTransport` provides the IOKit bridge. Mapping checks and unit tests use simulated layouts. They can’t tell you how a physical mouse feels on a specific desk.

[Release guide](docs/releasing.md) · [Change history](CHANGELOG.md) · [Localization guide](docs/localization.md) · [Apache License 2.0](LICENSE) · [NOTICE](NOTICE)
