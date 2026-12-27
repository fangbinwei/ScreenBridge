# ScreenBridge

**English** · [简体中文](README.zh-CN.md)

**Make two screens feel like one.** ScreenBridge is a Mac menu bar app that keeps your pointer moving straight across displays of different sizes and scales. It also makes hot corners easier to reach along shared edges.

[Download for Mac](https://github.com/fangbinwei/ScreenBridge/releases/latest) · [Try the demo](https://screenbridge.nicelittle.app/en/) · [User guide](docs/guide.md)

![The pointer jumps at the seam by default and moves straight across with ScreenBridge.](docs/assets/crossing.gif)

## Install

Requires **macOS 13 or later** on Apple silicon or Intel.

1. Download the `-universal.zip` file, unzip it, and move `ScreenBridge.app` to Applications.
2. Open the app and grant **Accessibility** access so it can move the pointer.
3. In **General**, make sure **Enable ScreenBridge** is on. Try moving your pointer between displays.

> The app is ad hoc signed and hasn’t been notarized by Apple. If macOS blocks it, [read Apple’s guidance](https://support.apple.com/en-us/102445) and only open a build you trust.

If the pointer still jumps, open **Settings → Displays** and drag the screens to match your desk. Releasing the mouse changes the display arrangement in macOS. Dragging files and windows still works as usual.

## Uninstall

Quit ScreenBridge and move it to the Trash. To delete settings and logs first, choose **General → Clear Local Data and Quit…** where available. [See the steps for v0.5.0 and how to revoke access](docs/guide.md#uninstall).

## Build from source

With Swift 6.2 or later, run these commands from the project root.

```sh
bash scripts/build-app.sh
open dist/ScreenBridge.app
```

[Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md) · [Apache 2.0](LICENSE) · [NOTICE](NOTICE)
