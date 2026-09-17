; Owned advanced preferences; saved keys remain compatible with setting.ini.
desktop_setup_create()

desktop_setup_create()
{
	global
	local s,w,h
	s:=IsObject(desktop) ? desktop.scale : 1
	clientWidth:=Round(520*s)
	Gui,setup:New,+ToolWindow -DPIScale +Ownermain hwndsetup_id
	Gui,setup:Color,FAFAFC,FFFFFF
	Gui,setup:Font,% "s" Round(11*s*96/A_ScreenDPI,1) " c222229",Segoe UI
	Gui,setup:Add,Text,% "x" Round(28*s) " y" Round(25*s) " w" Round(460*s) " h" Round(34*s),更多设置
	Gui,setup:Add,CheckBox,% "x" Round(28*s) " y" Round(82*s) " w" Round(460*s) " h" Round(30*s) " vsetup_startmusic Checked" startup_music,启动音乐
	Gui,setup:Add,CheckBox,% "x" Round(28*s) " y" Round(128*s) " w" Round(460*s) " h" Round(30*s) " vsetup_autoupdate Checked" autoUpdate,自动检查更新
	Gui,setup:Add,CheckBox,% "x" Round(28*s) " y" Round(174*s) " w" Round(460*s) " h" Round(30*s) " vsetup_globalmode Checked" global_mode,全局模式（使用热键向当前窗口演奏）
	Gui,setup:Add,CheckBox,% "x" Round(28*s) " y" Round(220*s) " w" Round(460*s) " h" Round(30*s) " vsetup_nonadmin Checked" nonAdmin,非管理员模式
	Gui,setup:Add,Text,% "x" Round(28*s) " y" Round(274*s) " w" Round(240*s) " h" Round(30*s),日志级别
	log_ddl:=logLevel+1
	Gui,setup:Add,DropDownList,% "x" Round(320*s) " y" Round(270*s) " w" Round(165*s) " r4 vsetup_loglevel Choose" log_ddl,0|1|2|3
	Gui,setup:Add,Text,% "x" Round(28*s) " y" Round(329*s) " w" Round(460*s) " h" Round(50*s),保存会重新载入软件；权限模式在重新启动后生效。
	Gui,setup:Add,Button,% "x" Round(270*s) " y" Round(400*s) " w" Round(100*s) " h" Round(34*s) " gsetup_cancel",取消
	Gui,setup:Add,Button,% "x" Round(385*s) " y" Round(400*s) " w" Round(100*s) " h" Round(34*s) " gsetup_save Default",保存
	Gui,main:Default
}

setup_gui_show()
{
	global
	if(IsObject(web_ui) && web_ui.active)
	{
		web_ui.page := "settings"
		web_ui_show()
		return
	}
	GuiControl,setup:,setup_startmusic,%startup_music%
	GuiControl,setup:,setup_autoupdate,%autoUpdate%
	GuiControl,setup:,setup_globalmode,%global_mode%
	GuiControl,setup:,setup_nonadmin,%nonAdmin%
	GuiControl,setup:Choose,setup_loglevel,% logLevel+1
	Gui,setup:Show,% "w" clientWidth " h" Round(463*desktop.scale),Domiso · 更多设置
	desktop_style_dialog("setup",setup_id)
}

setup_gui_action()
{
	global
	setup_save:
	if(desktop_busy())
	{
		MsgBox,0x41040,请先停止演奏,保存设置会重新载入软件，请先停止演奏或试听。
		return
	}
	Gui,setup:Submit
	IniWrite,%setup_nonadmin%,setting.ini,update,nonAdminMode
	IniWrite,%setup_startmusic%,setting.ini,update,startupMusic
	IniWrite,%setup_globalmode%,setting.ini,setup,globalMode
	IniWrite,%setup_loglevel%,setting.ini,update,log
	IniWrite,%setup_autoupdate%,setting.ini,update,autoupdate
	Reload
	return
	setupGuiClose:
	setupGuiEscape:
	setup_cancel:
	Gui,setup:Hide
	Gui,main:Default
	return
}
