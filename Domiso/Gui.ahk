; Responsive native desktop shell; playback control names remain compatible.
#Include lib/Gdip.ahk
#Include DesktopUI.ahk
pToken := Gdip_Startup()
FileCreateDir, % A_Temp "\domiso"
if FileExist(A_ScriptDir "\changes.md")
	FileCopy, % A_ScriptDir "\changes.md", % A_Temp "\domiso\changes.md", 1
sample_sheet=
(
Domiso
使用 File 打开 MIDI、TXT 或 DMS，然后按 F9 演奏。
可直接编辑 TXT 乐谱；MIDI 在当前游戏与演奏方案下准备。

===============

1=C
bpm=84
( 1 3 5 )-- 0
5 6 5 3 2 1 0
)
desktop_create()
#Include setup_gui.ahk
Gui, main:Default
