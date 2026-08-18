# Domiso Human Play v3.2.1

## 修复内容

v3.2 主窗口启动时已经使用 `-AlwaysOnTop`，但从托盘菜单执行 `Show Domiso` 时，
`main_show()` 会再次硬编码执行 `WinSet, AlwaysOnTop, On`，导致窗口之后一直压在普通窗口上方。

v3.2.1：

- 新增统一的 `main_keep_non_topmost()`。
- 主窗口隐藏前明确关闭置顶。
- 从 TXT List 恢复主窗口时明确关闭置顶。
- 从托盘执行 `Show Domiso` 时明确关闭置顶。
- 删除 `txt_list_restore_main()` 中允许恢复置顶的参数，避免未来调用时再次误开。
- MIDI to TXT 是独立工具窗口，原本的置顶行为保持不变。
- F4、F6、F11、F12、播放、TXT List 和 Human Play 调度逻辑均未修改。

## 验证

- 主窗口启动与恢复均不包含 `WS_EX_TOPMOST` 契约：通过。
- 托盘 `Show Domiso` 不再开启 `AlwaysOnTop`：通过。
- AHK Human Play 运行时自测：通过。
- AHK Voice Switch 运行时自测：通过。
- AHK 分游戏 TXT List 运行时自测：通过。
- Human Play 卡顿、音阶过门、队列与清理回归：通过。
- 分游戏 TXT List UI/迁移回归：通过。
- ZIP 内 EXE 与独立 EXE SHA-256 一致。
- ZIP 不包含设置、日志、TXT/DMS 或 Python 缓存。

## 交付

独立 EXE：

`D:\domiso\Domiso\dist\Domiso_HumanPlay_v3.2.1.exe`

- 大小：`1,747,456` 字节
- SHA-256：`ABFDCD6C26C494658D478E7EBE3593222DDEE2411ABF00B2266C9E796390BC1C`

完整 ZIP：

`D:\domiso\Domiso\dist\Domiso_HumanPlay_v3.2.1_Package.zip`

- 大小：`1,108,483` 字节
- SHA-256：`D78944E1ACB5FE4DA0F36EB39D87D2099443E2241614E73767E81A024179CA3D`
- 共 57 个文件。

## 回退

v3.2.1 没有覆盖 v3.2 或 v3.1。关闭当前程序后，可直接运行：

- `Domiso_HumanPlay_v3.2.exe`
- `Domiso_VoiceSwitch_v3.1.exe`
