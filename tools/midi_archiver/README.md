# MIDI 自动归档

双击项目根目录的 `MIDI自动归档.vbs`，勾选“开启自动归档 MIDI”。默认关闭，不设置开机启动。

- 监听 Windows 实际下载目录的顶层，仅处理 `.mid` / `.midi`。
- 文件事件触发检查；开启时也检查已经下载的 MIDI。空闲时不反复扫描目录。
- 文件大小和修改时间保持稳定至少 3 秒、没有写入占用且具有 MIDI 文件头后，移动到项目的 `txt\00_MIDI`。
- 下载目录与曲库可在不同磁盘。同名自动加编号，保留原文件。
- 关闭开关停止监听和待处理任务；再次打开会重新检查下载目录。
- 点窗口右上角关闭按钮收起到托盘；使用窗口或托盘的“退出”彻底关闭。
- 日志：`%LOCALAPPDATA%\LyrioMidiArchiver\archive.log`，超过 1 MB 时保留一份轮换日志。

需要 Windows PowerShell 5.1 和 Windows 自带的 .NET / WinForms。后台脚本仍占用一个 PowerShell 进程；事件监听减少空闲时的 CPU 和磁盘访问，不代表零内存占用。

测试（使用临时目录，不移动真实下载）：

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File tools\midi_archiver\Start-MidiArchiver.ps1 -SelfTest
```
