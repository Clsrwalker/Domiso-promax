# Domiso Human Play v3.2

## 目标

把原 F11 `Struggle` 从少量随机停顿/错音扩展为有演奏状态、局部节奏变化和安全临场发挥的
`Human Play`。F11 关闭时保留 v3.1 的原谱播放路径；不修改 TXT/DMS 文件。

## 新增行为

- 连续 4～6 个音使用不同延迟形成不规则卡顿，不再只是整体减速。
- 卡顿后按最小 30 ms 音间隔逐步追回原时间轴。
- 乐句入口呼吸。
- 快速段拖拍与恢复。
- 触键时值缩短/延长。
- 跨度和弦左右手错位。
- 三音以上和弦漏掉中低音后延迟补弹，默认保护最高旋律音。
- 大跳附近错音纠正。
- 乐句入口假启动。
- 从最近休止/乐句节点重弹；找不到节点时才使用旧的按拍数回退。
- 严重失误后约 1～2 拍只保留最高旋律音，再恢复完整织体。
- 安全休止中的 3～9 音自然音阶过门，自动导向下一个原谱旋律音。
- 较短休止中的邻音回转装饰。

## 演奏状态

内部状态为 `steady / confident / nervous / mistake / recovery`，同时维护信心值、上一次行为、
轻度行为冷却、严重行为冷却和临场发挥冷却。同一种临场发挥不会连续触发；紧张、失误和恢复
状态不会继续加花。

## 调度隔离

- 新增独立 `human_play_pending_array`，不复用 F12 的和弦队列。
- F11 调整过的原谱音标记为 `humanOriginal=1`，新增临场音标记为 `humanOriginal=0`。
- 播放中关闭 F11 时取消尚未发生的新增音，但保留已经延迟调度的原谱音，避免漏和弦。
- F8、停止、重新播放、跳转和换谱会清空运行时状态。
- F4 合奏、MIDI Listen、TXT List 和谱面解析未接入 Human Play。
- F11 仍要求 `Voice FULL`；F6 过滤声部与 F11 保持互斥。

## 测试

- AHK Human Play 运行时自测：通过。
- AHK Voice Switch 运行时自测：通过。
- AHK 分游戏 TXT List 运行时自测：通过。
- 不规则音间隔、最小间隔和追回模型：通过。
- 音阶过门安全窗口和原谱落点保护：通过。
- F11 队列、清理、热键、UI 和状态契约：通过。
- v17 Full 播放轨迹与 Voice 过滤回归：通过。
- 全量真实 TXT Voice 扫描：
  - Voice A：10,899
  - Voice B：10,899
  - Voice C：10,898
  - A/B/C 完整：10,898
- 分游戏列表迁移与过滤回归：通过。
- WinError 5 重试、Genshin Ensemble A/B 生成器和 UTF-8 日志回归：通过。
- ZIP 内 EXE 与独立 EXE SHA-256 一致。
- ZIP 不包含 `setting.ini`、`domiso.log`、TXT/DMS、`__pycache__` 或 `.pyc`。

## 交付

独立 EXE：

`D:\domiso\Domiso\dist\Domiso_HumanPlay_v3.2.exe`

- 大小：`1,747,456` 字节
- SHA-256：`119EFAFAEAC8C28E18273A6ABF8D45B7A7E9BB3434C3F2A0D90BF738A74B517B`
- Product name / File description：`Domiso Human Play`

完整 ZIP：

`D:\domiso\Domiso\dist\Domiso_HumanPlay_v3.2_Package.zip`

- 大小：`1,108,502` 字节
- SHA-256：`B56FDCE17ADBB9EF357DD52D1BCDC4E9877E177DEF4CA4800303BBD0473B292E`
- 共 57 个文件。

## 回退

v3.2 没有覆盖 v3.1：

- `D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v3.1.exe`
- `D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v3.1_Package.zip`

关闭 v3.2 后直接运行 v3.1 即可回退；两个版本继续使用兼容的原谱和旧列表配置。
