; Native work-area-aware UI; no web runtime or additional dependencies.
desktop_create()
{
	global
	local monitor, monitorLeft, monitorRight, monitorTop, monitorBottom, workW, workH, dpi, scale, w, h, choose, ensembleChoose
	SysGet, monitor, MonitorWorkArea
	workW := monitorRight-monitorLeft, workH := monitorBottom-monitorTop
	if(domiso_ui_test)
		for _,uiArg in A_Args
			if(RegExMatch(uiArg,"^--ui-test-height=(640|900)$",heightMatch))
				workH:=Min(workH,heightMatch1+0)
	dpi := A_ScreenDPI/96.0
	scale := Min(dpi, (workW-24)/1020, (workH-24)/760)
	w := Round(1020*scale), h := Round(760*scale)
	ui := {size:{w:w,h:h},font_status:10,font_button:11}
	desktop := {page:"play",scale:scale,controls:{},buttonNames:{},rows:[],visible:[],queue:[],recent:[],pageNo:1,pageSize:10,query:"",gameFilter:1,sort:1,currentPath:"",loading:0,midiStatus:"",midiDetail:"",recipes:[],selectedRecipe:"",lastSignature:"",scoreExpanded:1}
	OnMessage(0x2B,"desktop_draw_button",8)
	OnMessage(0x111,"desktop_button_command")
	OnMessage(0x4E,"desktop_slider_draw",8)
	desktop.buttonProc:=RegisterCallback("desktop_button_proc","Fast",4)
	Gui, main:New, -Caption +Resize -DPIScale -AlwaysOnTop +OwnDialogs hwndgui_id
	Gui, main:+MinSize%w%x%h%
	Gui, main:Color, FFFFFF, F5F5F7
	Gui, main:Font, % "s" Round(10*scale/dpi,1) " c222229", Segoe UI
	desktop_add("Progress","sideBackground","100","","x0 y0 w190 h760 cF4F4F6 BackgroundF4F4F6 -Theme")
	desktop_add("Button","brand","Domiso","","x20 y21 w154 h32 gtitleMove -Tabstop")
	Gui, main:Font, % "s" Round(18*scale/dpi,1) " w600 c202027", Segoe UI
	GuiControl, main:Font, brand
	Gui, main:Font, % "s" Round(10*scale/dpi,1) " w400 c222229", Segoe UI
	desktop_add("Text","versionLabel","v" version,"","x218 y25 w160 h24 gtitleMove +0x200")
	desktop_add("Text","gameLabel","目标游戏","","x660 y25 w70 h24 +0x200")
	choose := current_game="genshin" ? 2 : current_game="sky" ? 3 : 1
	desktop_add("DropDownList","game_select","异环|原神|光遇","","x734 y24 w140 h120 AltSubmit r3 gfunc_game_select Choose" choose)
	desktop_add("Button","moreButton","···","","x886 y21 w42 h30 gdesktop_more")
	desktop_add("Button","minimizeButton","−","","x934 y21 w32 h30 gdesktop_minimize")
	desktop_add("Button","closeButton","×","","x972 y21 w32 h30 gdesktop_close")
	desktop_add("Progress","topLine","100","","x210 y68 w792 h1 cE7E7EB BackgroundE7E7EB -Theme -E0x200")
	desktop_add("Button","libraryNav","我的曲库","","x14 y88 w164 h38 gdesktop_show_library")
	desktop_add("Button","playNav","当前演奏","","x14 y132 w164 h38 gdesktop_show_play")
	desktop_add("Button","recentLabel","最近打开","","x24 y194 w144 h22 -Tabstop")
	Loop, 4
		desktop_add("Button","recent" A_Index,"","","x14 y" 223+(A_Index-1)*38 " w164 h32 gdesktop_recent")
	desktop_add("Button","fileNav","File  ·  打开文件","","x14 y558 w164 h34 gfunc_btn_file")
	desktop_add("Button","midiNav","MIDI  ·  转谱导出","","x14 y600 w164 h34 gfunc_btn_midi")
	desktop_add("Button","encryptionNav","Encryption  ·  加密","","x14 y642 w164 h34 gdesktop_show_encryption")
	desktop_add("Button","settingsNav","设置","","x14 y698 w164 h34 gdesktop_show_settings")
	desktop_add("Text","pageTitle","当前演奏","","x226 y91 w720 h40 +0x200")
	Gui, main:Font, % "s" Round(23*scale/dpi,1) " w600 c222229", Segoe UI
	GuiControl, main:Font, pageTitle
	Gui, main:Font, % "s" Round(10*scale/dpi,1) " w400 c222229", Segoe UI
	desktop_add("Text","pageSubtitle","File 打开 MIDI / TXT / DMS，按 F9 开始。","","x228 y137 w750 h27 +0x200")
	desktop_add("Text","recipeLabel","演奏方案","play","x228 y182 w92 h24 +0x200")
	desktop_add("DropDownList","desktop_recipe","","play","x322 y180 w480 h220 r10 gdesktop_recipe_changed")
	desktop_add("Button","recipeDefault","设为默认","play","x816 y179 w158 h30 gdesktop_recipe_default")
	desktop_add("Text","midiState","TXT / DMS 使用原乐谱播放。","play","x228 y216 w640 h25 +0x200")
	desktop_add("Button","midiRetry","重试","play","x886 y216 w88 h28 gdesktop_midi_retry")
	desktop_add("Button","scoreLabel","乐谱","play","x228 y260 w746 h30 gdesktop_score_toggle")
	desktop_add("Picture","scoreCard","","play","x228 y296 w746 h150 0xE")
	desktop_add("Edit","editer",sample_sheet,"play","x244 y308 w714 h126 WantTab -E0x200 -Border hwndhEdit1")
	desktop_add("Text","directMidiInfo","MIDI 使用原始文件准备演奏，方案和游戏均可切换。`n准备完成后按 F9 开始；导出 TXT 请使用左侧 MIDI。","play","x244 y308 w700 h100 +0x200")
	desktop_add("Button","muteButton","输出静音 · 关  F5","play","x228 y468 w180 h36 hwndhBtnMute gfunc_btn_output_mute")
	desktop_add("Button","voiceButton","分声部 · 关  F6","play","x416 y468 w180 h36 hwndhBtnVoice gfunc_btn_voice_switch")
	desktop_add("Button","humanButton","真人演奏 · 关  F11","play","x604 y468 w180 h36 hwndhBtnStruggle gfunc_btn_struggle")
	desktop_add("Button","chordButton","和弦人性化 · 关  F12","play","x792 y468 w182 h36 hwndhBtnChord gfunc_btn_chord_humanize")
	desktop_add("Text","voiceLabel","目标声部","play","x228 y527 w88 h25 +0x200")
	choose := voice_target_mode="melody" ? 1 : voice_target_mode="harmony" ? 2 : voice_target_mode="bass" ? 3 : 4
	desktop_add("DropDownList","voice_target_select","主旋律 A|和声 B|低音 C|伴奏 B+C","play","x322 y525 w260 h150 AltSubmit r4 gfunc_voice_target_select Choose" choose)
	desktop_add("Text","speedLabel","速度","play","x710 y527 w64 h25 +0x200")
	desktop_add("Edit","score_speed_input",score_speed_format(yihuan_play_speed_percent),"play","x780 y524 w88 h29 Center")
	desktop_add("Text","speedHint","%  (50–150)","play","x878 y527 w96 h25 +0x200")
	desktop_add("Edit","librarySearch","","library","x228 y182 w396 h30 gdesktop_filter_changed")
	SendMessage, 0x1501, 1, "搜索曲名或文件名",, % "ahk_id " desktop.controls.librarySearch.hwnd
	desktop_add("DropDownList","libraryGame","全部游戏|原神|光遇|异环","library","x636 y182 w156 h160 AltSubmit r4 Choose1 gdesktop_filter_changed")
	desktop_add("DropDownList","librarySort","最近打开|曲名 A–Z|文件类型","library","x804 y182 w170 h140 AltSubmit r3 Choose1 gdesktop_filter_changed")
	desktop_add("ListView","libraryList","曲名|游戏|类型|文件状态","library","x228 y228 w746 h250 -Multi -ReadOnly -E0x200 AltSubmit gdesktop_library_event hwndhDesktopLibrary")
	desktop_add("Button","libraryOpen","载入选中","library","x228 y493 w108 h32 gdesktop_library_open")
	desktop_add("Button","libraryAdd","添加文件","library","x346 y493 w108 h32 gdesktop_library_add")
	desktop_add("Button","libraryFolder","添加文件夹","library","x464 y493 w126 h32 gdesktop_library_folder")
	desktop_add("Button","libraryRemove","移除","library","x746 y493 w106 h32 gdesktop_library_remove")
	desktop_add("Button","libraryClear","清空筛选结果","library","x862 y493 w112 h32 gdesktop_library_clear")
	desktop_add("Text","libraryCount","","library","x228 y542 w460 h25 +0x200")
	desktop_add("Button","libraryPagePrev","上一页","library","x712 y538 w88 h30 gdesktop_page_prev")
	desktop_add("Text","libraryPageLabel","1 / 1","library","x808 y540 w70 h25 Center +0x200")
	desktop_add("Button","libraryPageNext","下一页","library","x886 y538 w88 h30 gdesktop_page_next")
	desktop_add("Button","desktop_hud","游戏内 Domiso UI   ·   F10 显示 / 隐藏","settings","x228 y183 w720 h30 gdesktop_hud_changed")
	desktop_add("Text","hudHint","仅在游戏前台显示，透明穿透，不占用鼠标；停止后保留状态。","settings","x250 y222 w700 h24 +0x200")
	desktop_add("Text","instrumentLabel","本地试听音色","settings","x228 y281 w170 h25 +0x200")
	; Source is one bilingual instrument per line; its internal pipe is not a DDL delimiter.
	desktopInstrumentOptions:=StrReplace(StrReplace(Trim(Instruments,"`r`n"),"|"," · "),"`r","")
	desktopInstrumentOptions:=StrReplace(desktopInstrumentOptions,"`n","|")
	desktop_add("DropDownList","instrument_select",desktopInstrumentOptions,"settings","x418 y278 w556 h340 AltSubmit r13 Choose" _Instrument+1)
	desktop_add("Text","ensembleLabel","实时跟读模式","settings","x228 y334 w170 h25 +0x200")
	ensembleChoose := ensemble_mode="piano" ? (ensemble_follow_instrument="leaping" ? 2 : ensemble_follow_instrument="lyre" ? 3 : 1) : (ensemble_mode="drum4" ? 4 : 5)
	desktop_add("DropDownList","ensemble_select","跟读 · 谐律琴|跟读 · 跃动灵音|跟读 · 风物之诗琴|鼓 ASKL|手鼓 8 键","settings","x418 y330 w400 h180 AltSubmit r5 gfunc_ensemble_select Choose" ensembleChoose)
	desktop_add("Button","followButton","跟读开关 F4","settings","x836 y329 w138 h32 gdesktop_follow")
	desktopShortcutHelp:="F5 输出静音  ·  F6 分声部  ·  Shift+F6 切换目标声部`nF7 暂停 / 继续  ·  F8 停止  ·  F9 从头播放  ·  F10 游戏内 UI`nF11 真人演奏  ·  F12 和弦人性化`n↑↓ 速度偏移 / Home 重置；←→ 节拍对齐，Shift 微调（支持小键盘）`nShift+F4 琴键输出测试"
	if(!A_IsCompiled)
		desktopShortcutHelp.="；Ctrl+Alt+F6 脚本重载"
	desktop_add("Text","shortcutHelp",desktopShortcutHelp,"settings","x228 y391 w746 h142")
	desktop_add("Button","advancedButton","更多设置…","settings","x228 y540 w160 h32 gdesktop_advanced")
	desktop_add("Text","advancedHint","启动音乐、更新、权限、日志","settings","x406 y542 w390 h28 +0x200")
	desktop_add("Button","f4CalibrationButton","F4 声音校准…","settings","x824 y540 w150 h32 gdesktop_f4_calibration")
	desktop_add("Text","encryptionPublicLabel","公开说明","encryption","x228 y185 w720 h25 +0x200")
	desktop_add("Edit","encryptionPublic","","encryption","x228 y220 w746 h78")
	desktop_add("Text","encryptionScoreLabel","乐谱正文","encryption","x228 y318 w720 h25 +0x200")
	desktop_add("Edit","encryptionScore","","encryption","x228 y352 w746 h151 WantTab")
	desktop_add("Button","encryptionExport","导出 DMS…","encryption","x228 y531 w180 h34 gdesktop_encryption_export")
	desktop_add("Text","encryptionHint","保留公开说明，隐藏乐谱正文。","encryption","x428 y534 w540 h28 +0x200")
	desktop_add("Progress","playerLine","100","","x210 y598 w792 h1 cE7E7EB BackgroundE7E7EB -Theme -E0x200")
	desktop_add("Text","playback_elapsed_label","00:00","","x228 y616 w60 h24 +0x200")
	desktop_add("Slider","playback_slider","0","","x292 y611 w612 h30 Range0-1000 AltSubmit ToolTip gfunc_playback_slider hwndhPlaybackSlider")
	desktop_add("Text","playback_total_label","00:00","","x910 y616 w64 h24 Right +0x200")
	desktop_add("Button","previousSong","上一首","","x228 y657 w100 h36 gdesktop_previous_song")
	desktop_add("Button","playButton","播放  F9","","x342 y654 w166 h42 hwndhBtn1 gdesktop_transport")
	desktop_add("Button","stopButton","停止  F8","","x520 y657 w106 h36 gdesktop_stop")
	desktop_add("Button","listenButton","本地试听","","x640 y657 w132 h36 hwndhBtn2 gfunc_btn_listen")
	desktop_add("Button","nextSong","下一首","","x786 y657 w100 h36 gdesktop_next_song")
	desktop_add("Text","playerState","已停止","","x900 y662 w74 h26 Right +0x200")
	desktop_add("Text","desktopStatus","准备就绪","","x228 y715 w746 h27 +0x200")
	hStatuBar := desktop.controls.desktopStatus.hwnd
	hEdit1 := desktop.controls.editer.hwnd, hPlaybackSlider := desktop.controls.playback_slider.hwnd
	hBtn1 := desktop.controls.playButton.hwnd, hBtn2 := desktop.controls.listenButton.hwnd
	hBtnMute := desktop.controls.muteButton.hwnd, hBtnVoice := desktop.controls.voiceButton.hwnd
	hBtnStruggle := desktop.controls.humanButton.hwnd, hBtnChord := desktop.controls.chordButton.hwnd
	hDesktopLibrary := desktop.controls.libraryList.hwnd
	Gui,main:Font,c707077
	for _,mutedControl in ["versionLabel","gameLabel","pageSubtitle","midiState","voiceLabel","speedLabel","speedHint","libraryCount","playback_elapsed_label","playback_total_label","desktopStatus","hudHint","advancedHint"]
		GuiControl,main:Font,%mutedControl%
	Gui,main:Font,c232427
	desktop_recent_load()
	desktop_library_refresh()
	desktop_layout(w,h)
	desktop_show_page("play")
	Gui, main:Show, % (web_ui_available() ? "Hide " : "") "x" monitorLeft+(workW-w)//2 " y" monitorTop+(workH-h)//2 " w" w " h" h, % "Domiso v" version
	OnMessage(0x201,"MouseDown"), OnMessage(0x202,"MouseUp"), OnMessage(0x203,"MouseDown")
	SetTimer, desktop_state_tick, 250
	ensemble_update_controls()
	desktop.ready:=1
}

desktop_add(type,name,text,page := "",options := "")
{
	global
	local handle,actualType,actionMatch,actionMatch1,buttonAction
	if(type="Text")
		options.=" BackgroundTrans"
	if(type="Button")
	{
		options.=" ClassButton +0xB +0x10000"
		if(RegExMatch(options,"\bg([a-zA-Z0-9_]+)",actionMatch))
		{
			buttonAction:=actionMatch1
			options:=RegExReplace(options,"\bg[a-zA-Z0-9_]+","")
		}
	}
	if(type="Edit")
		options.=" -E0x200 -Border"
	actualType:=type="Button" ? "Custom" : type
	Gui, main:Add, %actualType%, % options " v" name " hwndhandle", %text%
	handle+=0
	desktop.controls[name] := {hwnd:handle,page:page,type:type,text:text}
	if(type="Button")
	{
		desktop.buttonNames[handle]:=name
		desktop.controls[name].action:=buttonAction
		desktop.controls[name].oldProc:=DllCall(A_PtrSize=8 ? "SetWindowLongPtr" : "SetWindowLong","Ptr",handle,"Int",-4,"Ptr",desktop.buttonProc,"Ptr")
		style:=DllCall("GetWindowLong","Ptr",handle,"Int",-16,"UInt")
		DllCall("SetWindowLong","Ptr",handle,"Int",-16,"UInt",(style & ~15) | 11)
		DllCall("uxtheme\SetWindowTheme","Ptr",handle,"WStr","","WStr","")
		desktop.controls[name].buttonStyle:=DllCall("GetWindowLong","Ptr",handle,"Int",-16,"UInt")
	}
}

desktop_move(name,x,y,w,h)
{
	global desktop
	s := desktop.scale, ctl := desktop.controls[name].hwnd
	GuiControl, main:Move, %ctl%, % "x" Round(x*s) " y" Round(y*s) " w" Max(1,Round(w*s)) " h" Max(1,Round(h*s))
}

desktop_layout(width,height)
{
	global desktop,ui
	if(!IsObject(desktop) || width<100 || height<100)
		return
	s := desktop.scale, bw := width/s, bh := height/s, dx := bw-1020, dy := bh-760
	ui.size := {w:width,h:height}
	for name,c in desktop.controls
	{
		if(c.external)
			continue
		if(!c.HasKey("rect"))
		{
			GuiControlGet, r, main:Pos, % c.hwnd
			c.rect := {x:rX,y:rY,w:rW,h:rH}
		}
		x:=c.rect.x, y:=c.rect.y, w:=c.rect.w, h:=c.rect.h
		if(name="sideBackground")
			h:=bh
		else if(name="gameLabel" || name="game_select" || name="moreButton" || name="minimizeButton" || name="closeButton")
			x+=dx
		else if(name="fileNav" || name="midiNav" || name="encryptionNav" || name="settingsNav")
			y+=dy
		else if(x>=210)
		{
			if(name="editer" || name="directMidiInfo" || name="libraryList" || name="encryptionScore")
				h+=dy
			if(y>=460)
				y+=dy
			if(w>=550 || name="pageTitle" || name="pageSubtitle" || name="librarySearch")
				w+=dx
			else if(x>=600 || name="recipeDefault" || name="libraryGame" || name="librarySort" || name="desktop_recipe")
			{
				if(name="desktop_recipe")
					w+=dx
				else
					x+=dx
			}
		}
		desktop_move(name,x,y,w,h)
	}
	rightW := bw-274
	Loop, 4
	{
		name := ["muteButton","voiceButton","humanButton","chordButton"][A_Index]
		desktop_move(name,228+Mod(A_Index-1,2)*(rightW+28)/2,446+dy+Floor((A_Index-1)/2)*48,(rightW-28)/2,38)
	}
	desktop_move("voiceLabel",228,550+dy,88,25)
	desktop_move("voice_target_select",322,547+dy,Max(130,260+dx/2),160)
	desktop_move("speedLabel",710+dx,550+dy,64,25)
	desktop_move("score_speed_input",780+dx,547+dy,88,29)
	desktop_move("speedHint",878+dx,550+dy,96,25)
	desktop_move("librarySearch",228,182,Max(100,396+dx),30)
	desktop_move("playback_slider",292,611+dy,612+dx,30)
	desktop_move("listenButton",640+dx*0.55,657+dy,132,36)
	desktop_move("nextSong",786+dx,657+dy,100,36)
	desktop_move("playerState",900+dx,662+dy,74,26)
	desktop_move("shortcutHelp",228,391,746+dx,Max(100,142+dy))
	desktop_move("advancedHint",406,542+dy,Max(120,390+dx),28)
	Gui, main:ListView, libraryList
	LV_ModifyCol(1,Round((rightW-250)*s)), LV_ModifyCol(2,Round(80*s)), LV_ModifyCol(3,Round(70*s)), LV_ModifyCol(4,Round(100*s))
	Gui, main:Default
	desktop_refresh_state(1)
}

desktop_show_page(page)
{
	global desktop,web_ui
	if(!IsObject(desktop))
		return
	if(IsObject(web_ui) && web_ui.active)
		web_ui.page := page
	desktop.page:=page
	for name,c in desktop.controls
		if(c.page!="")
			GuiControl, % "main:" (c.page=page ? "Show" : "Hide"), % c.hwnd
	title := page="library" ? "我的曲库" : page="settings" ? "设置" : page="encryption" ? "Encryption" : desktop_song_title()
	subtitle := page="library" ? "搜索、筛选和整理；载入后按 F9 开始。" : page="settings" ? "按你的习惯演奏。" : page="encryption" ? "导出可播放的 DMS 加密乐谱。" : desktop_song_subtitle()
	GuiControl, main:, pageTitle, %title%
	GuiControl, main:, pageSubtitle, %subtitle%
	if(page="library")
		desktop_library_refresh()
	desktop_refresh_state(1)
	for _,name in ["libraryNav","playNav","settingsNav","encryptionNav"]
		DllCall("InvalidateRect","Ptr",desktop.controls[name].hwnd,"Ptr",0,"Int",1)
}

desktop_song_title()
{
	global desktop
	if(desktop.currentPath="")
		return "当前演奏"
	SplitPath, % desktop.currentPath,,,, name
	return name
}

desktop_song_subtitle()
{
	global desktop
	if(desktop.currentPath="")
		return "File 打开 MIDI / TXT / DMS，按 F9 开始。"
	SplitPath, % desktop.currentPath, name,,ext
	StringUpper, ext, ext
	return ext "  ·  " name
}

desktop_song_loaded(path)
{
	global desktop,current_game
	if(!IsObject(desktop))
		return
	path := desktop_normalize_path(path)
	changed := desktop.currentPath!=path
	desktop.currentPath:=path
	desktop_library_add_path(path,current_game)
	desktop_recent_touch(path)
	desktop_library_refresh()
	if(!desktop.loading && changed)
		desktop_build_queue()
	if(desktop.controls.HasKey("pageTitle"))
		desktop_show_page("play")
}

desktop_midi_state(status,detail := "",recipes := "",selectedRecipe := "")
{
	global desktop
	if(!IsObject(desktop))
		return
	desktop.midiStatus:=status, desktop.midiDetail:=detail
	if(!IsObject(recipes) && recipes!="")
		recipes:=StrSplit(recipes,"|")
	if(IsObject(recipes))
	{
		desktop.recipes:=[], items:="|"
		for _,r in recipes
		{
			id := IsObject(r) ? (r.HasKey("id") ? r.id : r.name) : r
			if(id="")
				continue
			desktop.recipes.Push(id), items.=id "|"
		}
		GuiControl, main:, desktop_recipe, %items%
	}
	if(selectedRecipe!="")
	{
		desktop.selectedRecipe:=selectedRecipe
		GuiControl, main:ChooseString, desktop_recipe, %selectedRecipe%
	}
	desktop_refresh_state(1)
}

desktop_refresh_state(force := 0)
{
	global desktop,ui,isBtn1Playing,isBtn1Paused,isBtn2Playing,isBtn2Paused,score_output_muted,voice_active_mode,voice_pending_mode,struggle_enabled,chord_humanize_enabled,ensemble_active,game_hud,sheet_mode,playback_resolving
	if(!IsObject(desktop))
		return
	busy := desktop_busy(), mode := voice_pending_mode!="" ? voice_pending_mode : voice_active_mode
	isMidi := RegExMatch(desktop.currentPath,"i)\.(mid|midi)$"), ready := !isMidi || desktop.midiStatus="ready"
	sig:=busy "|" isBtn1Playing "|" isBtn1Paused "|" isBtn2Playing "|" isBtn2Paused "|" score_output_muted "|" mode "|" struggle_enabled "|" chord_humanize_enabled "|" ensemble_active "|" game_hud.enabled "|" desktop.midiStatus "|" desktop.currentPath "|" playback_resolving
	if(!force && desktop.lastSignature=sig)
		return
	desktop.lastSignature:=sig
	GuiControl, main:, muteButton, % "输出静音 · " (score_output_muted ? "开" : "关") "  F5"
	GuiControl, main:, voiceButton, % "分声部 · " (mode="full" ? "关" : "开") "  F6"
	GuiControl, main:, humanButton, % "真人演奏 · " (struggle_enabled ? "开" : "关") "  F11"
	GuiControl, main:, chordButton, % "和弦人性化 · " (chord_humanize_enabled ? "开" : "关") "  F12"
	GuiControl, main:, desktop_hud, % "游戏内 Domiso UI · " (game_hud.enabled ? "开" : "关") " F10"
	GuiControl, main:, followButton, % ensemble_active ? "停止跟读 F4" : "开始跟读 F4"
	GuiControl, main:, playButton, % isBtn1Paused || isBtn2Paused ? "继续  F7" : isBtn1Playing || isBtn2Playing ? "暂停  F7" : "播放  F9"
	GuiControl, main:, listenButton, % isBtn2Paused ? "继续试听" : isBtn2Playing ? "停止试听" : "本地试听"
	desktop.controls.playButton.text:=isBtn1Paused || isBtn2Paused ? "继续  F7" : isBtn1Playing || isBtn2Playing ? "暂停  F7" : "播放  F9"
	desktop.controls.listenButton.text:=isBtn2Paused ? "继续试听" : isBtn2Playing ? "停止试听" : "本地试听"
	desktop.controls.followButton.text:=ensemble_active ? "停止跟读 F4" : "开始跟读 F4"
	stateName := ensemble_active ? "跟读中" : isBtn1Paused || isBtn2Paused ? "已暂停" : isBtn1Playing ? "演奏中" : isBtn2Playing ? "试听中" : !ready ? "准备中" : "已停止"
	GuiControl, main:, playerState, %stateName%
	for _,n in ["game_select","desktop_recipe","recipeDefault","libraryOpen","recent1","recent2","recent3","recent4","previousSong","nextSong","encryptionExport"]
		GuiControl, % "main:" (busy ? "Disable" : "Enable"), %n%
	GuiControl, % "main:" (ready && !ensemble_active ? "Enable" : "Disable"), playButton
	GuiControl, % "main:" (ready && !isBtn1Playing && !isBtn1Paused && !ensemble_active ? "Enable" : "Disable"), listenButton
	preparing:=playback_resolving || desktop.midiStatus="preparing"
	GuiControl, % "main:" (isBtn2Playing || isBtn2Paused || preparing ? "Disable" : "Enable"), instrument_select
	GuiControl, % "main:" (preparing ? "Disable" : "Enable"), score_speed_input
	if(desktop.page="play")
	{
		cardY:=isMidi ? 288 : 228
		cardW:=ui.size.w/desktop.scale-274,cardH:=Max(72,ui.size.h/desktop.scale-cardY-350)
		desktop_move("scoreLabel",228,cardY-38,cardW,30)
		desktop_move("scoreCard",228,cardY,cardW,cardH)
		desktop_move("editer",244,cardY+12,cardW-32,cardH-24)
		desktop_draw_card("scoreCard",cardW,cardH)
		for _,n in ["recipeLabel","desktop_recipe","recipeDefault","midiState"]
			GuiControl, % "main:" (isMidi ? "Show" : "Hide"), %n%
		GuiControl, % "main:" (isMidi || !desktop.scoreExpanded ? "Hide" : "Show"), editer
		GuiControl, % "main:" (isMidi || !desktop.scoreExpanded ? "Hide" : "Show"), scoreCard
		GuiControl, % "main:" (isMidi ? "Show" : "Hide"), directMidiInfo
		GuiControl, main:, scoreLabel, % isMidi ? "MIDI 演奏" : sheet_mode="cipher" ? "公开说明 · DMS 正文已保护" : "乐谱 · TXT 可编辑"
		desktop.controls.scoreLabel.text:=isMidi ? "MIDI 演奏" : sheet_mode="cipher" ? "公开说明 · DMS 正文已保护" : "乐谱 · TXT 可编辑"
		GuiControl, main:, midiState, % desktop.midiDetail!="" ? desktop.midiDetail : desktop.midiStatus="ready" ? "已准备好，按 F9 演奏。" : "正在准备当前游戏的演奏数据…"
		GuiControl, % "main:" (isMidi && desktop.midiStatus="failed" ? "Show" : "Hide"), midiRetry
	}
	voice_target_update_control()
	ensemble_update_controls()
	desktop_apply_button_styles()
}

desktop_busy()
{
	global isBtn1Playing,isBtn1Paused,isBtn2Playing,isBtn2Paused,ensemble_active
	return isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused || ensemble_active
}

desktop_normalize_path(path)
{
	VarSetCapacity(buffer,65536,0)
	if(DllCall("GetFullPathNameW","WStr",path,"UInt",32768,"Ptr",&buffer,"Ptr",0))
		return StrGet(&buffer,"UTF-16")
	return path
}

desktop_library_add_path(path,game := "")
{
	global current_game,txt_list_game,txt_list_paths,txt_list_index
	if(!FileExist(path) || !RegExMatch(path,"i)\.(txt|dms|mid|midi)$"))
		return 0
	game := game!="" ? game : current_game
	path := desktop_normalize_path(path)
	; One MIDI source appears once even when played in several games.
	if(RegExMatch(path,"i)\.(mid|midi)$"))
	{
		for _,g in ["genshin","sky","yihuan"]
		{
			p:=txt_list_read_profile(g)
			if(txt_list_find_path(p.paths,path))
				return 0
		}
	}
	profile:=txt_list_read_profile(game)
	if(txt_list_find_path(profile.paths,path))
		return 0
	profile.paths.Push(path)
	if(!profile.index)
		profile.index:=1
	txt_list_write_profile(game,profile)
	if(txt_list_game=game)
		txt_list_paths:=profile.paths,txt_list_index:=profile.index
	return 1
}

desktop_library_refresh()
{
	global desktop
	if(!IsObject(desktop))
		return
	desktop.rows:=[], seen:={}
	for _,g in ["genshin","sky","yihuan"]
	{
		profile:=txt_list_read_profile(g)
		for _,path in profile.paths
		{
			SplitPath,path,name,,ext
			StringUpper,ext,ext
			key:=(ext="MID" || ext="MIDI" ? "midi" : g) "|" path
			StringLower,key,key
			if(seen.HasKey(key))
				continue
			seen[key]:=1,rank:=999999
			for i,r in desktop.recent
				if(r.path=path)
					rank:=i
			row:={path:path,name:name,ext:ext,game:g,midi:(ext="MID" || ext="MIDI"),rank:rank,key:key}
			desktop.rows.Push(row)
		}
	}
	filterGame:=["","genshin","sky","yihuan"][desktop.gameFilter]
	desktop.visible:=[],order:=""
	for i,row in desktop.rows
	{
		if(desktop.query!="" && !InStr(row.name,desktop.query) && !InStr(row.path,desktop.query))
			continue
		if(filterGame!="" && row.game!=filterGame && !row.midi)
			continue
		key:=desktop.sort=2 ? row.name : desktop.sort=3 ? row.ext " " row.name : Format("{:06}",row.rank) " " row.name
		order.=key "`t" i "`n"
	}
	Sort,order
	Loop,Parse,order,`n,`r
	{
		if(A_LoopField="")
			continue
		idx:=SubStr(A_LoopField,InStr(A_LoopField,"`t",false,0)+1)+0
		desktop.visible.Push(desktop.rows[idx])
	}
	count:=desktop.visible.Length(),pages:=Max(1,Ceil(count/desktop.pageSize))
	desktop.pageNo:=Max(1,Min(desktop.pageNo,pages)),start:=(desktop.pageNo-1)*desktop.pageSize
	if(!desktop.controls.HasKey("libraryList"))
		return
	Gui,main:Default
	Gui,main:ListView,libraryList
	GuiControl,main:-Redraw,libraryList
	LV_Delete()
	Loop,% Min(desktop.pageSize,count-start)
	{
		row:=desktop.visible[start+A_Index]
		LV_Add(row.path=desktop.currentPath ? "Select Focus" : "",row.name,row.midi ? "自动适配" : desktop_game_name(row.game),row.ext,FileExist(row.path) ? "可用" : "文件已移动")
	}
	GuiControl,main:+Redraw,libraryList
	GuiControl,main:,libraryCount,% "共 " count " 首 · 只移除曲库索引，保留源文件"
	GuiControl,main:,libraryPageLabel,% desktop.pageNo " / " pages
	GuiControl,% "main:" (desktop.pageNo>1 ? "Enable" : "Disable"),libraryPagePrev
	GuiControl,% "main:" (desktop.pageNo<pages ? "Enable" : "Disable"),libraryPageNext
	desktop_recent_render()
	desktop_apply_button_styles()
}

desktop_game_name(game)
{
	return game="genshin" ? "原神" : game="sky" ? "光遇" : "异环"
}

desktop_build_queue()
{
	global desktop
	desktop.queue:=[]
	for _,row in desktop.visible
		desktop.queue.Push(row.Clone())
}

desktop_library_selected()
{
	global desktop
	Gui,main:Default
	Gui,main:ListView,libraryList
	idx:=LV_GetNext()
	return idx ? desktop.visible[(desktop.pageNo-1)*desktop.pageSize+idx] : ""
}

desktop_load_row(row,rebuild := 1)
{
	global desktop,current_game
	if(!IsObject(row) || desktop_busy())
		return 0
	if(!FileExist(row.path))
	{
		statubar_txt("文件已移动或删除，请通过 File 重新添加。")
		return 0
	}
	if(rebuild)
		desktop_build_queue()
	desktop.loading:=1
	if(!row.midi && current_game!=row.game)
	{
		idx:=row.game="genshin" ? 2 : row.game="sky" ? 3 : 1
		GuiControl,main:Choose,game_select,%idx%
		Gosub,func_game_select
	}
	ok:=score_load_file(row.path)
	desktop.loading:=0
	return ok
}

desktop_step_song(direction)
{
	global desktop
	if(desktop_busy())
		return
	if(!desktop.queue.Length())
		desktop_build_queue()
	row:=desktop_queue_next(desktop.queue,desktop.currentPath,direction,desktop.rows)
	if(IsObject(row))
		return desktop_load_row(row,0)
	statubar_txt("队列中没有可用曲目，请通过 File 添加曲目。")
}

; Queue identity is independent from the recent-open ordering and pagination.
desktop_queue_next(queue,currentPath,direction,rows)
{
	count:=queue.Length(),idx:=0
	if(!count)
	{
		return ""
	}
	for i,row in queue
		if(row.path=currentPath)
			idx:=i
	if(!idx)
		idx:=direction>0 ? 0 : 1
	Loop,%count%
	{
		idx:=Mod(idx-1+direction+count,count)+1
		row:=queue[idx]
		if(!FileExist(row.path))
			continue
		for _,candidate in rows
			if(candidate.key=row.key)
				return row
	}
	return ""
}

desktop_library_self_test()
{
	global desktop,txt_list_settings_override,current_game,txt_list_game,txt_list_paths,txt_list_index
	savedDesktop:=desktop,savedOverride:=txt_list_settings_override,savedGame:=current_game
	savedListGame:=txt_list_game,savedPaths:=txt_list_paths,savedIndex:=txt_list_index
	testDir:=A_Temp "\domiso_desktop_queue_" DllCall("GetCurrentProcessId") "_" A_TickCount
	FileCreateDir,%testDir%
	txt_list_settings_override:=testDir "\settings.ini",current_game:="genshin",txt_list_game:="genshin"
	desktop:={controls:{},rows:[],visible:[],queue:[],recent:[],pageNo:1,pageSize:2,query:"",gameFilter:1,sort:2,currentPath:"",loading:0}
	failed:="",expected:=[]
	Loop,5
	{
		path:=testDir "\song" A_Index ".txt"
		FileAppend,% "1=C`nbpm=120`n1 2 3`n",%path%,UTF-8
		desktop_library_add_path(path,"genshin")
		expected.Push(path)
	}
	desktop_library_refresh(),desktop_build_queue()
	if(desktop.visible.Length()!=5 || desktop.queue.Length()!=5)
		failed.="queue must span all pages; "
	desktop.currentPath:=expected[1]
	Loop,11
	{
		row:=desktop_queue_next(desktop.queue,desktop.currentPath,1,desktop.rows)
		want:=expected[Mod(A_Index,5)+1]
		if(!IsObject(row) || row.path!=want)
			failed.="next iteration " A_Index "; "
		desktop.loading:=1
		desktop_song_loaded(row.path)
		desktop.loading:=0
	}
	row:=desktop_queue_next(desktop.queue,expected[1],-1,desktop.rows)
	if(row.path!=expected[5])
		failed.="previous wrap; "
	; Re-sort by recent, rebuild only on explicit filter/sort action.
	desktop.sort:=1,desktop.query:="song",desktop_library_refresh()
	row:=desktop_queue_next(desktop.queue,expected[1],1,desktop.rows)
	if(row.path!=expected[2])
		failed.="recent mutated frozen queue; "
	desktop.query:="song3",desktop_library_refresh(),desktop_build_queue()
	if(desktop.queue.Length()!=1 || desktop_queue_next(desktop.queue,expected[3],1,desktop.rows).path!=expected[3])
		failed.="filtered queue; "
	desktop.query:="",desktop.sort:=2,desktop_library_refresh(),desktop_build_queue()
	desktop_remove_rows([desktop.rows[2]])
	row:=desktop_queue_next(desktop.queue,expected[1],1,desktop.rows)
	if(row.path!=expected[3])
		failed.="removed row not skipped; "
	FileDelete,% expected[3]
	row:=desktop_queue_next(desktop.queue,expected[1],1,desktop.rows)
	if(row.path!=expected[4])
		failed.="missing file not skipped; "
	; Only the uniquely created temp directory is cleaned up.
	FileRemoveDir,%testDir%,1
	desktop:=savedDesktop,txt_list_settings_override:=savedOverride,current_game:=savedGame
	txt_list_game:=savedListGame,txt_list_paths:=savedPaths,txt_list_index:=savedIndex
	FileAppend,% (failed="" ? "PASS: desktop library frozen queue (11 next, previous, recent, filter, remove, missing)" : "FAIL: desktop library " failed) "`n",*
	return failed=""
}

desktop_hud_state_changed(enabled)
{
	desktop_refresh_state(1)
}

; Called only by the explicit isolated --ui-test startup path.
desktop_ui_self_test()
{
	global desktop,ui,gui_id,current_game,score_output_muted,voice_active_mode,game_hud,hMidiConvertGui
	Loop,5
	{
		path:=A_WorkingDir "\练习曲 " Format("{:02}",A_Index) ".txt"
		FileAppend,% "1=C`nbpm=120`n; Voice A`n1 2 3 4 5 6 7 +1`n",%path%,UTF-8
		desktop_library_add_path(path,current_game)
	}
	score_load_file(A_WorkingDir "\练习曲 01.txt")
	desktop_library_refresh()
	SendMessage,0x146,0,0,,% "ahk_id " desktop.controls.instrument_select.hwnd
	instrumentCount:=ErrorLevel
	failures:=instrumentCount=128 ? "" : "instrument count " instrumentCount "`n"
	for _,page in ["play","library","settings","encryption"]
	{
		desktop_show_page(page)
		for name,c in desktop.controls
		{
			if(c.external)
				continue
			if(c.page!="" && c.page!=page)
				continue
			if(c.type="DropDownList")
				continue
			GuiControlGet,pos,main:Pos,% c.hwnd
			if(posX<0 || posY<0 || posX+posW>ui.size.w+2 || posY+posH>ui.size.h+2)
				failures.=page ": " name " outside " posX "," posY "," posW "," posH "`n"
		}
	}
	desktop_show_page("play")
	DllCall("SendMessage","Ptr",desktop.controls.libraryNav.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
	Sleep,100
	nativeClickPage:=desktop.page
	if(nativeClickPage!="library")
		failures.="native library button click did not navigate; "
	Loop,7
	{
		DllCall("SendMessage","Ptr",desktop.controls.nextSong.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
		Sleep,30
		want:=A_WorkingDir "\练习曲 " Format("{:02}",Mod(A_Index,5)+1) ".txt"
		if(desktop.currentPath!=want)
			failures.="native next " A_Index "; "
	}
	want:=desktop.recent[2].path
	DllCall("SendMessage","Ptr",desktop.controls.recent2.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
	Sleep,30
	if(desktop.currentPath!=want || desktop.lastButtonName!="recent2")
		failures.="recent row native click; "
	DllCall("SendMessage","Ptr",desktop.controls.recent1.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
	Sleep,30
	if(desktop.currentPath!=want || desktop.lastButtonName!="recent1")
		failures.="recent first row native click; "
	voice_set_target("melody","ui-test")
	for _,name in ["muteButton","voiceButton"]
	{
		DllCall("SendMessage","Ptr",desktop.controls[name].hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
		Sleep,30
		if(name="muteButton" ? !score_output_muted : voice_active_mode="full")
			failures.=name " native enable; "
		DllCall("SendMessage","Ptr",desktop.controls[name].hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
		Sleep,30
		if(name="muteButton" ? score_output_muted : voice_active_mode!="full")
			failures.=name " native disable; "
	}
	DllCall("SendMessage","Ptr",desktop.controls.scoreLabel.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
	Sleep,30
	if(desktop.scoreExpanded)
		failures.="score collapse; "
	DllCall("SendMessage","Ptr",desktop.controls.scoreLabel.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
	Sleep,30
	DllCall("SendMessage","Ptr",desktop.controls.settingsNav.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
	Sleep,30
	if(desktop.page!="settings")
		failures.="settings native click; "
	Loop,2
	{
		DllCall("SendMessage","Ptr",desktop.controls.desktop_hud.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
		Sleep,30
		if(game_hud.enabled!=(A_Index=1))
			failures.="HUD state " A_Index "; "
	}
	DllCall("SendMessage","Ptr",desktop.controls.midiNav.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
	Sleep,50
	if(!hMidiConvertGui || !DllCall("IsWindow","Ptr",hMidiConvertGui))
		failures.="MIDI native click; "
	else
		DllCall("SendMessage","Ptr",hMidiConvertGui,"UInt",0x10,"Ptr",0,"Ptr",0)
	score_load_file(A_WorkingDir "\练习曲 01.txt")
	desktop_show_page("play")
	for _,uiArg in A_Args
		if(RegExMatch(uiArg,"^--ui-test-page=(play|library|settings|encryption|midi)$",pageMatch))
		{
			if(pageMatch1="midi")
				midi_convert_show()
			else
				desktop_show_page(pageMatch1)
		}
	FileAppend,% (failures="" ? "PASS: desktop native layout; four pages; 128 MIDI instruments; native clicks for library/settings/collapse/7 next/recent rows/F5/F6/HUD/MIDI" : "FAIL:`n" failures) "`nclient=" ui.size.w "x" ui.size.h "`n",% A_WorkingDir "\ui-layout-check.txt",UTF-8
	for _,uiArg in A_Args
		if(uiArg="--ui-test-page=file")
			DllCall("SendMessage","Ptr",desktop.controls.fileNav.hwnd,"UInt",0xF5,"Ptr",0,"Ptr",0)
}

desktop_row_exists(row)
{
	global desktop
	for _,candidate in desktop.rows
		if(candidate.key=row.key)
			return 1
	return 0
}

desktop_recent_load()
{
	global desktop
	ini:=txt_list_ini_path()
	Loop,4
	{
		IniRead,path,%ini%,desktop_recent,% "item" A_Index,
		if(path!="" && FileExist(path))
			desktop.recent.Push({path:path})
	}
}

desktop_recent_touch(path)
{
	global desktop
	result:=[{path:path}]
	for _,row in desktop.recent
		if(row.path!=path && result.Length()<4)
			result.Push(row)
	desktop.recent:=result
	ini:=txt_list_ini_path()
	IniDelete,%ini%,desktop_recent
	for i,row in result
		IniWrite,% row.path,%ini%,desktop_recent,% "item" i
}

desktop_recent_render()
{
	global desktop
	Loop,4
	{
		row:=desktop.recent[A_Index],control:="recent" A_Index
		if(IsObject(row))
		{
			SplitPath,% row.path,,,,name
			GuiControl,main:,%control%,%name%
			desktop.controls[control].text:=name
			GuiControl,main:Show,%control%
		}
		else
			GuiControl,main:Hide,%control%
	}
}

desktop_remove_rows(rows)
{
	global desktop,txt_list_game,txt_list_paths,txt_list_index
	for _,game in ["genshin","sky","yihuan"]
	{
		profile:=txt_list_read_profile(game),kept:=[]
		for _,path in profile.paths
		{
			remove:=0
			for _,r in rows
				if(r.path=path && (r.midi || r.game=game))
					remove:=1
			if(!remove)
				kept.Push(path)
		}
		if(kept.Length()!=profile.paths.Length())
		{
			profile.paths:=kept,profile.index:=Min(profile.index,kept.Length())
			txt_list_write_profile(game,profile)
			if(txt_list_game=game)
				txt_list_paths:=kept,txt_list_index:=profile.index
		}
	}
	desktop_library_refresh()
}

desktop_open_encryption()
{
	global sheet_mode,desktop
	if(desktop_busy())
	{
		statubar_txt("请先停止演奏或试听，再导出乐谱。")
		return
	}
	if(sheet_mode="midi")
	{
		if(desktop.midiStatus="ready" && IsFunc("midi_direct_export_for_encryption"))
			Func("midi_direct_export_for_encryption").Call()
		else
			statubar_txt("请等待 MIDI 准备完成。")
		return
	}
	if(sheet_mode="cipher")
	{
		statubar_txt("DMS 正文已保护，不能从加密文件再次导出。")
		return
	}
	GuiControlGet,source,main:,editer
	parts:=dms_parser(source)
	GuiControl,main:,encryptionPublic,% parts[1]
	GuiControl,main:,encryptionScore,% parts[2]
	desktop_show_page("encryption")
}

desktop_midi_export_ready(text)
{
	GuiControl,main:,encryptionPublic,% desktop_song_title()
	GuiControl,main:,encryptionScore,%text%
	desktop_show_page("encryption")
	statubar_txt("MIDI 乐谱已准备，可选择导出 DMS。")
}

desktop_handlers(action := "")
{
	global
	if(action!="")
		Gosub,%action%
	return
	desktop_custom_button:
	if(!desktop.ready || A_EventInfo!=0)
		return
	desktopAction:=desktop.controls[A_GuiControl].action
	if(desktopAction!="")
		Gosub,%desktopAction%
	return
	desktop_state_tick:
	desktop_refresh_state()
	return
	mainGuiSize:
	if(A_EventInfo!=1)
		desktop_layout(A_GuiWidth,A_GuiHeight)
	return
	mainGuiClose:
	desktop_close:
	Gui,main:Hide
	return
	mainGuiEscape:
	; Escape never closes the main player or the in-game HUD.
	return
	desktop_minimize:
	Gui,main:Minimize
	return
	desktop_show_library:
	desktop_show_page("library")
	return
	desktop_show_play:
	desktop_show_page("play")
	return
	desktop_score_toggle:
	desktop.scoreExpanded:=!desktop.scoreExpanded
	desktop_refresh_state(1)
	return
	desktop_show_settings:
	desktop_show_page("settings")
	return
	desktop_show_encryption:
	desktop_open_encryption()
	return
	desktop_advanced:
	setup_gui_show()
	return
	desktop_more:
	Menu,DesktopMore,Add,设置,desktop_show_settings
	Menu,DesktopMore,Add,打开游戏目录,gamefolder
	Menu,DesktopMore,Add,打开软件目录,projectfolder
	Menu,DesktopMore,Add,更新记录,changesfile
	Menu,DesktopMore,Add,退出 Domiso,func_btn_exit
	Menu,DesktopMore,Show
	return
	desktop_filter_changed:
	GuiControlGet,desktopQuery,main:,librarySearch
	GuiControlGet,desktopGameFilter,main:,libraryGame
	GuiControlGet,desktopSortMode,main:,librarySort
	desktop.query:=Trim(desktopQuery),desktop.gameFilter:=desktopGameFilter,desktop.sort:=desktopSortMode,desktop.pageNo:=1
	SetTimer,desktop_apply_filter,-150
	return
	desktop_apply_filter:
	desktop_library_refresh()
	desktop_build_queue()
	return
	desktop_page_prev:
	desktop.pageNo:=Max(1,desktop.pageNo-1)
	desktop_library_refresh()
	return
	desktop_page_next:
	desktop.pageNo+=1
	desktop_library_refresh()
	return
	desktop_library_event:
	if(A_GuiEvent="DoubleClick" && A_EventInfo>0)
		desktop_load_row(desktop_library_selected())
	else if(A_GuiEvent="ColClick")
	{
		desktop.sort:=A_EventInfo=3 ? 3 : 2
		GuiControl,main:Choose,librarySort,% desktop.sort
		desktop_library_refresh()
		desktop_build_queue()
	}
	return
	desktop_library_open:
	desktop_load_row(desktop_library_selected())
	return
	desktop_previous_song:
	desktop_step_song(-1)
	return
	desktop_next_song:
	desktop_step_song(1)
	return
	desktop_recent:
	desktopRecentIndex:=SubStr(desktop.lastButtonName,7)+0
	desktopRecentRow:=desktop.recent[desktopRecentIndex]
	if(IsObject(desktopRecentRow))
	{
		for _,desktopRow in desktop.rows
			if(desktopRow.path=desktopRecentRow.path)
			{
				desktop_load_row(desktopRow)
				break
			}
	}
	return
	desktop_library_add:
	FileSelectFile,desktopFiles,M3,% txt_list_current_dir(),添加到我的曲库,音乐与乐谱 (*.mid; *.midi; *.txt; *.dms)
	if(desktopFiles="")
		return
	desktopAdded:=0
	for _,desktopPath in txt_list_parse_file_selection(desktopFiles)
		desktopAdded+=desktop_library_add_path(desktopPath,txt_list_guess_game(desktopPath,current_game))
	desktop_library_refresh()
	desktop_build_queue()
	statubar_txt("已添加 " desktopAdded " 首曲目。选中后按 F9 开始。")
	return
	desktop_library_folder:
	FileSelectFolder,desktopFolder,% "*" txt_list_current_dir(),3,添加文件夹中的 MIDI / TXT / DMS
	if(desktopFolder="")
		return
	desktopAdded:=0
	Loop,Files,% desktopFolder "\*.*",FR
		if(RegExMatch(A_LoopFileExt,"i)^(mid|midi|txt|dms)$"))
			desktopAdded+=desktop_library_add_path(A_LoopFileFullPath,txt_list_guess_game(A_LoopFileFullPath,current_game))
	txt_list_set_last_dir(desktopFolder)
	desktop_library_refresh()
	desktop_build_queue()
	statubar_txt("已添加 " desktopAdded " 首曲目。")
	return
	desktop_library_remove:
	desktopRow:=desktop_library_selected()
	if(IsObject(desktopRow))
		desktop_remove_rows([desktopRow])
	return
	desktop_library_clear:
	if(desktop.visible.Length())
	{
		MsgBox,0x4124,清空曲库索引,% "从曲库移除筛选出的 " desktop.visible.Length() " 首曲目？源文件会保留。"
		IfMsgBox,Yes
			desktop_remove_rows(desktop.visible.Clone())
	}
	return
	desktop_hud_changed:
	desktopHudChoice:=!game_hud.enabled
	if(IsFunc("game_hud_setenabled"))
		Func("game_hud_setenabled").Call(desktopHudChoice)
	desktop_refresh_state(1)
	return
	desktop_follow:
	ensemble_toggle()
	desktop_refresh_state(1)
	return
	desktop_f4_calibration:
	if(IsFunc("f4_calibration_show"))
		Func("f4_calibration_show").Call()
	return
	desktop_recipe_changed:
	GuiControlGet,desktopRecipeChoice,main:,desktop_recipe
	if(!desktop_busy() && desktopRecipeChoice!="" && IsFunc("midi_direct_select_recipe"))
		Func("midi_direct_select_recipe").Call(desktopRecipeChoice)
	return
	desktop_recipe_default:
	GuiControlGet,desktopRecipeChoice,main:,desktop_recipe
	if(!desktop_busy() && desktopRecipeChoice!="" && IsFunc("midi_direct_set_default_recipe"))
		Func("midi_direct_set_default_recipe").Call(desktopRecipeChoice)
	return
	desktop_midi_retry:
	if(!desktop_busy() && IsFunc("midi_direct_retry"))
		Func("midi_direct_retry").Call()
	return
	desktop_transport:
	if(isBtn1Paused || isBtn1Playing || isBtn2Playing || isBtn2Paused)
		playback_toggle_pause()
	else
		Gosub,func_btn_play
	desktop_refresh_state(1)
	return
	desktop_stop:
	playback_stop_all()
	desktop_refresh_state(1)
	return
	desktop_encryption_export:
	GuiControlGet,desktopPublic,main:,encryptionPublic
	GuiControlGet,desktopScore,main:,encryptionScore
	if(Trim(desktopScore)="")
	{
		statubar_txt("请先填写乐谱正文。")
		return
	}
	FileSelectFile,desktopExport,S16,% desktop_song_title() ".dms",导出 DMS,Domiso 加密乐谱 (*.dms)
	if(desktopExport="")
		return
	if(!RegExMatch(desktopExport,"i)\.dms$"))
		desktopExport.=".dms"
	desktopResult:=Encrypt_dms_enc(desktopPublic "`r`n======`r`n" desktopScore,desktopExport)
	if(desktopResult!="")
		statubar_txt("已导出：" desktopResult)
	return
}

statubar_txt(txt)
{
	GuiControl,main:,desktopStatus,%txt%
}
btn1update()
{
	desktop_refresh_state(1)
}
btn2update()
{
	desktop_refresh_state(1)
}
score_output_mute_update_button(hover := 0)
{
	desktop_refresh_state(1)
}
voice_switch_update_button(hover := 0)
{
	desktop_refresh_state(1)
}
struggle_update_button()
{
	desktop_refresh_state(1)
}
chord_humanize_update_button()
{
	desktop_refresh_state(1)
}
voice_target_update_control()
{
	global voice_target_mode
	idx:=voice_target_mode="melody" ? 1 : voice_target_mode="harmony" ? 2 : voice_target_mode="bass" ? 3 : 4
	GuiControl,main:Choose,voice_target_select,%idx%
}
MouseUp(wParam,lParam,msg,hwnd)
{
	global playback_slider_dragging,playback_pending_seek_ms
	if(playback_slider_dragging)
	{
		playback_slider_dragging:=0
		playback_apply_seek(playback_pending_seek_ms)
	}
}
MouseDown(wParam,lParam,msg,hwnd)
{
	global hPlaybackSlider,playback_slider_dragging,playback_pending_seek_ms,playback_slider_internal
	if(hwnd!=hPlaybackSlider)
		return
	x:=lParam & 0xFFFF
	WinGetPos,,,w,,ahk_id %hwnd%
	SendMessage,0x041C,0,0,,ahk_id %hwnd%
	thumb:=ErrorLevel
	if(thumb<=0 || thumb>=w)
		thumb:=18
	GuiControlGet,val,main:,playback_slider
	if(Abs(x-(thumb/2+val/1000.0*(w-thumb)))<=Max(6,thumb/2))
	{
		playback_slider_dragging:=1
		return
	}
	ratio:=Max(0,Min(1,(x-thumb/2)/Max(1,w-thumb)))
	playback_slider_internal:=1
	GuiControl,main:,playback_slider,% Round(ratio*1000)
	playback_slider_internal:=0
	playback_pending_seek_ms:=playback_slider_to_ms(Round(ratio*1000))
	playback_slider_dragging:=0
	playback_apply_seek(playback_pending_seek_ms)
	return 0
}

desktop_draw_card(name,width,height)
{
	global desktop
	if(!desktop.controls.HasKey(name))
		return
	c:=desktop.controls[name],w:=Round(width*desktop.scale),h:=Round(height*desktop.scale)
	if(c.HasKey("paintSize") && c.paintSize=w "x" h)
		return
	bmp:=Gdip_CreateBitmap(w,h),g:=Gdip_GraphicsFromImage(bmp)
	Gdip_SetSmoothingMode(g,4),Gdip_GraphicsClear(g,0xFFFFFFFF)
	brush:=Gdip_BrushCreateSolid(0xFFF5F5F7)
	Gdip_FillRoundedRectangle(g,brush,0,0,w,h,10*desktop.scale)
	Gdip_DeleteBrush(brush)
	hBitmap:=Gdip_CreateHBITMAPFromBitmap(bmp)
	old:=SetImage(c.hwnd,hBitmap)
	c.bitmap:=hBitmap,c.paintSize:=w "x" h
	Gdip_DeleteGraphics(g),Gdip_DisposeImage(bmp)
}

desktop_apply_button_styles()
{
	global desktop
	for hwnd,name in desktop.buttonNames
	{
		if(!DllCall("IsWindow","Ptr",hwnd))
			continue
		style:=DllCall("GetWindowLong","Ptr",hwnd,"Int",-16,"UInt")
		if((style & 15)!=11)
		{
			DllCall("SetWindowLong","Ptr",hwnd,"Int",-16,"UInt",(style & ~15) | 11)
		}
		DllCall("InvalidateRect","Ptr",hwnd,"Ptr",0,"Int",1)
	}
}

desktop_button_proc(hwnd,message,wParam,lParam)
{
	global desktop
	name:=desktop.buttonNames[hwnd]
	old:=desktop.controls[name].oldProc
	; AHK uses BM_SETSTYLE for default/focus bookkeeping. Preserve owner drawing
	; while allowing normal button accessibility, hit testing and keyboard input.
	if(message=0xF4)
		wParam:=(wParam & ~15) | 11
	else if(message=0x7C && (wParam & 0xFFFFFFFF)=0xFFFFFFF0)
	{
		style:=NumGet(lParam+0,4,"UInt")
		NumPut((style & ~15) | 11,lParam+0,4,"UInt")
	}
	result:=DllCall("CallWindowProc","Ptr",old,"Ptr",hwnd,"UInt",message,"Ptr",wParam,"Ptr",lParam,"Ptr")
	if(message=0x82)
	{
		desktop.buttonNames.Delete(hwnd)
		if(desktop.controls[name].external)
			desktop.controls.Delete(name)
	}
	return result
}

desktop_button_command(wParam,lParam,message,parent)
{
	global desktop,gui_id
	if(!desktop.ready || parent!=gui_id || (wParam>>16)!=0 || !desktop.buttonNames.HasKey(lParam+0))
		return
	name:=desktop.buttonNames[lParam+0],action:=desktop.controls[name].action
	if(action="")
		return 0
	desktop.lastButtonName:=name
	Gui,main:Default
	WinExist("ahk_id " gui_id)
	desktop_handlers(action)
	return 0
}

; Owner-drawn BUTTON controls preserve real click handlers, focus and UIA names.
; DRAWITEMSTRUCT is read with pointer-size-aware offsets for x86 and x64 builds.
desktop_draw_button(wParam,lParam,msg := 0,parent := 0)
{
	global desktop,score_output_muted,voice_active_mode,voice_pending_mode,struggle_enabled,chord_humanize_enabled,game_hud
	Critical
	if(!IsObject(desktop) || NumGet(lParam+0,0,"UInt")!=4)
		return
	desktop.drawCount:=desktop.drawCount+1
	ptrOffset:=A_PtrSize=8 ? 24 : 20
	hwnd:=NumGet(lParam+0,ptrOffset,"Ptr")
	if(!desktop.buttonNames.HasKey(hwnd))
		return
	hdc:=NumGet(lParam+0,ptrOffset+A_PtrSize,"Ptr"),rectOffset:=ptrOffset+2*A_PtrSize
	w:=NumGet(lParam+0,rectOffset+8,"Int")-NumGet(lParam+0,rectOffset,"Int")
	h:=NumGet(lParam+0,rectOffset+12,"Int")-NumGet(lParam+0,rectOffset+4,"Int")
	itemState:=NumGet(lParam+0,16,"UInt"),name:=desktop.buttonNames[hwnd],s:=desktop.controls[name].paintScale ? desktop.controls[name].paintScale : desktop.scale
	if(w<1 || h<1)
		return 1
	label:=desktop.controls[name].text
	isSide:=name="brand" || name="recentLabel" || InStr(name,"Nav") || RegExMatch(name,"^recent[1-4]$")
	bg:=isSide ? 0xFFF4F4F6 : 0xFFFFFFFF,ink:=0xFF232427,muted:=0xFF707077
	selected:=(name="libraryNav" && desktop.page="library") || (name="playNav" && desktop.page="play") || (name="settingsNav" && desktop.page="settings") || (name="encryptionNav" && desktop.page="encryption")
	pressed:=itemState & 1,disabled:=itemState & 4
	g:=Gdip_GraphicsFromHDC(hdc)
	Gdip_SetSmoothingMode(g,4),Gdip_SetTextRenderingHint(g,4)
	brush:=Gdip_BrushCreateSolid(bg),Gdip_FillRectangle(g,brush,0,0,w,h),Gdip_DeleteBrush(brush)
	primary:=name="playButton" || name="encryptionExport" || InStr(name,"midi_convert_start_button") || (desktop.controls[name].external && label="保存")
	if(selected || pressed || primary)
	{
		fill:=primary ? (disabled ? 0xFFB3D4F6 : 0xFF0073EC) : selected ? 0xFFE4EDF9 : 0xFFF0F0F4
		brush:=Gdip_BrushCreateSolid(fill),Gdip_FillRoundedRectangle(g,brush,1*s,1*s,w-2*s,h-2*s,8*s),Gdip_DeleteBrush(brush)
		if(primary)
			ink:=0xFFFFFFFF,muted:=ink
		else if(selected)
			ink:=0xFF006CDD
	}
	if(disabled && !primary)
		ink:=0xFFB2B2B8,muted:=ink
	if(name="muteButton" || name="voiceButton" || name="humanButton" || name="chordButton" || name="desktop_hud")
	{
		mode:=voice_pending_mode!="" ? voice_pending_mode : voice_active_mode
		on:=name="desktop_hud" ? game_hud.enabled : name="muteButton" ? score_output_muted : name="voiceButton" ? mode!="full" : name="humanButton" ? struggle_enabled : chord_humanize_enabled
		text:=name="desktop_hud" ? "游戏内 Domiso UI" : name="muteButton" ? "输出静音" : name="voiceButton" ? "分声部" : name="humanButton" ? "真人演奏" : "和弦人性化"
		key:=name="desktop_hud" ? "F10" : name="muteButton" ? "F5" : name="voiceButton" ? "F6" : name="humanButton" ? "F11" : "F12"
		desktop_paint_text(g,text,0,0,w-90*s,h,12*s,ink,"Near")
		desktop_paint_text(g,key,w-90*s,0,34*s,h,11*s,muted,"Center")
		trackX:=w-36*s,trackY:=(h-20*s)/2
		brush:=Gdip_BrushCreateSolid(on ? 0xFF248253 : 0xFFC9C9CE)
		Gdip_FillRoundedRectangle(g,brush,trackX,trackY,34*s,20*s,10*s),Gdip_DeleteBrush(brush)
		brush:=Gdip_BrushCreateSolid(0xFFFFFFFF)
		Gdip_FillEllipse(g,brush,trackX+(on ? 16 : 2)*s,trackY+2*s,16*s,16*s),Gdip_DeleteBrush(brush)
	}
	else if(name="brand")
	{
		desktop_draw_icon(g,"music",1*s,(h-19*s)/2,s,0xFF0073EC)
		desktop_paint_text(g,"Domiso",30*s,0,w-30*s,h,18*s,ink,"Near")
	}
	else if(name="recentLabel")
		desktop_paint_text(g,label,0,0,w,h,11*s,muted,"Near")
	else if(isSide)
	{
		icon:=name="libraryNav" ? "library" : name="settingsNav" ? "settings" : name="fileNav" ? "folder" : name="encryptionNav" ? "lock" : "music"
		desktop_draw_icon(g,icon,12*s,(h-17*s)/2,s,selected ? ink : muted)
		if(name="fileNav")
			label:="File"
		else if(name="midiNav")
			label:="MIDI"
		else if(name="encryptionNav")
			label:="Encryption"
		desktop_paint_text(g,label,38*s,0,w-48*s,h,13*s,ink,"Near")
	}
	else if(name="scoreLabel")
	{
		desktop_paint_text(g,label,0,0,w-30*s,h,12*s,muted,"Near")
		desktop_paint_text(g,desktop.scoreExpanded ? "⌄" : "›",w-25*s,0,20*s,h,16*s,muted,"Center")
	}
	else
		desktop_paint_text(g,label,8*s,0,w-16*s,h,12*s,ink,"Center")
	if(itemState & 16)
	{
		pen:=Gdip_CreatePen(0x440073EC,1*s)
		Gdip_DrawRoundedRectangle(g,pen,2*s,2*s,w-4*s,h-4*s,7*s),Gdip_DeletePen(pen)
	}
	Gdip_DeleteGraphics(g)
	return 1
}

desktop_paint_text(g,text,x,y,w,h,size,color,align := "Near")
{
	options:="x" x " y" y " w" w " h" h " s" size " c" Format("{:08X}",color) " " align " vCenter NoWrap"
	Gdip_TextToGraphics(g,text,options,"Segoe UI",w,h)
}

desktop_draw_icon(g,type,x,y,s,color)
{
	p:=Gdip_CreatePen(color,1.5*s),b:=Gdip_BrushCreateSolid(color)
	if(type="music")
	{
		Gdip_DrawLine(g,p,x+6*s,y+14*s,x+6*s,y+3*s),Gdip_DrawLine(g,p,x+6*s,y+3*s,x+15*s,y+1*s),Gdip_DrawLine(g,p,x+15*s,y+1*s,x+15*s,y+12*s)
		Gdip_FillEllipse(g,b,x+1*s,y+12*s,5*s,4*s),Gdip_FillEllipse(g,b,x+10*s,y+10*s,5*s,4*s)
	}
	else if(type="library")
	{
		Gdip_DrawRoundedRectangle(g,p,x+1*s,y+2*s,5*s,14*s,1*s),Gdip_DrawRoundedRectangle(g,p,x+9*s,y+2*s,5*s,14*s,1*s)
	}
	else if(type="folder")
	{
		Gdip_DrawRoundedRectangle(g,p,x+1*s,y+5*s,16*s,11*s,2*s),Gdip_DrawLine(g,p,x+2*s,y+5*s,x+2*s,y+2*s),Gdip_DrawLine(g,p,x+2*s,y+2*s,x+8*s,y+2*s),Gdip_DrawLine(g,p,x+8*s,y+2*s,x+10*s,y+5*s)
	}
	else if(type="lock")
	{
		Gdip_DrawArc(g,p,x+5*s,y+1*s,8*s,10*s,180,180),Gdip_DrawRoundedRectangle(g,p,x+3*s,y+8*s,12*s,9*s,2*s)
	}
	else
	{
		Gdip_DrawEllipse(g,p,x+2*s,y+2*s,14*s,14*s),Gdip_DrawEllipse(g,p,x+6*s,y+6*s,6*s,6*s)
		Loop,4
		{
			a:=(A_Index-1)*1.5707963
			Gdip_DrawLine(g,p,x+(9+7*Cos(a))*s,y+(9+7*Sin(a))*s,x+(9+10*Cos(a))*s,y+(9+10*Sin(a))*s)
		}
	}
	Gdip_DeletePen(p),Gdip_DeleteBrush(b)
}

desktop_slider_draw(wParam,lParam,message,parent)
{
	global hPlaybackSlider,desktop
	Critical
	if(!hPlaybackSlider || NumGet(lParam+0,0,"Ptr")!=hPlaybackSlider+0)
		return
	if(NumGet(lParam+0,2*A_PtrSize,"Int")!=-12)
		return
	header:=A_PtrSize=8 ? 24 : 12
	stage:=NumGet(lParam+0,header,"UInt")
	if(stage=1)
		return 0x20
	if(stage!=0x10001)
		return
	hdcOffset:=A_PtrSize=8 ? 32 : 16,rectOffset:=hdcOffset+A_PtrSize,itemOffset:=rectOffset+16
	item:=NumGet(lParam+0,itemOffset,"UPtr")
	if(item!=2 && item!=3)
		return 4
	x:=NumGet(lParam+0,rectOffset,"Int"),y:=NumGet(lParam+0,rectOffset+4,"Int")
	w:=NumGet(lParam+0,rectOffset+8,"Int")-x,h:=NumGet(lParam+0,rectOffset+12,"Int")-y
	g:=Gdip_GraphicsFromHDC(NumGet(lParam+0,hdcOffset,"Ptr")),s:=desktop.scale
	Gdip_SetSmoothingMode(g,4)
	if(item=3)
	{
		brush:=Gdip_BrushCreateSolid(0xFFE7E7EB)
		Gdip_FillRoundedRectangle(g,brush,x,y+h/2-1.5*s,w,3*s,1.5*s),Gdip_DeleteBrush(brush)
		value:=DllCall("SendMessage","Ptr",hPlaybackSlider,"UInt",0x400,"Ptr",0,"Ptr",0)
		if(value>0)
		{
			brush:=Gdip_BrushCreateSolid(0xFF0073EC)
			Gdip_FillRoundedRectangle(g,brush,x,y+h/2-1.5*s,w*value/1000,3*s,1.5*s),Gdip_DeleteBrush(brush)
		}
	}
	else
	{
		brush:=Gdip_BrushCreateSolid(0xFF0073EC)
		Gdip_FillEllipse(g,brush,x+w/2-5*s,y+h/2-5*s,10*s,10*s),Gdip_DeleteBrush(brush)
	}
	Gdip_DeleteGraphics(g)
	return 4
}

desktop_style_dialog(guiName,windowHwnd)
{
	global desktop
	if(!IsObject(desktop))
		return
	Gui,%guiName%:Color,FFFFFF,F5F5F7
	WinGet,children,ControlListHwnd,ahk_id %windowHwnd%
	Loop,Parse,children,`n,`r
	{
		hwnd:=A_LoopField+0
		WinGetClass,className,ahk_id %hwnd%
		if(className!="Button")
			continue
		style:=DllCall("GetWindowLong","Ptr",hwnd,"Int",-16,"UInt")
		if((style & 15)!=0 && (style & 15)!=1 && (style & 15)!=11)
			continue
		GuiControlGet,controlName,%guiName%:Name,%hwnd%
		ControlGetText,text,,ahk_id %hwnd%
		name:="dialog_" guiName "_" controlName
		if(!desktop.buttonNames.HasKey(hwnd))
		{
			desktop.buttonNames[hwnd]:=name
			desktop.controls[name]:={hwnd:hwnd,page:"",type:"DialogButton",external:1,text:text,paintScale:A_ScreenDPI/96}
			desktop.controls[name].oldProc:=DllCall(A_PtrSize=8 ? "SetWindowLongPtr" : "SetWindowLong","Ptr",hwnd,"Int",-4,"Ptr",desktop.buttonProc,"Ptr")
			DllCall("uxtheme\SetWindowTheme","Ptr",hwnd,"WStr","","WStr","")
		}
		desktop.controls[name].text:=text
		DllCall("SetWindowLong","Ptr",hwnd,"Int",-16,"UInt",(style & ~15)|11)
		DllCall("InvalidateRect","Ptr",hwnd,"Ptr",0,"Int",1)
	}
	Gui,main:Default
}
