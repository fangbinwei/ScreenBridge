# Contributing · 参与贡献

English and Simplified Chinese are both welcome. 欢迎用中文或英文交流。

## Issues · 问题反馈

For pointer jumps, include the macOS and ScreenBridge versions, your main display, scaling, rotation and relative positions. A sketch of the expected and actual paths is often enough. Redact display UUIDs, serial numbers, account names and unrelated windows before sharing logs or screenshots. Report vulnerabilities [privately](SECURITY.md).

反馈指针跳动时，请注明 macOS 和 ScreenBridge 版本、主屏、缩放、旋转方向和屏幕排列。可以画一张示意图，标出预期和实际落点。分享诊断结果或截图前，请遮去显示器 UUID、序列号、账户名和无关窗口。安全问题请[私下报告](SECURITY.md)。

## Changes · 提交改动

Keep each pull request focused. Include steps to reproduce the original behavior and describe how you tested the change. Add a regression test for fixes where possible. For text changes, check both languages against the [localization guide](docs/localization.md).

每个 PR 尽量围绕一个问题，说明复现步骤、改动和验证方法。修复缺陷时尽量补充回归测试。修改文案请遵循[本地化指南](docs/localization.md)，检查中英文效果。

For [display arrangement](docs/display-arrangement.md) tests, build synthetic fixtures. Raw EDID blocks can contain a serial number in multiple fields. After staging changes, run `python3 scripts/check-privacy.py` to check the Git index before committing.

编写[屏幕排列](docs/display-arrangement.md)测试时，请使用合成样本。显示器原始 EDID 可能在多个字段中包含序列号。暂存改动后，提交前请运行 `python3 scripts/check-privacy.py` 检查待提交的文件。

Select full Xcode for XCTest. These macOS checks leave the real pointer and display arrangement alone. 运行 XCTest 需要完整的 Xcode。以下检查不会移动桌面指针或修改系统排列。

```sh
swift run MappingChecks
swift test
python3 scripts/check-crossing.py
python3 scripts/test-site.py
```

For website changes, run `python3 scripts/render-site.py` and try both keyboard and pointer input on `dist/preview/index.html` and `dist/preview/zh-Hans/index.html`. The optional [live checks](Tests/LiveChecks/README.md) move the real pointer and can trigger hot corners. Use a dedicated test setup.

修改官网后，运行 `python3 scripts/render-site.py`，在上面的两个预览页面检查键盘及鼠标交互。可选的[实机测试](Tests/LiveChecks/README.md)会移动真实指针，还可能触发角落操作，请先阅读说明并选择合适的测试环境。
