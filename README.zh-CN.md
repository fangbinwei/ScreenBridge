# ScreenBridge

[English](README.md) · **简体中文**

**两块屏幕，就像一块。** ScreenBridge 是一款 Mac 菜单栏工具。即使两块屏幕的尺寸和缩放比例不同，鼠标也能顺着原来的方向滑过去，被邻屏挡住的触发角也能照常用。

[下载 Mac 版](https://github.com/fangbinwei/ScreenBridge/releases/latest) · [在线体验](https://screenbridge.nicelittle.app/zh-Hans/) · [使用指南](docs/guide.zh-CN.md)

![系统默认情况下，指针在屏缝处向下跳。开启 ScreenBridge 后，指针沿直线移动。](docs/assets/crossing.gif)

## 安装

需要 **macOS 13 或更高版本**，支持 Apple 芯片和 Intel Mac。

1. 下载 Mac 版安装包，解压后把 `ScreenBridge.app` 拖到「应用程序」。旧版发布页请选择以 `-universal.zip` 结尾的文件。
2. 打开 ScreenBridge，在「通用」里点「打开系统设置…」，允许 ScreenBridge 控制指针。
3. 确认「通用」里的「启用 ScreenBridge」已打开，试着把鼠标滑到另一块屏幕。

> 从 v0.6.2 起，正式版使用固定的自签名证书，未经 Apple 公证。如果 macOS 阻止首次打开，请先阅读 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)，确认来源可信后再使用。

如果指针还会跳，打开「设置 → 跨屏」，把图里的橙色屏幕拖到和桌上一样的位置，或点按它来[微调位置](docs/guide.zh-CN.md#精细调整)。松手会更改 macOS 的显示器排列。拖动文件和窗口时，仍由 macOS 处理跨屏。

## 更新与卸载

- **更新**　v0.6.0 及以上版本可在[「通用」中查看并确认更新](docs/guide.zh-CN.md#更新)。从 v0.6.5 起，手动检查失败时还可从 GitHub 查询新版本。
- **卸载**　先[选择保留或清除数据](docs/guide.zh-CN.md#卸载)，退出后再把应用拖到废纸篓。

## 从源码构建

需要 Swift 6.2 或更高版本。在项目根目录运行以下命令。首次构建时，Swift Package Manager 会下载 Sparkle。

```sh
bash scripts/build-app.sh
open dist/ScreenBridge.app
```

[参与贡献](CONTRIBUTING.md) · [更新记录](CHANGELOG.md) · [报告安全问题](SECURITY.md) · [Apache 2.0](LICENSE) · [NOTICE](NOTICE)
