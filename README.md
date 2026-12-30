# ScreenBridge

**English** · [简体中文](README.zh-CN.md)

**Make two screens feel like one.** ScreenBridge is a Mac menu bar app that keeps your pointer moving straight across displays of different sizes and scales. It also makes hot corners easier to reach along shared edges.

[Download for Mac](https://github.com/fangbinwei/ScreenBridge/releases/latest) · [Try the demo](https://screenbridge.nicelittle.app/en/) · [User guide](docs/guide.md)

![The pointer jumps at the seam by default and moves straight across with ScreenBridge.](docs/assets/crossing.gif)

## Install

Requires **macOS 13 or later** on Apple silicon or Intel.

1. Download the Mac app from the release page. On older releases, choose the file ending in `-universal.zip`. Unzip it and move `ScreenBridge.app` to Applications.
2. Open ScreenBridge. In **General**, choose **Open System Settings…** and allow ScreenBridge to control the pointer.
3. In **General**, make sure **Enable ScreenBridge** is on. Try moving your pointer between displays.

> Starting with v0.6.2, ScreenBridge releases use a dedicated, self-signed certificate. Apple hasn’t notarized the app. If macOS blocks it on first launch, [read Apple’s guidance](https://support.apple.com/en-us/102445) and only open a build you trust.

If the pointer still jumps, open **Settings → Displays**. Drag an orange display to match your desk, or click it to [fine-tune its position](docs/guide.md#fine-adjustments). Releasing the mouse changes the display arrangement in macOS. Dragging files and windows still works as usual.

## Update or uninstall

- **Updating?** [Review and confirm updates in General](docs/guide.md#updates) in v0.6.0 or later. Starting with v0.6.6, ScreenBridge checks GitHub first and falls back to the website.
- **Uninstalling?** See [how to keep or clear your data](docs/guide.md#uninstall) before moving the app to the Trash.

## Build from source

With Swift 6.2 or later, run these commands from the project root. Swift Package Manager downloads Sparkle on the first build.

```sh
bash scripts/build-app.sh
open dist/ScreenBridge.app
```

[Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md) · [Apache 2.0](LICENSE) · [NOTICE](NOTICE)
