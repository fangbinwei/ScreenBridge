# ScreenBridge user guide

[Install and build](../README.md) · [简体中文](guide.zh-CN.md) · [Try the demo](https://screenbridge.nicelittle.app/en/)

## What if the pointer still jumps?

Move the pointer across the seam. If it goes where you expect, you can close Settings. Test without dragging a file or window, since macOS handles those crossings.

![Display settings for a laptop, a main display and a portrait display.](assets/displays-en.png)

1. Open **Settings → Displays** and drag the arrow to preview a crossing. Choose **Watch Calibration Demo** or **How to Calibrate…** for a walkthrough that leaves your layout unchanged.
2. Drag a neighboring display in the diagram to match its position on your desk. Move side-by-side displays up or down and stacked displays left or right. Hold Option to skip snapping or press Esc to cancel.
3. Look at the physical screens. Guides with the same number should form a straight line. Turn on **Show alignment guides** to check again after you release the mouse. If every line misses by the same amount, move the display a little. If only the outer lines drift apart, check the diagonal in inches under **Display Sizes**. **Align the pointer across displays** is on by default when the dimensions are reliable.

**Releasing the mouse changes the display arrangement in macOS.** This works even when ScreenBridge is paused or alignment is off. The layout persists after you quit, and macOS may move windows. Choose **Undo Last Change** to step back, or click the clock icon and confirm to restore the layout and calibration you had when you opened Settings. Neither restores window positions. Closing Settings or changing the layout in macOS clears the undo history.

### Fine adjustments

Select a neighboring display and edit the number below its name. It measures the distance between display centers in millimeters. Zero lines up the centers. Positive values move the display down, or right for stacked displays. Each step moves 1 mm. Repeated steps take effect together after a half-second pause. On macOS 14 or later, use the arrow keys for 1 mm steps or Shift and an arrow for 10 mm.

### Multiple displays

- Landscape, portrait and stacked layouts work together. Displays need a shared edge to cross. The pointer can’t skip a display. Moving one display may move others connected to it.
- For a loop such as a 2×2 grid, use **System Settings → Displays → Arrange** to move displays, then **Adjust Offsets…** to calibrate individual edges. Mirrored displays can’t be rearranged here.
- An open circle shows where the pointer can enter beyond a shorter display’s edge. Keep pushing to cross from the main display. On the way back, reaching the edge is enough. Turn off **Allow crossing beyond the next display’s edge** to leave this to macOS.

## How do I reach a hot corner next to another display?

Choose an action for a corner of the main display in **Hot Corners**, then slide along the edge into that corner. This also works with one display. ScreenBridge imports supported macOS actions on first use.

- The **Guard area** keeps your pointer on the main display for the last 48 pt by default. The **Trigger area** determines how close you need to get to the corner. It defaults to 4 pt. Move away to trigger the action again.
- Hold Shift to cross a guarded corner unless the action itself requires Shift. Set the guard area to 0 to disable it.
- If an exposed corner has an action in macOS, the system handles it. To use ScreenBridge’s action there, clear that corner in **System Settings → Desktop & Dock → Hot Corners**.

## Updates

Choose **Check for Updates** in the menu bar or **General**. Automatic checks are off by default. If enabled, ScreenBridge checks daily while running and shows a dot by its menu bar icon when an update is available.

- **Upgrading from v0.5.0?** This version can only notify you. To install v0.6.0, choose **View on GitHub**, download and unzip the `-universal.zip` file, quit ScreenBridge and replace the copy in Applications.
- **After installing v0.6.0**, open **General → Review Update…** when a newer version is available. Confirm in the Sparkle dialog to download and install it. Checking for updates alone never downloads or installs the app. You can still use **View on GitHub** to update manually.

The app is ad hoc signed and hasn’t been notarized by Apple. After an update, macOS may ask you to grant Accessibility access again.

## Troubleshooting

- **Already allowed, but still prompted after an update?** Choose **Open System Settings** in General. Locate the app in Finder first (use **Show in Finder** if available), then quit ScreenBridge. In the list of allowed apps, select only its old entry and click **−**. Click **+**, choose the same copy in Applications, allow access and reopen it. Check **Enable ScreenBridge** in General.
- **Missing menu bar icon?** Closing Settings leaves the app running. If you hid its icon, open ScreenBridge from Spotlight. The app doesn’t add itself to your login items.
- **Paused after reconnecting a display?** ScreenBridge resumes when the layout is usable again. If you paused it yourself, turn it back on manually.
- **How do I change languages?** ScreenBridge follows your Mac’s preferred languages. Choose English or Simplified Chinese in **System Settings → General → Language & Region → Applications** and reopen the app.

## Collect a diagnostic log

Debug Mode is off by default in current source builds and ScreenBridge Dev. The **v0.5.0 release** saves a local summary whenever tracking stops. It has no recording controls.

1. Open **Settings → General** and click **Start Recording** under **Debug Mode**.
2. Reproduce the issue. For pointer issues, make sure **Enable ScreenBridge** is on. The menu bar icon shows **REC** while recording. Pausing tracking or closing Settings leaves the recording open.
3. Click **Stop and Save** or choose **Stop Debugging and Save Log** from the menu bar. Finder selects `last-session.json`.

Quitting normally during a recording also saves it. Each save replaces the previous summary. It includes macOS and app versions, recording times, Accessibility and tracking status, display counts, crossing settings, event counts, timing and errors. ScreenBridge never uploads the log. Review it before sharing it in a [bug report](../CONTRIBUTING.md).

## Uninstall

1. To delete settings, calibration and logs, choose **Settings → General → Clear Local Data and Quit…** and confirm. This also discards any recording in progress. To keep your data, simply quit.
2. Move the app to the Trash. To revoke its permission, select its entry in **System Settings → Privacy & Security → Accessibility** and click **−**.

Clearing data affects only the selected edition. Your macOS display arrangement and any separate backups stay intact. After a reset, Dev copies available calibration from the release again on its next normal launch.

| Edition | Preferences | Diagnostic log |
| --- | --- | --- |
| ScreenBridge | `~/Library/Preferences/local.screenbridge.app.plist` | `~/Library/Logs/ScreenBridge/last-session.json` |
| ScreenBridge Dev | `~/Library/Preferences/local.screenbridge.app.dev.plist` | `~/Library/Logs/ScreenBridge Dev/last-session.json` |

Clear Local Data and Quit also clears the Sparkle update cache in `~/Library/Caches/local.screenbridge.app/org.sparkle-project.Sparkle`. If this folder remains after quitting, you can move it to the Trash when no update is in progress.

**Using the v0.5.0 release?** It has no clear-data button. Quit first. To erase its settings and calibration, run `defaults delete local.screenbridge.app` in Terminal. In Finder, press Shift-Command-G, enter `~/Library/Logs/ScreenBridge/` and move just `last-session.json` to the Trash if present. Then follow step 2.

## Privacy

Pointer alignment and hot corners work offline. Even in Debug Mode, ScreenBridge doesn’t record keystrokes, pointer paths or screen contents.

Update checks fetch [appcast.json](https://screenbridge.nicelittle.app/appcast.json) and compare versions on your Mac. The request doesn’t include your installed version, display layout, preferences or diagnostics. In v0.6.0, clicking **Review Update…** asks Sparkle to verify the signed `appcast.xml` from the same site. If you confirm, Sparkle downloads the universal ZIP from GitHub Releases and verifies its signature before unpacking it.

The website uses [Cloudflare Web Analytics](https://developers.cloudflare.com/web-analytics/) for aggregate page views and referrals. Selecting the app download shows the installation guide and links directly to GitHub Releases. The app doesn’t report installations or launches.

Remove personal information from screenshots and logs before [reporting a problem](../CONTRIBUTING.md).
