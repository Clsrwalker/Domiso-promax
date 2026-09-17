# Domiso Voice Switch v1

## 状态

声部切换功能已完成并打包。开发基线为：

`D:\domiso\Domiso\dist\Domiso_Ensemble_Experimental_v17.exe`

- v17 SHA-256：`7CDA351C226861BC18BC558C10B2149957437E0708FB331411D98587F1B75104`
- v17 未被覆盖，可直接回退。

正式功能包：

`D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v1.exe`

- 文件大小：`1,721,344` 字节
- SHA-256：`5680CC109BE1251037005F493786CD3F76583F247E51B32A4D38258022558A35`
- Product name：`Domiso Voice Switch`
- File description：`Domiso Voice Switch`
- 不带 `Experimental` 命名。

## 使用方法

- UI 播放区左侧的 `Voice FULL F6` 按钮：点击即可在 Full 和目标声部之间切换；按钮文字会显示当前声部。
- 游戏选择框右侧的 `Voice Target (Shift+F6)` 下拉框：可直接选择 Melody A、Harmony B、Bass C 或 Accompaniment B+C。
- `F6`：在完整编曲和当前目标声部之间切换。
- `Shift+F6`：循环选择目标：
  - `MELODY A`
  - `HARMONY B`
  - `BASS C`
  - `ACCOMP B+C`
- 默认目标：`ACCOMP B+C`。
- 目标写入 `setting.ini` 的 `[voiceswitch] target`，下次启动保留。
- 正在播放时，切换在下一个音符或和弦起点生效。
- UI 与快捷键双向同步：使用任一种方式切换，按钮和下拉框都会立即更新。

## 声部定义

- `; Voice A`：主旋律。
- `; Voice B`：中声部/和声。
- `; Voice C`：低音。
- `ACCOMP B+C`：去掉 Voice A，保留和声与低音。
- 未标记音符只在 Full 模式播放。

Domiso 只读取这些已有注释，不修改 TXT，也不使用启发式或 ML 猜声部。

## 已完成实现

1. `resolve` 解析 `Voice A/B/C` 和两文件合奏的 `Ensemble Part A/B` 标记。
2. 每个游戏音符保存 `voiceMask`。
3. 排序、速度缩放、同键合并、暂停恢复和 F12 延迟音符均保留声部。
4. 同键跨声部合并时合并掩码，不改变 v17 Full 模式的时间、按键、时长和合并数量。
5. F6 切换使用待生效状态，在下一个起音前提交。
6. 已按下长音自然释放；被过滤音符不会触发提前松键。
7. F12 只对当前允许声部做人性化。
8. F4 实时合奏期间禁止 F6 谱面声部切换并明确提示。
9. F11 Struggle 与过滤声部互斥，避免无声部身份的合成错误音绕过过滤。
10. MIDI Listen 不参与声部过滤。
11. 没有 Voice 标记或缺少目标声部时明确提示，不自动猜测。
12. 新加载 TXT 时恢复 Full；暂停、恢复和拖动进度保留当前模式。
13. 主界面提供声部切换按钮和目标声部下拉框，使用与快捷键相同的状态机，不另建播放路径。

## 验证结果

### Python 回归

命令：

`python tools\test_domiso_voice_switch.py --repo . --full-scan`

结果：

- v17 Full 优化轨迹保持一致。
- 声部过滤及跨声部同键合并通过。
- 源码字段传递、F6/Shift+F6、F4/F11/F12 契约通过。
- UI 按钮、目标下拉框及其事件处理契约通过。
- 真实 TXT 全量扫描：
  - Voice A：`10,640`
  - Voice B：`10,640`
  - Voice C：`10,639`
  - A/B/C 完整：`10,639`

### AutoHotkey v1 运行时自测

命令：

`ahk_compiler\AutoHotkeyU64.exe DoMiSo.ahk --voice-self-test`

结果：

`PASS: Domiso Voice Switch AHK runtime self-test`

该自测验证：

- Full 与 B+C 过滤。
- A/B/C 标记解析。
- 声部音符计数。
- 排序后的声部保存。
- 相同键 75 ms 内合并。
- A+B 合并后的掩码为 `3`。

测试入口被 Ahk2Exe 的 Ignore 指令排除，不进入正式 EXE。

### 编译与文件检查

- Ahk2Exe 完整包含链编译成功。
- 最终文件头为有效 `MZ` PE。
- 内部产品名和描述均为 `Domiso Voice Switch`。
- v17 SHA-256 复核未变化。
- 开发期间没有 TXT 文件被写入。

## 回退

如在真实游戏测试中发现问题：

1. 关闭 `Domiso_VoiceSwitch_v1.exe`。
2. 重新运行 `Domiso_Ensemble_Experimental_v17.exe`。

声部切换没有改写任何 TXT，因此不需要恢复谱面。

## 真实游戏验证说明

自动测试、AHK 运行时自测、完整编译和文件验证均已完成。真实原神/光遇/异环中的最终听感和实体按键表现仍需要在游戏演奏界面实际播放确认；这不会影响直接回退到 v17。
