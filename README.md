# Lyrio 1.0.0

Lyrio 是面向原神、光遇和异环的 Windows 桌面演奏应用：MIDI / TXT / DMS 播放、透明游戏状态 UI、F4 听音跟弹与现场旋律记忆。

## 下载完整运行包

[下载 Lyrio 1.0.0](https://github.com/Clsrwalker/Domiso-promax/releases/tag/v1.0.0) 中的 **Lyrio_v1.0.0_windows_x64.zip**。完整解压后运行 `Lyrio_v1.0.0.exe`，保留 `ui_runtime`、`midi_runtime`、`web` 等目录。

GitHub 的 Source code ZIP 仅为源码，不是运行包。完整运行包包含界面组件、MIDI 引擎、F4 推理组件及模型，无需另装 Python 或 AutoHotkey；现代界面需要系统安装 WebView2 Runtime 和 .NET Framework 4.8。

## 最新源码

新的产品分支为 **lyrio-1.0.0**：

```sh
git clone --branch lyrio-1.0.0 https://github.com/Clsrwalker/Domiso-promax.git
```

源码目录为 `Lyrio/`，入口为 `Lyrio/Lyrio.ahk`。

构建入口：

- `tools/lyrio_web_host/build_lyrio_web_host.ps1`
- `tools/build_lyrio_midi_engine.ps1`
- `tools/build_follower_host.ps1 -Version 1.0.0`
- `tools/build_lyrio_live_ensemble.ps1 -Version 1.0.0 -IncludeZip`

## 升级与兼容

Lyrio 1.0.0 延续原 Domiso 最新功能，从新的名称、图标、源码分支和版本号开始。旧版分支与发布包保留作为历史记录，GitHub 仓库地址保持不变。

退出旧版后可迁移 `setting.ini`；个人曲库路径仍需有效。新用户数据目录为 `%LOCALAPPDATA%\Lyrio`。首次启用现场旋律记忆时，如果新库不存在，会通过 SQLite 一致性快照读取旧版 `%LOCALAPPDATA%\Domiso\F4\heard-melodies.sqlite3`，保留旧库且不覆盖已有新库。旧校准档仍可按配置中的原路径读取；以后新校准保存在新目录。

运行包不含个人曲库、配置、校准录音和学习数据。换电脑后应选择实际乐器并重新校准。

F4 匹配已听过的片段且测得可靠出声延迟后才尝试下一音同步。突然改编或停奏可能多出一个已安排的预测音，实机效果仍需测试。

[中文功能说明](Lyrio/README_cn.md) · [English documentation](Lyrio/README.md)

## MIDI 自动归档

双击 `MIDI自动归档.vbs` 打开带开关的小窗口。监听下载目录，将完成的 MIDI 移入 `txt/00_MIDI`，同名自动编号。默认关闭，不设置开机启动。
