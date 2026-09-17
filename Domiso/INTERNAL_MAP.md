# Domiso 内部地图

这份地图帮助项目所有者从功能理解内部实现。范围是 `D:\domiso\Domiso`，以及它直接调用的 `tools` 源码；不包含独立的 domiso-web、Orchestra、macOS 产品。

记录日期：2026-09-16。依据当前工作目录中的源码（包括已有未提交修改），不是某个发布包的验证报告。完成了入口、核心调用链和状态边界的静态检查，没有启动游戏、收音、发送按键或执行测试。以下流程表示代码设计，不是实时运行记录。

## 1. 先记住这张图

```mermaid
flowchart TD
    User[你的操作：界面或快捷键]
    UI[桌面界面：HTML / JS]
    Host[WebView2 宿主：独立进程]
    AHK[AHK 主程序：状态与播放控制]
    MIDI[MIDI 准备器：独立进程]
    F4[F4 听音识别器：独立进程]
    Game[目标游戏：接收键盘输入]
    Listen[本地 MIDI 试听]
    HUD[游戏内透明状态层]
    User --> UI --> Host
    User -->|F4 / F9 等热键| AHK
    Host -->|commands 文件| AHK
    AHK -->|state.json| Host
    Host -->|状态消息| UI
    AHK -->|源文件、游戏、编排方案| MIDI
    MIDI -->|音符事件文件| AHK
    Game -->|系统输出音频| F4
    F4 -->|本机 UDP 音符与诊断消息| AHK
    AHK -->|控制与发键通知| F4
    AHK -->|按键| Game
    AHK --> Listen
    AHK --> HUD
```

**AHK 主程序是控制中心。** HTML 页面负责交互和展示；MIDI 准备器负责读 MIDI、应用方案；F4 组件负责音频识别。最终游戏按键由 AHK 发出。HUD 是另一套原生透明窗口。

证据：`DoMiSo.ahk:276–325` 引入各模块；`WebUI.ahk:20` 启动界面宿主；`MidiDirect.ahk:238` 启动准备任务；`EnsembleModel.ahk:419` 建立本机 UDP；`Ensemble.ahk:1668` 发出跟弹按键；`GameHud.ahk:1` 描述独立透明窗口。

## 2. 从功能找到负责的代码

| 你看到的功能 | 主要文件 | 它负责什么 |
|---|---|---|
| 启动、热键、播放、暂停、停止 | `DoMiSo.ahk` | 初始化和主要播放流程；很多共享状态也在这里 |
| 现代桌面界面 | `web/index.html`、`web/app.js`、`web/app.css` | 页面、交互、状态显示 |
| 界面与主程序通信 | `WebUI.ahk`、`WebState.ahk` | 接收操作、调用已有逻辑、导出状态快照 |
| 运行现代界面的窗口 | `../tools/domiso_web_host/Program.cs` | WebView2 宿主源码；构建产物放在 `ui_runtime` |
| 原生界面与曲库 | `Gui.ahk`、`DesktopUI.ahk`、`DoMiSo.ahk` | 原生控件、搜索分页、队列、文件载入、曲库保存 |
| 游戏选择与键位 | `GameProfiles.ahk`、`DoMiSo.ahk` | 目标游戏、窗口与音高到按键的映射 |
| TXT / DMS 载入 | `DoMiSo.ahk`、`Encrypt.ahk` | 读取、解密、解析成播放数据 |
| MIDI 直接播放 | `MidiDirect.ahk`、`../tools/domiso_midi_prepare.py` | 异步准备音符事件、缓存、取消、应用到播放器 |
| MIDI 转 TXT 导出 | `MidiConvert.ahk`、`../tools/domiso_generate_select.py` | 显式执行转谱任务；与直接播放分开 |
| 本地试听 | `DoMiSo.ahk`、`lib/Music.ahk` | 通过 MIDI 音乐对象播放，不等同于游戏发键 |
| 静音 / 分声部 | `DoMiSo.ahk` | 输出门控、声部选择；热键 F5 / F6 |
| 真人演奏 | `HumanPerformance.ahk`、`HumanPlayback.ahk`、`DoMiSo.ahk` | 演奏状态、错误与补救行为、播放循环接入 |
| F4 听音跟弹 | `Ensemble.ahk`、`EnsembleModel.ahk`、`../tools/follower_ml` | 启停、收音识别通信、候选处理、跟弹输出 |
| 跟随 / 谱面 / 音色相关支持 | `EnsembleFollow.ahk`、`EnsembleFollower.ahk`、`EnsembleScore.ahk`、`EnsembleLive.ahk`、`EnsembleTimbre*.ahk` | F4 相关算法和数据结构；被包含不代表普通 F4 必然启用全部能力 |
| F4 自身声音校准 | `F4Calibration.ahk`、`../tools/follower_ml/calibration_job.py` | 校准任务、配置、诊断、辅助进程管理 |
| F4 现场旋律记忆 | `F4Memory.ahk`、`../tools/follower_ml/heard_melody.py`、`predictive_memory.py` | 长期音符记忆、匹配与预测同步相关逻辑 |
| 游戏内状态提示 | `GameHud.ahk` | 绘制进度和提示，不是游戏内部插件 |

入口依据：`DoMiSo.ahk` 的 `#Include`；`Gui.ahk:3` 引入 `DesktopUI.ahk`；`WebUI.ahk:2` 引入 `WebState.ahk`；热键集中在 `DoMiSo.ahk:5283` 附近。

## 3. 三条最重要的运行路线

### A. 打开 MIDI，再按 F9

```mermaid
flowchart LR
    A[选择 MIDI] --> B[MidiDirect 读取游戏与方案]
    B --> C{缓存有效?}
    C -->|否| D[准备器读取 MIDI 并应用方案]
    D --> E[音符事件文件]
    C -->|是| E
    E --> F[建立试听与游戏播放数据]
    F --> G[状态 ready]
    G --> H[F9：检查播放条件]
    H --> I[计时播放 / 声部 / 拟人处理]
    I --> J[映射成游戏按键]
```

关键定位：

- `MidiDirect.ahk:200`：打开 MIDI；`:238`：缓存与任务启动；`:328`：轮询任务；`:465`：读事件；`:548`：构建播放器数据。
- `MidiDirect.ahk:105`：优先找 `DomisoMidiEngine.exe`，开发环境可回退到 `../tools/domiso_midi_prepare.py`。
- `../tools/domiso_midi_prepare.py:23`：使用 mido、方案注册表和转谱核心；`:286` 是准备入口，`:306` 序列化事件。
- `DoMiSo.ahk:4431` 附近：F9 检查校准、准备状态、F4、权限等条件；`:4848` 的 `resolve` 对 MIDI 走事件应用分支。
- `DoMiSo.ahk:3473`：游戏播放循环；`:3256`：`note_play` 先检查声部和静音，再处理按键与持键。

**MIDI 直接播放不经过 TXT。** TXT / DMS 从文件读取或解密后进入 `resolve`，再形成播放数据。两条输入路线最后使用相同的播放控制，但准备过程不同。

### B. 在现代界面点击按钮

```mermaid
flowchart LR
    A[网页按钮] --> B[JS postMessage]
    B --> C[C# 写 commands 文件]
    C --> D[AHK 读取并分派操作]
    D --> E[播放器 / 设置 / 曲库状态改变]
    E --> F[WebState 生成 state.json]
    F --> G[C# 回传状态]
    G --> H[JS 更新页面]
```

`WebUI.ahk:75` 的定时任务读命令，`:191` 分派动作，`:147` 发布状态。AHK 轮询设置为 80ms；宿主 README 描述状态轮询为 90ms，均不是端到端延迟保证。`web/app.js:57` 开始维护待确认操作，`:180` 根据 `uiSequence` 处理确认。

容易忽略的一点：**原生控件仍参与状态管理。** `WebState.ahk:1–45` 既读取全局变量，也读取编辑器、速度、乐器等原生控件；`DoMiSo.ahk:4850` 解析前还会提交原生界面值。因此现代页面与原生界面存在内部关联。

### C. 按 F4，听到声音后跟弹

```mermaid
flowchart LR
    A[F4] --> B[Ensemble 启动会话]
    B --> C[启动 FollowerHost]
    C --> D[采集系统输出音频]
    D --> E[音符识别 / 回声判断 / 记忆相关处理]
    E --> F[本机 UDP 音符与状态]
    F --> G[AHK 候选处理与输出控制]
    G --> H[发送游戏按键]
    H --> I[通知识别器发生了发键尝试]
```

`Ensemble.ahk:251` 开关；`:305` 启动；`:410` 停止；`:587` 附近轮询模型；`:1668` 发键。`EnsembleModel.ahk:472` 启动进程；`:581` 收消息；`:909` 通知发键。`F4Calibration.ahk:149` 选择/释放打包组件；`../tools/follower_ml/runtime_entry.py` 将普通识别与校准任务分流。

**普通 F4 与 F9 是不同模式。** 打开谱面不等于普通 F4 按谱播放；F9 启动逻辑会阻止与活跃 F4 同时播放。具体识别路径还受启动参数、校准和运行组件影响。

**发键成功不等于游戏实际发声。** `EnsembleModel.ahk` 的发键通知及 `runtime.py:767` 的注释区分了这两件事。未来实时地图应分别显示“尝试发键”和“检测到声音”，没有声音证据的步骤应显示未知。

## 4. 数据究竟放在哪里

| 数据 | 位置 / 所有者 | 对排错的意义 |
|---|---|---|
| 常规设置、曲库路径、MIDI 方案选择 | 常规运行工作目录的 `setting.ini`；AHK 管理 | 曲库条目是源文件引用；配置改变可能影响重新载入结果 |
| 当前曲目、进度、声部、播放标记 | AHK 全局变量、对象和原生控件 | 运行时状态分散，并非全部保存在一个对象中 |
| 页面待确认操作 | `web/app.js` 的 `pending` | 页面显示可能短暂领先于主程序确认 |
| 界面通信 | `%TEMP%\DomisoWeb\<进程号_标识>\` | `commands`、`state.json`、窗口与宿主状态文件 |
| MIDI 缓存与任务文件 | `%LOCALAPPDATA%\Domiso\midi-cache-v1`，不可用时回退临时目录 | `.events`、`.status`、`.cancel` 用来准备、报告和取消任务 |
| F4 现场旋律记忆 | `%LOCALAPPDATA%\Domiso\F4\heard-melodies.sqlite3` | 由 Python 记忆模块读写；与用户曲库分开 |
| F4 校准与诊断 | `%LOCALAPPDATA%\Domiso\F4` 下的会话等文件 | 校准会话可包含录音；长期旋律记忆数据库记录的是音符事件 |
| 主程序日志 | 工作目录 `domiso.log` | `log.ahk` 管理；受日志等级和轮换逻辑影响 |

证据：`DoMiSo.ahk:5` 工作目录、`:3756` 曲库 INI 路径函数；`MidiDirect.ahk:13` 缓存；`WebUI.ahk:29` 通信目录；`F4Memory.ahk:11` 数据库；`F4Calibration.ahk:216` 会话；`log.ahk:1` 日志。

## 5. 维护时优先关注什么

这里列的是有源码依据的维护风险，不是已复现故障，也不代表需要立即重构。

| 优先级 | 观察 | 为什么会影响维护 | 代码依据 |
|---|---|---|---|
| 高 | 控制逻辑集中，共享状态较多 | 修改暂停、载入或停止时，可能同时影响 MIDI、试听、声部和界面 | `DoMiSo.ahk` 5394 行；`WebState.ahk:5–15`、`MidiDirect.ahk:550` 附近读取大量全局状态 |
| 高 | 界面存在网页状态、AHK 状态和原生控件值三层 | “按钮显示已开启”与主程序是否应用需要分别确认 | `web/app.js:57`、`:180`；`WebState.ahk:28`；`DoMiSo.ahk:4850` |
| 高 | 异步任务与中止操作交错 | 快速换曲、换方案、停止可能遇到旧结果回传；已有代次校验是重要保护 | `MidiDirect.ahk:238`、`:548` 的 generation 检查和独立数据构建 |
| 高 | F4 涉及真实声音、延迟与双方回声 | 离线识别正确，仍不能证明真实游戏中时机和来源判断正确 | `Ensemble.ahk` 4348 行；`EnsembleModel.ahk:909`；`tools/follower_ml/runtime.py` 对 PLAY 与声学证据的区分 |
| 中 | 源码依赖目录外组件与打包二进制 | 只修改 AHK / Python 源码，可能没有更新实际被启动的 EXE | `MidiDirect.ahk:105`；`F4Calibration.ahk:149`；`EnsembleModel.ahk:279` |
| 中 | 诊断信息分散在多个通信与日志系统 | 同一次用户操作缺少已确认的统一追踪链，定位需跨文件核对 | `log.ahk`、`WebUI.ahk` 的命令确认、MIDI generation、F4 会话 token 各有独立标识 |

已有不少验证入口：`DoMiSo.ahk:41–116` 的自测参数，`../tools/test_domiso_*.py`，`../tools/follower_ml/test_*.py`，以及 `../tools/domiso_web_host/test_domiso_web_host.py`。**不能据此说项目没有测试，也不能在未运行和统计覆盖率时说测试充分。** 本次未发现足以认定整个软件不可用的证据。

## 6. 出问题时从哪一站查

| 现象 | 第一条检查路线 |
|---|---|
| 点击按钮没反应 | JS 是否发命令 → commands 是否被消费 → AHK 是否因 busy / preparing 拒绝 → state 是否更新 |
| MIDI 一直准备中 | 准备进程是否存在 → `.status` / `.events` → `midi_direct_poll` → 数据应用与 generation |
| 进度走、游戏没声音 | 是否处于游戏播放模式 → F5 静音 / F6 声部过滤 → 目标窗口与键位 → 是否发键 → 游戏是否发声 |
| 开关自己跳回去 | `pending` 的序号 → AHK `uiSequence` → `WebState` 实际读到的值 |
| F4 不跟弹 | 辅助组件启动 → 是否收到音频 → 是否识别出候选音符 → AHK 是否接受 → 发键 → 游戏出声 |
| 换曲后仍像旧曲 | 源路径和方案 → MIDI generation → 缓存键 → 实际应用的播放数组 |

## 7. 实时地图可以从哪里开始

当前已存在状态快照、MIDI 任务状态、F4 音频诊断和日志，但这不等于已有完整实时流程地图。

建议第一版只展示三个可展开流程：**载入曲目、F9 演奏、F4 跟弹**。每个节点展示人话名称、当前状态、最近更新时间、错误原因，展开后再显示文件和函数。

可复用的信息：

- MIDI 的 `idle / preparing / ready / failed` 与 generation。
- 网页命令的 `uiClient / uiSequence`，AHK 的 `busy / preparing`。
- F4 的音频诊断、会话汇总、识别事件、发键尝试。

需要另行实现的信息：贯穿一次操作的关联标识、节点开始/结束事件、可回看的事件缓冲，以及“无证据 / 未观测”的显示。界面已刷新、游戏已出声不能仅凭前一站成功就自动标绿。

本次只新增这份地图，没有修改运行代码、依赖、设置或现有工作区改动。
