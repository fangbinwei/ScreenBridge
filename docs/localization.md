# ScreenBridge localization · 本地化指南

English and Simplified Chinese share product behavior and macOS terminology. Write the website for someone trying the demo, the README for someone setting up their desk, and the app for someone making a decision.

官网让人看懂体验，README 解释如何使用，应用描述眼前的操作。中英文以各自的习惯表达，同步更新涉及的界面、文档和网站。

## Terminology · 术语

| 简体中文 | English | Context |
| --- | --- | --- |
| 两块屏幕，就像一块。 | Make two screens feel like one. | Homepage |
| 通用 / 跨屏 / 触发角 | General / Displays / Hot Corners | Settings tabs |
| 跨屏位置校正 | Align the pointer across displays | Toggle |
| 在屏幕上显示对齐线 | Show alignment guides | Toggle |
| 看校准演示 | Watch Calibration Demo | First visit to Displays |
| 如何校准… | How to Calibrate… | Help |
| 撤销上一步 | Undo Last Change | One adjustment |
| 恢复到本次打开设置时的排列 | Restore the layout you had when you opened Settings | Confirm before restoring the arrangement and calibration |
| 暂停 / 启用 | Pause / Enable ScreenBridge | Menu |
| 调度中心 / 系统设置 / 辅助功能 | Mission Control / System Settings / Accessibility | macOS |
| 指针 / 鼠标 | pointer / mouse | On-screen arrow / physical device |
| 显示器 / 屏幕 | display / screen | Configuration / everyday descriptions |

## Editing · 维护

- App — edit both `Sources/ScreenBridge/Resources/{en,zh-Hans}.lproj/Localizable.strings` tables. Use `tr` with semantic keys, complete phrases and numbered string placeholders such as `%1$@`. Format numbers using the user’s locale before substitution. Keep settings, action codes and display IDs language independent.
- Website — use `site/template.html` with `site/en.json` and `site/zh-Hans.json`. Use `{{key}}` for HTML and `{{js:key}}` for a JavaScript string literal. Keep the markup tokens in headings and both placeholders in the build instructions. Use `python3 scripts/render-site.py` for an offline preview, or `bash scripts/build-site.sh` after committing and building the universal app from that exact commit. Local pages have relative links and request no indexing. Pass `--base-url "$PUBLIC_SITE_URL"` with the final HTTPS root for absolute canonical and reciprocal language links. Neither command publishes a site.
- README — update [English](../README.md) and [简体中文](../README.zh-CN.md) together. Keep [history](../CHANGELOG.md) separate.
- Review — read each language on its own, then compare meaning against the actual controls. Check what happens on release, after closing Settings and during a file drag. Try a long display name, positive and negative offsets, zero and a comma decimal separator. Verify both downloadable archives and a clean launch outside the build folder.

## Verification · 验证

```sh
swift run MappingChecks
swift test
python3 scripts/check-crossing.py
python3 scripts/render-site.py
bash scripts/build-app.sh
for lang in en zh-Hans zh-Hans-SG fr; do
  dist/ScreenBridge.app/Contents/MacOS/ScreenBridge --diagnose -AppleLanguages "($lang)"
done
```

The diagnostic field names stay stable for scripts. Check the localized hot corner summary for language selection. French alone should fall back to English. The app uses the signed bundle’s resources, SwiftPM uses its generated resource bundle. The live-check script without arguments does not move the pointer.

人工复核时，先单独读目标语言，再对照真实操作。重点检查三屏长名称、旁白、权限撤销、镜像与环形排列、自动暂停以及恢复提示。关窗后重新打开，两个历史按钮应置灰。网页用键盘、鼠标和触屏各试一次，并确认两种语言的下载链接指向同一份文件。
