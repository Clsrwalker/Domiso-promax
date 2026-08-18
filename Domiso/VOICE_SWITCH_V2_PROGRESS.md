# Domiso Voice Switch v2

## 交付文件

独立 EXE：

`D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v2.exe`

- 文件大小：`1,721,344` 字节
- SHA-256：`9ECD906B31F9E0D27F88A2A9F8F1BEAFF2708E467ADB40C6ABAFD4C68C6A0ED0`
- Product name：`Domiso Voice Switch`

完整包：

`D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v2_Package.zip`

- 文件大小：`1,102,393` 字节
- SHA-256：`0C433410A14E6ADDFBCDE420CA5882C7F5F891487573CB062A5D347124BFF89E`
- 包含 EXE、`tools` 和中英文 README。
- 不包含个人 `setting.ini`、Python 缓存或 TXT 曲谱。

## Genshin 新增生成内容

- 正式 `dist\tools` 已加入 `literal_melodylock_ensemble`。
- 一次运行会生成两份时间同步的 TXT：
  - Part A：`Melody Lead`
  - Part B：`Harmony And Bass`
- Genshin 生成项由 `11` 项增加到 `12` 项；全部目标合计 `31` 项。

## WinError 5 修复

原实现使用固定的 `progress.json.tmp`，随后立即替换正在被 Domiso UI 轮询读取的
`progress.json`。Windows 文件共享时序发生碰撞时，`os.replace` 会抛出
`PermissionError: [WinError 5]`，而未捕获异常会终止整批 TXT 生成。

v2 改为：

1. 每次状态写入使用包含进程 ID 和单调时钟值的唯一临时文件。
2. Windows `5/32/33` 文件占用错误自动指数退避重试，默认最多 `12` 次。
3. 临时状态文件最终仍无法更新时清理临时文件、写入警告并继续生成。
4. 状态文件故障不再改变脚本生成结果或终止后续转换。
5. 启动 Python 时使用 `-X utf8`，中文曲名和错误日志保持 UTF-8。

## 验证

- 模拟前三次替换均被锁定，第四次成功：通过。
- 使用真实 Windows 文件句柄禁止删除共享，释放后自动重试成功：通过。
- 模拟永久锁定，状态写入返回失败但调用流程不中断，且无残留 `.tmp`：通过。
- 从正式 `dist\tools` 使用测试 MIDI 生成 Ensemble A/B：
  - A 文件：`1`
  - B 文件：`1`
  - A/B 分区标记：通过
  - A 可演奏率：`48/48 (100%)`
  - B 可演奏率：`66/66 (100%)`
  - progress / manifest：`done`
- AutoHotkey 运行时声部自测：通过。
- v17 Full 轨迹、声部掩码、UI/快捷键契约和真实 TXT 全量扫描：通过。
- ZIP 解压验证：Genshin `12` 项、包含 Ensemble A/B、EXE 哈希一致。
- 开发测试使用隔离目录，没有主动写入 `D:\domiso\txt`。最终检查时检测到用户侧另一个转换任务正在生成“月半小夜曲”输出，其中包含新的 Ensemble A/B；这些用户文件均被保留且未做清理或修改。

## 回退

v2 使用新文件名，没有覆盖旧包：

- v1 SHA-256：`5680CC109BE1251037005F493786CD3F76583F247E51B32A4D38258022558A35`
- v17 SHA-256：`7CDA351C226861BC18BC558C10B2149957437E0708FB331411D98587F1B75104`

需要回退时，关闭 v2，然后重新启动 v1 或 v17。
