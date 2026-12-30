# Contributing · 参与贡献

English and Simplified Chinese are both welcome. 欢迎用中文或英文交流。

## Issues · 问题反馈

For pointer jumps, include the macOS and ScreenBridge versions, your main display, scaling, rotation and relative positions. A sketch of the expected and actual paths is often enough. Redact display UUIDs, serial numbers, account names and unrelated windows before sharing logs or screenshots. Report vulnerabilities [privately](SECURITY.md).

反馈指针跳动时，请注明 macOS 和 ScreenBridge 版本、主屏、缩放、旋转方向和屏幕排列。可以画一张示意图，标出预期和实际落点。分享诊断结果或截图前，请遮去显示器 UUID、序列号、账户名和无关窗口。安全问题请[私下报告](SECURITY.md)。

If you can reproduce the problem, you can [collect a diagnostic summary](docs/guide.md#collect-a-diagnostic-log) in current builds. Sharing it is optional. Check the file before attaching it to a public issue.

如果能复现问题，可以在新版中[采集诊断摘要](docs/guide.zh-CN.md#采集诊断日志)。是否分享由你决定，附到公开 Issue 前请先检查内容。

## Changes · 提交改动

Keep each pull request focused. Include steps to reproduce the original behavior and describe how you tested the change. Add a regression test for fixes where possible. For text changes, check both languages against the [localization guide](docs/localization.md).

每个 PR 尽量围绕一个问题，说明复现步骤、改动和验证方法。修复缺陷时尽量补充回归测试。修改文案请遵循[本地化指南](docs/localization.md)，检查中英文效果。

For [display arrangement](docs/display-arrangement.md) tests, build synthetic fixtures. Raw EDID blocks can contain a serial number in multiple fields. After staging changes, run `python3 scripts/check-privacy.py` to check the Git index before committing.

编写[屏幕排列](docs/display-arrangement.md)测试时，请使用合成样本。显示器原始 EDID 可能在多个字段中包含序列号。暂存改动后，提交前请运行 `python3 scripts/check-privacy.py` 检查待提交的文件。

### Local checks · 本地预检

On macOS, select full Xcode and install Homebrew’s `openssl@3`. Run the following command during development, even with uncommitted changes. It checks the Git index for private data, tests the website and release workflows, then runs pointer mapping, app and Sparkle tests. It leaves your pointer and display arrangement alone.

在 Mac 上选用完整的 Xcode，并用 Homebrew 安装 `openssl@3`。开发期间可随时运行下列命令，无需先提交。它会检查 Git 暂存区中的隐私信息，测试官网、发布流程、指针映射、应用和 Sparkle 更新功能，不会移动指针或改变屏幕排列。

```sh
bash scripts/preflight.sh
```

For a release rehearsal, commit your changes and run `bash scripts/preflight.sh --release` from a clean checkout. A temporary clone runs the same checks, builds both universal apps, tests installation and rollback in isolation, and exercises packaging and signing with disposable credentials. The clone is removed on exit. Neither mode replaces your installed app, creates tags or publishes anything.

发布前，提交改动后在干净的工作区运行 `bash scripts/preflight.sh --release`。临时副本会运行上述检查，构建正式版和开发版的通用安装包，在隔离目录测试安装和回滚，并用一次性凭据演练打包和签名。脚本退出后自动清理临时副本。两种模式都不会替换已安装的应用、创建标签或发布内容。

Use in-memory `AppPreferences()` and a temporary folder for `DiagnosticLog` in tests. Leave installed settings and logs untouched.

测试使用内存中的 `AppPreferences()`，为 `DiagnosticLog` 指定临时目录，避免读写已安装应用的设置和日志。

For website changes, run `python3 scripts/render-site.py` and try both keyboard and pointer input on `dist/preview/index.html` and `dist/preview/zh-Hans/index.html`. The optional [live checks](Tests/LiveChecks/README.md) move the real pointer and can trigger hot corners. Use a dedicated test setup.

修改官网后，运行 `python3 scripts/render-site.py`，在上面的两个预览页面检查键盘及鼠标交互。可选的[实机测试](Tests/LiveChecks/README.md)会移动真实指针，还可能触发角落操作，请先阅读说明并选择合适的测试环境。

## Local builds · 本地构建

### Update timing · 更新检查时机

The local `UpdatePolicy` target contains only [UpdateSchedule](Sources/UpdatePolicy/UpdateSchedule.swift). Its source is lines 1–24 of AppleComponents’ `Sources/UpdatePolicy/UpdatePolicy.swift`, including the final LF. When syncing, review both the upstream file and the extracted bytes. CI, preflight and Swift tests all run the same local snapshot check. ScreenBridge owns the timer, update feed and installation decisions.

本仓的 `UpdatePolicy` 目标只包含 [UpdateSchedule](Sources/UpdatePolicy/UpdateSchedule.swift)。源码取自 AppleComponents 的 `Sources/UpdatePolicy/UpdatePolicy.swift` 第 1–24 行，保留末尾换行。同步时请复核原文件和截取内容。CI、预检和 Swift 测试使用同一份本地校验脚本。定时器、更新源和安装决策仍由 ScreenBridge 管理。

- Upstream SHA-256 · 原文件 `e9852fb2ae9efaca0a6aa2395a3e8711487b38557f5d3c535c116487c6f9c041`
- [Snapshot SHA-256 · 快照校验值](scripts/check-schedule.sh)

### Test alongside a release · 切换开发版

Double-click [dev.command](scripts/dev.command) in Finder or run `./scripts/dev.command`. It builds and signs `dist/ScreenBridge Dev.app` before quitting the copy in Applications. Quit Dev from its menu to restore the previously running release. Closing Settings leaves Dev running. For a build without switching, use `bash scripts/build-app.sh --dev`.

在访达中双击 [dev.command](scripts/dev.command)，或运行 `./scripts/dev.command`。脚本先构建并签名 `dist/ScreenBridge Dev.app`，再退出「应用程序」中正在运行的正式版。从菜单栏退出 Dev 后，脚本会重新打开原来的正式版。只关设置窗口会继续运行 Dev。只编译、不切换时用 `bash scripts/build-app.sh --dev`。

Dev starts paused with its own Accessibility permission, preferences and logs. Its first normal launch copies display calibration once. Update checks are disabled. **Both versions share the physical macOS display arrangement.** To practice without moving displays, use `./scripts/dev.command --dry-arrange`.

Dev 首次启动时处于暂停状态，单独申请辅助功能权限，使用独立的偏好设置和日志，不检查更新。首次正常启动时会复制一次屏幕校准。**两个版本共用 macOS 的显示器排列。** 如果只想试拖、不改变系统排列，请用 `./scripts/dev.command --dry-arrange`。

### Build options · 构建选项

With full Xcode selected, `bash scripts/build-app.sh` builds for Apple silicon and Intel. With just the Command Line Tools, it builds for your Mac. Use `--native` for your architecture or `--universal` to require both. The script uses the local ScreenBridge Local Signing identity if available and falls back to ad hoc signing. Set `SCREENBRIDGE_SIGN_IDENTITY` to select a different identity.

选用完整 Xcode 后，`bash scripts/build-app.sh` 默认构建兼容 Apple 芯片和 Intel 的通用版本。仅安装命令行工具时，默认构建本机版本。可用 `--native` 指定本机架构，或用 `--universal` 要求同时构建两种架构。脚本优先使用本地的 ScreenBridge Local Signing 签名证书，找不到时使用临时签名。可通过 `SCREENBRIDGE_SIGN_IDENTITY` 指定其他证书。

To inspect the layout without switching apps, run `/Applications/ScreenBridge.app/Contents/MacOS/ScreenBridge --diagnose`. In builds after 0.5.0, check **Running app mouse tracking** for the exact copy you launched. An inactive tap can also mean the user paused the app. The command’s own Accessibility result can differ from the menu bar app’s. Redact display identifiers before sharing output.

运行 `/Applications/ScreenBridge.app/Contents/MacOS/ScreenBridge --diagnose` 可只读查看屏幕排列。0.5.0 之后的构建中，查看 **Running app mouse tracking** 可确认这个路径下的应用是否正在监听鼠标。手动暂停也会显示未监听。命令行自身的辅助功能权限可能与菜单栏应用不同。分享结果前请遮住显示器标识。

[User guide](docs/guide.md) · [使用指南](docs/guide.zh-CN.md) · [Release guide · 发布指南](docs/releasing.md)
