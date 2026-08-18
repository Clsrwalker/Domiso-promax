# Domiso Voice Switch v3.1

## 修复内容

v3 的分游戏列表迁移和保存均正常，但 TXT List 在显示 `Library` 文字后创建下拉框失败。

原因：TXT List GUI 在 `txt_list_show()` 函数内创建。AutoHotkey v1 要求函数内 GUI
控件的关联变量必须声明为 `global`。原有 `txt_list_box` 已声明，而新增的
`vtxt_list_game_select` 遗漏了 global 声明，因此运行时在 DropDownList 创建处停止。

v3.1：

- 在实际 TXT List 函数中声明 `global txt_list_game_select`。
- 下拉框选项使用明确的表达式字符串生成。
- 增加真实 GUI 控件自测：在函数环境创建隐藏 DropDownList，确认默认选中
  Genshin（索引 2），读取值后销毁。

## 真实状态确认

用户运行 v3 后，正式 `setting.ini` 已正确完成迁移：

- 旧 `[txtlist]`：`70` 项，选中 `32`
- `[txtlist_yihuan]`：`0` 项
- `[txtlist_genshin]`：`0` 项
- `[txtlist_sky]`：`70` 项，选中 `32`
- `[txtlist_profiles] migrationVersion=1`

旧列表仍然完整保留，因此不需要重新迁移或恢复配置。

v3.1 在隔离目录中完成真实 Windows UI 验证：

- 主界面正常显示。
- 点击 List 后打开 `TXT List - Sky`。
- `Library` 右侧下拉框实际可见。
- 下拉框显示游戏名称并能切换到 Yihuan。
- 状态栏显示 `Yihuan | No files`。
- Add、Folder、Prev、Next、Load、Remove、Clear、Close 均正常显示。

## 测试

- AHK 分游戏 TXT List 运行时自测：通过。
- AHK 隐藏 DropDownList 真实创建/读取/销毁：通过。
- Python 源码、UI 和迁移契约：通过。
- Voice Switch AHK 运行时自测：通过。
- v17 Full 轨迹与声部过滤回归：通过。
- ZIP 结构、EXE、Genshin Ensemble A/B 和无个人文件检查：通过。

## 交付

EXE：

`D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v3.1.exe`

- 大小：`1,728,000` 字节
- SHA-256：`EBEA53317269EBF52609210BFB3F57A1059E04603FD3A0C2779D7AB1275E8292`

完整包：

`D:\domiso\Domiso\dist\Domiso_VoiceSwitch_v3.1_Package.zip`

- 大小：`1,103,983` 字节
- SHA-256：`617871B3FD521B3A1D2EC8031CD95B9D4CBD1157E7D4CB3C03DF71E24173EE41`
- 不包含 `setting.ini`、TXT/DMS、Python 缓存或测试输出。

v3、v2、v1 和 v17 均未覆盖。
