# DimBar

**A native macOS menu bar utility to temporarily dim the built-in display and restore its previous brightness on keyboard or mouse activity.** Designed for Intel Macs running macOS 15; supports adjustable target brightness, optional low-power mode and launch at login. No always-running polling timer.

[中文使用说明](#使用) · [Build from source](#构建)

```bash
make
open build/DimBar.app
```

Requires Xcode or Command Line Tools. Grant Input Monitoring permission for activity-based restore. Uses a private macOS brightness API, so compatibility with future macOS versions and Apple Silicon is not guaranteed.

适用于 macOS 15 和 Intel x86_64 的原生菜单栏工具。

## 使用

1. 打开 `build/DimBar.app`。菜单栏会出现一个太阳图标。
2. 左键点击太阳图标。首次使用时，在「系统设置 → 隐私与安全性 → 输入监控」中允许 DimBar，然后退出并重新打开应用。
3. 再次点击图标，内置屏幕会使用目标亮度，默认是 0%。前 3 秒的键鼠活动会被忽略。3 秒后的第一次鼠标移动、点击、滚动或键盘操作会恢复原亮度。右键菜单也可以立即恢复。
4. 右键点击图标，在「设置」里可以拖动滑块、直接输入 0–100% 或用上下箭头按 0.1 个百分点微调目标亮度。设置将在下次点击图标时生效。屏幕实际可显示的级数取决于硬件。
5. 在「设置」勾选「登录时启动 DimBar」即可设置自启。如果 macOS 要求批准，请点击旁边的「在系统设置中批准…」。
6. 如需联动，在「设置」勾选「同时开启系统低电量模式」。首次开启会弹出管理员授权。恢复时会分别还原本机可用的供电配置。

屏幕调到最低亮度时可能全黑。若正在使用系统的安全输入功能，可用鼠标触发恢复。亮度控制支持 Mac 内置屏幕。

## 构建

安装 Xcode 或 Command Line Tools 后，在项目目录运行 `make`。产物会写到 `build/DimBar.app` 并进行本地临时签名。重新构建或移动应用后，若 macOS 撤销了输入监控权限，请重新授权。

## 系统行为

- 应用使用 Objective-C 和 AppKit。空闲时没有计时器或轮询。只读键鼠监听随每次调暗创建，恢复时移除。设置窗口在临时进程中打开，关闭窗口时该进程退出。
- 亮度通过系统的 DisplayServices 接口直接读写，接口是 macOS 私有 API。系统更新后需要复查兼容性。
- 只有开启联动时才调用系统的 `pmset`。授权只为当前用户放行指定的 `pmset` 电源模式命令。可在 DimBar 设置中撤销权限。撤销前应先恢复当前调暗状态。
- 正常退出、系统睡眠或切换用户时，DimBar 会尝试恢复。若进程被强制结束，重开 DimBar 会使用本地保存的记录重试恢复。
