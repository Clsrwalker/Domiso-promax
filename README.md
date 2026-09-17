# Domiso 4.6.6

Windows 桌面音乐播放器，支持原神、光遇和异环，提供 MIDI / TXT / DMS 播放、游戏内透明状态 UI、F4 听音跟弹和现场旋律记忆。

## 在另一台电脑使用

从 [GitHub Releases 下载完整运行包](https://github.com/Clsrwalker/Domiso-promax/releases/tag/v4.6.6)中的 **Domiso_v4.6.6_windows_x64.zip**，完整解压后运行 `Domiso_LiveEnsemble_v4.6.6.exe`。保留同目录的 `ui_runtime`、`midi_runtime`、`web` 等文件夹。

GitHub 自动提供的 **Source code (zip / tar.gz)** 是源码，不是完整运行包。只克隆仓库也不会得到编译好的运行组件。

- 运行包已包含 Domiso 界面组件、MIDI 引擎、F4 推理组件及模型，无需另装 Python 或 AutoHotkey。
- 现代界面依赖系统安装的 Microsoft Edge WebView2 Runtime 和 .NET Framework 4.8；缺少时需安装这些系统组件。
- 运行包不含个人曲库、日志、设置、校准档或现场旋律记忆。换电脑后选择实际乐器，并在该电脑重新校准。
- 升级前退出旧版。需要保留设置时可自行复制旧版 `setting.ini`；其中曲库路径须在新电脑上仍然有效。

详细使用说明见 [中文说明](Domiso/README_cn.md) / [English documentation](Domiso/README.md)。

## 最新源码

当前 4.6.6 源码位于 `agent/domiso-v4-live-ensemble` 分支，`main` 尚未同步：

```sh
git clone --branch agent/domiso-v4-live-ensemble https://github.com/Clsrwalker/Domiso-promax.git
```

开发者需自行构建运行组件；入口脚本为 `tools/domiso_web_host/build_domiso_web_host.ps1`、`tools/build_domiso_midi_engine.ps1`、`tools/build_follower_host.ps1` 和 `tools/build_domiso_live_ensemble.ps1`。

F4 首次听到的陌生旋律仍实时跟弹；匹配已听过的片段、测得可靠自身出声延迟后才尝试下一音同步。突然改编或停奏可能造成一个已安排的预测音，实际游戏中的识别与同步效果仍需实测。
