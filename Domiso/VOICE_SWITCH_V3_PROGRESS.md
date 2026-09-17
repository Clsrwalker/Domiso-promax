# Domiso Voice Switch v3

## 交付

独立 EXE：

`D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v3.exe`

- 大小：`1,728,000` 字节
- SHA-256：`BC3743DF5F476F67CDAC4BEEDBAD2207BFE846BE14DB8B894BB48B1846334F5E`
- Product name：`Domiso Voice Switch`

完整 ZIP：

`D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v3_Package.zip`

- 大小：`1,103,936` 字节
- SHA-256：`405A84642A1A85EFBBC9B54523B6938403000DA89B34E7DEC59BC5F45B90548E`
- 包含 v3 EXE、MIDI 转换工具和中英文 README。
- 不包含个人 `setting.ini`、TXT/DMS 曲谱、探针输出或 Python 缓存。

## 分游戏 TXT List

三个游戏分别使用独立配置：

- `[txtlist_yihuan]`
- `[txtlist_genshin]`
- `[txtlist_sky]`

每个 section 独立保存：

- 文件路径
- 当前选中位置
- 最近使用目录

主界面 Game 下拉框切换时，会先保存旧游戏列表，再加载新游戏列表。TXT List
顶部新增 `Library` 下拉框，选择 Yihuan、Genshin 或 Sky 时会同步切换主游戏配置，
避免列表和按键映射不一致。

## 添加和过滤规则

- `Add`：显式添加用户选择的 TXT/DMS，不做游戏限制；同一文件可以加入多个列表。
- `Folder`：按当前游戏过滤该目录中的生成文件。
  - `_domiso_script_sky...`（包括 `sky8`）进入 Sky。
  - `_domiso_script_yihuan...` 进入 Yihuan。
  - 无游戏标签的 longnote、literal、restore、ensemble 等进入 Genshin。
  - guitar、horn 和 literal_arranged 等 `other` 输出不会被自动加入三个游戏列表。
- 文件夹拖放使用相同过滤；单文件拖放保持显式添加行为。
- 列表只保存路径，不移动、复制或改写曲谱。

## 旧列表迁移

首次启动 v3 时：

1. 读取旧 `[txtlist]`。
2. 按生成文件名分配到三个新 section。
3. 去除重复项并忽略已经不存在的路径。
4. 保留原选中项在对应新列表中的位置。
5. 为三个列表继承旧的最近目录。
6. 写入 `[txtlist_profiles] migrationVersion=1`。

旧 `[txtlist]` 不会被删除或重写，因此 v2、v1 和 v17 仍可直接读取原列表。

当前正式 `setting.ini` 的只读迁移预览：

- Yihuan：`0`
- Genshin：`0`
- Sky：`70`
- 缺失：`0`

开发测试没有对正式 `setting.ini` 执行迁移；第一次运行 v3 时才会落盘。

## 验证

- AHK 真实 INI 迁移自测：Yihuan/Genshin/Sky 分类、选中位置、缺失项忽略和旧
  section 保留全部通过。
- AHK 文件夹过滤和 UI section 运行时自测：通过。
- Voice Switch AHK 运行时自测：通过。
- Python 源码/UI/迁移契约测试：通过。
- v17 Full 轨迹、声部掩码、UI/快捷键契约：通过。
- 真实 TXT 全量扫描：
  - Voice A：`10,899`
  - Voice B：`10,899`
  - Voice C：`10,898`
  - A/B/C 完整：`10,898`
- WinError 5 重试和 Genshin Ensemble A/B 测试：通过。
- ZIP 解压、EXE 哈希、12 个 Genshin 生成项和 README：通过。
- 所有迁移测试只使用独立临时目录并已清理，没有改写用户 TXT。

## 回退

v3 未覆盖任何旧 EXE 或 ZIP。关闭 v3 后可直接运行 v2、v1 或 v17。

- v2 EXE SHA-256：`9ECD906B31F9E0D27F88A2A9F8F1BEAFF2708E467ADB40C6ABAFD4C68C6A0ED0`
- v2 ZIP SHA-256：`0C433410A14E6ADDFBCDE420CA5882C7F5F891487573CB062A5D347124BFF89E`
- v1 SHA-256：`5680CC109BE1251037005F493786CD3F76583F247E51B32A4D38258022558A35`
- v17 SHA-256：`7CDA351C226861BC18BC558C10B2149957437E0708FB331411D98587F1B75104`
