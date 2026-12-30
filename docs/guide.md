# ScreenBridge user guide

[Install and build](../README.md) · [简体中文](guide.zh-CN.md) · [Try the demo](https://screenbridge.nicelittle.app/en/)

## What if the pointer still jumps?

Move the pointer across the seam. If it goes where you expect, you can close Settings. Test without dragging a file or window, since macOS handles those crossings.

![The laptop display is orange, to the left of the blue main display. Numbered guides run across both screens.](assets/displays-en.png)

1. Open **Settings → Displays** and drag the arrow to preview a crossing. Choose **Watch Calibration Demo** or **How to Calibrate…** for a walkthrough that leaves your layout unchanged.
2. Drag a neighboring display in the diagram to match its position on your desk. Move side-by-side displays up or down and stacked displays left or right. Hold Option to skip snapping or press Esc to cancel.
3. Look at the physical screens. Guides with the same number should form a straight line. Turn on **Show alignment guides** to check again after you release the mouse. If every line misses by the same amount, move the display a little. If only the outer lines drift apart, check the diagonal in inches under **Display Sizes**. **Align the pointer across displays** is on by default when the dimensions are reliable.

**Releasing the mouse changes the display arrangement in macOS.** This works even when ScreenBridge is paused or alignment is off. The layout persists after you quit, and macOS may move windows. Choose **Undo Last Change** to step back, or click the clock icon and confirm to restore the layout and calibration you had when you opened Settings. Neither restores window positions. Closing Settings or changing the layout in macOS clears the undo history.

### Fine adjustments

Click a neighboring display and edit the number that appears below or beside it. It measures the distance between display centers in millimeters. Zero lines up the centers. Positive values move the display down, or right for stacked displays. Each step moves 1 mm. Repeated steps take effect together after a half-second pause. On macOS 14 or later, use the arrow keys for 1 mm steps or Shift and an arrow for 10 mm.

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

Choose **Check for Updates** in the menu bar or **General**. Automatic checks are off by default. If enabled, ScreenBridge checks daily while running, retries failed checks after an hour and shows a dot by its menu bar icon when an update is available.

- **v0.6.6 and later** — Manual and automatic checks ask GitHub for the latest stable release first. No account or token is needed. If that check fails, ScreenBridge tries the website unless you’re offline, authentication is required or you cancel. Either source can offer an in-app update.
- **v0.6.5** — Automatic checks use only the website. If a manual check fails, ScreenBridge may find a newer release on GitHub and show a link. To update in the app, check again when the website is reachable.

- **Upgrading from v0.5.0?** This version can only notify you. Choose **View on GitHub**, download and unzip the `-universal.zip` file, quit ScreenBridge and replace the copy in Applications.
- **In v0.6.0 or later**, open **General → Review Update…** when a newer version is available. Confirm in the Sparkle dialog to download and install it. Checking for updates alone never downloads or installs the app. You can still use **View on GitHub** to update manually.

Starting with v0.6.2, official releases use ScreenBridge’s own long-term, self-signed certificate. Apple hasn’t notarized the app. If you’re upgrading from v0.6.1 or earlier, macOS may ask you to grant Accessibility access again. Using the same certificate should reduce repeat prompts on later updates. You don’t need to install a certificate or change any trust settings.

## Troubleshooting

- **Already allowed, but still prompted after an update?** Choose **Open System Settings** in General. If you see **Already granted access?**, expand it and choose **Show in Finder**. Once you have located the app, quit ScreenBridge. In the list of allowed apps, select only its old entry and click **−**. Click **+**, choose the same copy in Applications, allow access and reopen it. Check **Enable ScreenBridge** in General.
- **Missing menu bar icon?** Closing Settings leaves the app running. If you hid its icon, open ScreenBridge from Spotlight. The app doesn’t add itself to your login items.
- **Paused after reconnecting a display?** ScreenBridge resumes when the layout is usable again. If you paused it yourself, turn it back on manually.
- **How do I change languages?** ScreenBridge follows your Mac’s preferred languages. Choose English or Simplified Chinese in **System Settings → General → Language & Region → Applications** and reopen the app.

## Collect a diagnostic log

Debug Mode is off by default in v0.6.0 and later, including ScreenBridge Dev. The **v0.5.0 release** saves a local summary whenever tracking stops. It has no recording controls.

1. Open **Settings → General** and click **Start Recording** under **Debug Mode**.
2. Reproduce the issue. For pointer issues, make sure **Enable ScreenBridge** is on. The menu bar icon shows **REC** while recording. Pausing tracking or closing Settings leaves the recording open.
3. Click **Stop and Save** or choose **Stop Debugging and Save Log** from the menu bar. Finder selects `last-session.json`.

To troubleshoot an update check, start recording **before** clicking **Check for Updates** and wait for the result before saving. Automatic checks and cancellations leave these fields unchanged. The log excludes URLs, proxy settings and raw errors.

- **v0.6.6 and later** — `lastManualUpdateFailure` records the most recent failure of a manual check as a whole. The two source fields, `lastManualGitHubFailure` and `lastManualWebsiteFailure`, cover the last completed manual check. Each appears only if that source failed. For example, if GitHub times out but the website succeeds, the log records the timeout under `lastManualGitHubFailure`.
- **v0.6.5** — `lastManualUpdateFailure` records only the most recent website failure during a manual check, even if GitHub responded.

Quitting normally during a recording also saves it. Each save replaces the previous summary. It includes macOS and app versions, recording times, Accessibility and tracking status, display counts, crossing settings, event counts, timing and errors. ScreenBridge never uploads the log. Review it before sharing it in a [bug report](../CONTRIBUTING.md).

## Uninstall

To keep your settings, calibration and logs, quit from the menu bar. To delete them, use the option for your version.

- **v0.6.1 or later** — At the bottom of **Settings → General**, click **Uninstall ScreenBridge…** (or **Uninstall ScreenBridge Dev…**). Confirm with **Clear Data and Quit**. ScreenBridge clears its data, selects the app in Finder and quits.
- **v0.6.0** — Choose **General → Clear Local Data and Quit…** and confirm.

After the app quits, **move it to the Trash yourself**. To revoke access, go to **System Settings → Privacy & Security → Accessibility** (called **Device Control and Data Access** on some versions of macOS). Select the same app and click **−**.

Clearing data is permanent and discards any recording in progress. It leaves the other edition’s data, your macOS display arrangement and separate backups intact. After a reset, Dev copies available calibration from the release again on its next normal launch.

| Edition | Preferences | Diagnostic log |
| --- | --- | --- |
| ScreenBridge | `~/Library/Preferences/local.screenbridge.app.plist` | `~/Library/Logs/ScreenBridge/last-session.json` |
| ScreenBridge Dev | `~/Library/Preferences/local.screenbridge.app.dev.plist` | `~/Library/Logs/ScreenBridge Dev/last-session.json` |

macOS may keep empty preference files after you clear your data. They contain no settings or calibration data. You can leave them in place.

Clearing the release app’s data also removes the Sparkle update cache in `~/Library/Caches/local.screenbridge.app/org.sparkle-project.Sparkle`. If this folder remains after quitting, you can move it to the Trash when no update is in progress.

**Using v0.5.0?** It has no clear-data button. Quit first. To erase its settings and calibration, run `defaults delete local.screenbridge.app` in Terminal. In Finder, press Shift-Command-G, enter `~/Library/Logs/ScreenBridge/` and move just `last-session.json` to the Trash if present. Then remove the app as above.

## Privacy

Pointer alignment and hot corners work offline. Even in Debug Mode, ScreenBridge doesn’t record keystrokes, pointer paths or screen contents.

ScreenBridge compares versions on your Mac. Requests to the [GitHub Releases API](https://api.github.com/repos/fangbinwei/ScreenBridge/releases/latest) and the website’s [appcast.json](https://screenbridge.nicelittle.app/appcast.json) omit your installed version, display layout, preferences and diagnostics.

In v0.6.6 and later, clicking **Review Update…** lets Sparkle read the signed `appcast.xml` from the GitHub release notes through a temporary address on your Mac (`127.0.0.1`). No service stays running. The website fallback and earlier versions with in-app updates use the website’s signed XML. Sparkle verifies the feed, waits for your confirmation, then downloads the universal ZIP from GitHub Releases and checks its signature before unpacking it.

The website uses [Cloudflare Web Analytics](https://developers.cloudflare.com/web-analytics/) for aggregate page views and referrals. Selecting the app download shows the installation guide and links directly to GitHub Releases. The app doesn’t report installations or launches.

Remove personal information from screenshots and logs before [reporting a problem](../CONTRIBUTING.md).
