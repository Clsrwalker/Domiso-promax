; Domiso game HUD. AutoHotkey v1.1; uses the bundled lib/Gdip.ahk.
; Four independent, input-transparent layered windows; no hooks/injection into games.
; Playback status sits below the top progress bar, keeping the lower game UI clear.
; Call init after the main GUI, shutdown before the application's GDI+ shutdown.

game_hud_init(configPath := "", startTimer := 1)
{
	global game_hud
	if(IsObject(game_hud) && game_hud.initialized)
		return 1
	if(configPath = "")
		configPath := A_ScriptDir "\setting.ini"
	game_hud := {initialized:0, enabled:1, config:configPath, visible:0
		, surfaces:{}, timer:Func("game_hud_update"), title:"Domiso", lastError:""}
	for key, defaultValue in {enabled:1, margin_x:18, margin_y:12, side_percent:28, opacity:235, scale:100}
	{
		IniRead, value, %configPath%, gamehud, %key%, %defaultValue%
		game_hud[key] := value + 0
	}
	game_hud.enabled := !!game_hud.enabled
	game_hud.margin_x := game_hud_clamp(game_hud.margin_x, 0, 240)
	game_hud.margin_y := game_hud_clamp(game_hud.margin_y, 0, 160)
	game_hud.side_percent := game_hud_clamp(game_hud.side_percent, 15, 70)
	game_hud.opacity := game_hud_clamp(game_hud.opacity, 96, 255)
	game_hud.scale := game_hud_clamp(game_hud.scale, 75, 150)
	game_hud.token := Gdip_Startup()
	if(!game_hud.token)
	{
		game_hud.lastError := "GDI+ startup failed"
		return 0
	}
	game_hud.initialized := 1
	game_hud.timerAllowed := !!startTimer
	game_hud_sync_timer()
	if(startTimer && (game_hud.enabled || game_hud_calibration_busy()))
		game_hud_update()
	return 1
}

game_hud_calibration_busy()
{
	global f4_cal
	return IsObject(f4_cal) && !!f4_cal.busy
}

; Calibration temporarily needs guidance even when the ordinary HUD is disabled.
; Keep that preference untouched, including its persisted INI value.
game_hud_sync_timer()
{
	global game_hud
	callback := game_hud.timer
	running := !!game_hud.timerAllowed && (game_hud.enabled || game_hud_calibration_busy())
	if(running)
		SetTimer, %callback%, 150
	else
		SetTimer, %callback%, Off
	game_hud.timerRunning := running
	return running
}

; The controller calls this after updating start/progress/finish state.
game_hud_calibration_refresh()
{
	global game_hud
	if(!IsObject(game_hud) || !game_hud.initialized)
		return 0
	game_hud_sync_timer()
	game_hud_update()
	return 1
}

game_hud_setenabled(enabled, persist := 1)
{
	global game_hud
	if(!IsObject(game_hud) || !game_hud.initialized)
		if(!game_hud_init())
			return 0
	game_hud.enabled := !!enabled
	if(persist)
		IniWrite, % game_hud.enabled, % game_hud.config, gamehud, enabled
	game_hud_calibration_refresh()
	; Optional main UI synchronization hook, including when F10 changes the value.
	if(IsFunc("desktop_hud_state_changed"))
		Func("desktop_hud_state_changed").Call(game_hud.enabled)
	return game_hud.enabled
}

game_hud_toggle()
{
	global game_hud
	if(!IsObject(game_hud) || !game_hud.initialized)
		if(!game_hud_init())
			return 0
	return game_hud_setenabled(!game_hud.enabled)
}

game_hud_set_song(name)
{
	global game_hud
	if(!IsObject(game_hud))
		return
	name := RegExReplace(name, "[\r\n\t]+", " ")
	game_hud.title := Trim(name) != "" ? Trim(name) : "Domiso"
	game_hud_update()
}

game_hud_shutdown()
{
	global game_hud
	if(!IsObject(game_hud))
		return
	callback := game_hud.timer
	if(IsObject(callback))
		SetTimer, %callback%, Off
	game_hud.initialized := 0
	game_hud.timerRunning := 0
	for _, surface in game_hud.surfaces
	{
		game_hud_release_surface(surface)
		name := surface.name
		Gui, %name%:Destroy
	}
	if(game_hud.token)
		Gdip_Shutdown(game_hud.token)
	game_hud.surfaces := {}
	game_hud.token := 0
	game_hud.visible := 0
}

game_hud_hide()
{
	global game_hud
	if(!IsObject(game_hud))
		return
	for _, surface in game_hud.surfaces
	{
		DllCall("ShowWindow", "Ptr", surface.hwnd, "Int", 0)
		surface.visible := 0
	}
	game_hud.visible := 0
}

game_hud_should_show(enabled, target, foreground, minimized := 0, calibrationBusy := 0)
{
	return (enabled || calibrationBusy) && target && target = foreground && !minimized
}

game_hud_update()
{
	global game_hud
	if(!IsObject(game_hud) || !game_hud.initialized || game_hud.updating)
		return
	; Do not call playback_get_current_ms here: it advances the player's clock.
	; The HUD observes state and never changes playback/focus/pressed keys.
	calibrating := game_hud_calibration_busy()
	if(!game_hud.enabled && !calibrating && game_hud.timerRunning)
		game_hud_sync_timer()
	target := game_profile_window_exist()
	foreground := DllCall("GetForegroundWindow", "Ptr")
	minimized := target ? DllCall("IsIconic", "Ptr", target) : 1
	if(!game_hud_should_show(game_hud.enabled, target, foreground, minimized, calibrating))
	{
		if(game_hud.visible)
			game_hud_hide()
		return
	}
	previousDpi := game_hud_enter_dpi()
	game_hud.updating := 1
	try
	{
		bounds := game_hud_bounds(target)
		if(!IsObject(bounds))
		{
			game_hud_hide()
			return
		}
		layout := game_hud_layout(bounds, game_hud)
		snapshot := game_hud_snapshot()
		for _, id in ["top", "left", "right", "status"]
		{
			if(calibrating && (id="left" || id="right"))
			{
				if(game_hud.surfaces.HasKey(id))
				{
					DllCall("ShowWindow", "Ptr", game_hud.surfaces[id].hwnd, "Int", 0)
					game_hud.surfaces[id].visible := 0
				}
				continue
			}
			if(!game_hud.surfaces.HasKey(id))
				game_hud.surfaces[id] := game_hud_create_surface(id)
			surface := game_hud.surfaces[id]
			box := layout[id]
			if(!game_hud_size_surface(surface, box.w, box.h))
			{
				game_hud.lastError := "HUD surface allocation failed"
				game_hud_hide()
				return
			}
			key := game_hud_panel_key(id, snapshot, layout)
			changed := key != surface.key
			if(changed)
			{
				game_hud_draw_panel(surface.graphics, id, box, layout, snapshot)
				surface.key := key
			}
			if(changed || surface.x != box.x || surface.y != box.y || !surface.visible)
			{
				if(!UpdateLayeredWindow(surface.hwnd, surface.dc, box.x, box.y, box.w, box.h, game_hud.opacity))
				{
					game_hud.lastError := "Layered HUD update failed: " A_LastError
					game_hud_hide()
					return
				}
				surface.x := box.x, surface.y := box.y
			}
			if(!surface.visible)
			{
				if(!game_hud_should_show(game_hud.enabled, target, DllCall("GetForegroundWindow", "Ptr"), 0, game_hud_calibration_busy()))
				{
					game_hud_hide()
					return
				}
				; SW_SHOWNOACTIVATE + SWP_NOACTIVATE. Never WinActivate a HUD.
				DllCall("ShowWindow", "Ptr", surface.hwnd, "Int", 4)
				DllCall("SetWindowPos", "Ptr", surface.hwnd, "Ptr", -1
					, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
				surface.visible := 1
			}
		}
		game_hud.visible := 1
		game_hud.lastError := ""
	}
	finally
	{
		game_hud_leave_dpi(previousDpi)
		game_hud.updating := 0
	}
}

game_hud_enter_dpi()
{
	static proc := DllCall("GetProcAddress", "Ptr", DllCall("GetModuleHandle", "Str", "user32.dll", "Ptr")
		, "AStr", "SetThreadDpiAwarenessContext", "Ptr")
	return proc ? DllCall(proc, "Ptr", -4, "Ptr") : 0
}

game_hud_leave_dpi(previousDpi)
{
	if(previousDpi)
		DllCall("SetThreadDpiAwarenessContext", "Ptr", previousDpi, "Ptr")
}

game_hud_bounds(target)
{
	VarSetCapacity(client, 16, 0), VarSetCapacity(origin, 8, 0)
	if(!DllCall("GetClientRect", "Ptr", target, "Ptr", &client)
	|| !DllCall("ClientToScreen", "Ptr", target, "Ptr", &origin))
		return 0
	x := NumGet(origin, 0, "Int"), y := NumGet(origin, 4, "Int")
	w := NumGet(client, 8, "Int"), h := NumGet(client, 12, "Int")
	monitor := DllCall("MonitorFromWindow", "Ptr", target, "UInt", 2, "Ptr")
	VarSetCapacity(info, 40, 0), NumPut(40, info, 0, "UInt")
	if(!DllCall("GetMonitorInfo", "Ptr", monitor, "Ptr", &info))
		return 0
	left := Max(x, NumGet(info, 20, "Int")), top := Max(y, NumGet(info, 24, "Int"))
	right := Min(x + w, NumGet(info, 28, "Int")), bottom := Min(y + h, NumGet(info, 32, "Int"))
	if(right - left < 320 || bottom - top < 200)
		return 0
	dpiX := 96, dpiY := 96
	try
		DllCall("Shcore\GetDpiForMonitor", "Ptr", monitor, "Int", 0, "UIntP", dpiX, "UIntP", dpiY)
	return {x:left, y:top, w:right-left, h:bottom-top, dpi:Max(96, dpiX)}
}

; Pure layout function, in physical pixels. Tested across small/tall/HiDPI screens.
game_hud_layout(bounds, settings)
{
	w := bounds.w, h := bounds.h
	scale := game_hud_clamp(bounds.dpi / 96.0, 1, 2.5) * settings.scale / 100.0
	; Reduce only as much as needed for usable height/width; all states remain visible.
	scale := Min(scale, h / 500.0, w / 720.0)
	scale := Max(0.55, scale)
	marginX := Min(Round(settings.margin_x * scale), Floor(w * 0.10))
	marginY := Min(Round(settings.margin_y * scale), Floor(h * 0.08))
	centerW := Min(w - marginX*2, Round(460 * scale))
	sideW := Min(Floor((w - marginX*2) / 3), Round(190 * scale))
	topH := Round(60 * scale), statusH := Round(46 * scale), sideH := Round(100 * scale)
	sideY := Max(marginY + topH + statusH + Round(8*scale), Round(h * settings.side_percent / 100.0))
	sideY := Min(sideY, h - marginY - sideH - Round(8*scale))
	return {scale:scale, font:Max(9, Round(14*scale)), smallFont:Max(8, Round(12*scale))
		, titleFont:Max(10, Round(17*scale)), line:Round(27*scale), compact:w<850*scale
		, top:{x:bounds.x+Floor((w-centerW)/2), y:bounds.y+marginY, w:centerW, h:topH}
		, status:{x:bounds.x+Floor((w-centerW)/2), y:bounds.y+marginY+topH, w:centerW, h:statusH}
		, left:{x:bounds.x+marginX, y:bounds.y+sideY, w:sideW, h:sideH}
		, right:{x:bounds.x+w-marginX-sideW, y:bounds.y+sideY, w:sideW, h:sideH}}
}

game_hud_snapshot()
{
	global game_hud, isBtn1Playing, isBtn1Paused, isBtn2Playing, isBtn2Paused, ensemble_active
	global score_output_muted, voice_active_mode, voice_pending_mode, voice_target_mode
	global struggle_enabled, chord_humanize_enabled, playback_total_ms, playback_seek_ms
	global live_playhead_ms, genshin_pause_offset, yihuan_play_speed_percent, live_speed_offset_current_percent
	position := isBtn1Playing ? live_playhead_ms : isBtn1Paused ? genshin_pause_offset : playback_seek_ms
	position := game_hud_clamp(position, 0, Max(0, playback_total_ms))
	voice := voice_active_mode != "" ? voice_active_mode : "full"
	playState := ensemble_active ? "实时跟读" : isBtn1Playing ? "正在演奏" : isBtn1Paused ? "已暂停" : isBtn2Playing ? "正在试听" : isBtn2Paused ? "试听已暂停" : "待播放"
	speed := yihuan_play_speed_percent > 0 ? yihuan_play_speed_percent : 100
	if(isBtn1Playing)
		speed += live_speed_offset_current_percent
	return {title:game_hud.title, position:position, total:Max(0, playback_total_ms)
		, progress:playback_total_ms>0 ? position/playback_total_ms : 0, state:playState
		, playing:!!(isBtn1Playing || isBtn2Playing), paused:!!(isBtn1Paused || isBtn2Paused), follow:!!ensemble_active
		, muted:!!score_output_muted, voice:voice, pending:voice_pending_mode, target:voice_target_mode
		, human:!!struggle_enabled, chord:!!chord_humanize_enabled, speed:Round(speed, 1)
		, calibration:game_hud_calibration_snapshot()}
}

game_hud_calibration_snapshot()
{
	global f4_cal
	if(!game_hud_calibration_busy())
		return {busy:0}
	accepted := Max(0, Floor(f4_cal.acceptedTrials+0))
	required := Max(0, Floor(f4_cal.requiredTrials+0))
	if(required)
		accepted := Min(accepted, required)
	nextKey := Trim(RegExReplace(f4_cal.nextKey, "[\r\n\t]+", " "))
	status := Trim(RegExReplace(f4_cal.status, "[\r\n\t]+", " "))
	detail := Trim(RegExReplace(f4_cal.progress, "[\r\n\t]+", " "))
	return {busy:1, accepted:accepted, required:required, progress:required ? accepted/required : 0
		, title:status!="" ? status : "声音校准", detail:detail
		, prompt:nextKey!="" ? "下一键  " nextKey : "请等待提示", ready:nextKey!=""}
}

game_hud_panel_key(id, data, layout)
{
	key := layout.scale "|" layout[id].w "|" layout[id].h
	cal := data.calibration
	if(IsObject(cal) && cal.busy && (id="top" || id="status"))
		return key "|calibration|" cal.title "|" cal.accepted "|" cal.required "|" cal.prompt "|" cal.detail
	if(id = "top")
		return key "|" data.title "|" Floor(data.position/1000) "|" data.total "|" Round(data.progress*layout.top.w)
	if(id = "left")
		return key "|" data.follow "|" data.muted
	if(id = "right")
		return key "|" data.voice "|" data.pending "|" data.target "|" data.human "|" data.chord
	return key "|" data.state "|" data.speed "|" data.paused "|" data.playing "|" data.follow
}

game_hud_create_surface(id)
{
	name := "DomisoHud_" id
	; WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE; ToolWindow excludes Alt+Tab.
	Gui, %name%:New, -Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x08080020 +Hwndhwnd
	return {name:name, hwnd:hwnd, dc:0, bitmap:0, oldBitmap:0, graphics:0, w:0, h:0, key:"", x:"", y:"", visible:0}
}

game_hud_size_surface(surface, w, h)
{
	if(surface.w = w && surface.h = h && surface.graphics)
		return 1
	game_hud_release_surface(surface)
	surface.dc := CreateCompatibleDC()
	surface.bitmap := CreateDIBSection(w, h, surface.dc)
	if(!surface.dc || !surface.bitmap)
	{
		game_hud_release_surface(surface)
		return 0
	}
	surface.oldBitmap := SelectObject(surface.dc, surface.bitmap)
	surface.graphics := Gdip_GraphicsFromHDC(surface.dc)
	if(!surface.graphics)
	{
		game_hud_release_surface(surface)
		return 0
	}
	Gdip_SetSmoothingMode(surface.graphics, 4)
	Gdip_SetTextRenderingHint(surface.graphics, 4)
	surface.w := w, surface.h := h, surface.key := ""
	return 1
}

game_hud_release_surface(surface)
{
	if(surface.graphics)
		Gdip_DeleteGraphics(surface.graphics)
	if(surface.dc && surface.oldBitmap)
		SelectObject(surface.dc, surface.oldBitmap)
	if(surface.bitmap)
		DeleteObject(surface.bitmap)
	if(surface.dc)
		DeleteDC(surface.dc)
	surface.graphics := 0, surface.bitmap := 0, surface.dc := 0, surface.oldBitmap := 0
	surface.w := 0, surface.h := 0, surface.key := ""
}

game_hud_draw_panel(graphics, id, box, layout, data)
{
	Gdip_GraphicsClear(graphics, 0x00000000)
	Gdip_SetTextRenderingHint(graphics, 4)
	s := layout.scale, font := layout.font, small := layout.smallFont, line := layout.line
	cal := data.calibration
	if(IsObject(cal) && cal.busy && (id="top" || id="status"))
	{
		if(id="top")
		{
			title := cal.title (cal.required ? "   " cal.accepted " / " cal.required : "")
			game_hud_text(graphics, title, box.w, 2*s, small, "Center", "CCD7DBE4")
			game_hud_text(graphics, cal.prompt, box.w, 23*s, layout.titleFont, "Center", cal.ready ? "FF9DDEC4" : "FFF5F6F8")
			barW := Min(box.w-Round(28*s), Round(260*s)), barX := (box.w-barW)/2
			game_hud_fill(graphics, 0x557A8290, barX, 52*s, barW, Max(2, 2*s))
			if(cal.progress > 0)
				game_hud_fill(graphics, 0xE09DDEC4, barX, 52*s, Max(1, barW*cal.progress), Max(2, 2*s))
		}
		else
		{
			game_hud_text(graphics, cal.detail, box.w, 2*s, small, "Center", "EEF5F6F8")
			game_hud_text(graphics, "只弹自己的乐器   ·   F8 停止", box.w, 24*s, Max(8, Round(11*s)), "Center", "BBD7DBE4")
		}
		return
	}
	if(id = "top")
	{
		game_hud_text(graphics, data.title, box.w, 2*s, layout.titleFont, "Center", "FFF5F6F8")
		game_hud_text(graphics, game_hud_time(data.position) "  /  " game_hud_time(data.total)
			, box.w, 28*s, small, "Center", "CCD7DBE4")
		barW := Min(box.w-Round(28*s), Round(260*s)), barX := (box.w-barW)/2
		game_hud_fill(graphics, 0x557A8290, barX, 52*s, barW, Max(2, 2*s))
		if(data.progress > 0)
			game_hud_fill(graphics, 0xE0F3F5F8, barX, 52*s, Max(1, barW*data.progress), Max(2, 2*s))
		return
	}
	if(id = "left")
	{
		game_hud_text(graphics, "F4  跟读  " (data.follow ? "开" : "关"), box.w, 2*s, font, "Left", data.follow ? "FF9DDEC4" : "D0D9DCE4")
		game_hud_text(graphics, "F5  静音  " (data.muted ? "开" : "关"), box.w, 2*s+line, font, "Left", data.muted ? "FFF0CC90" : "D0D9DCE4")
		return
	}
	if(id = "right")
	{
		voiceText := "F6  " (data.voice="full" ? "声部  关" : game_hud_voice_label(data.voice) "  开")
		if(data.pending != "")
			voiceText := "F6  → " game_hud_voice_label(data.pending)
		game_hud_text(graphics, voiceText, box.w, 2*s, font, "Right", data.voice="full" ? "D0D9DCE4" : "FF9DDEC4")
		game_hud_text(graphics, "F11  真人  " (data.human ? "开" : "关"), box.w, 2*s+line, font, "Right", data.human ? "FF9DDEC4" : "D0D9DCE4")
		game_hud_text(graphics, "F12  和弦  " (data.chord ? "开" : "关"), box.w, 2*s+line*2, font, "Right", data.chord ? "FF9DDEC4" : "D0D9DCE4")
		return
	}
	; The two centered lines belong to the progress bar: an 8 px gap above
	; the primary status, then a smaller, quieter shortcut hint underneath.
	game_hud_text(graphics, data.state "   ·   " data.speed "%", box.w, 2*s, Max(9, Round(13*s)), "Center", "EEF5F6F8")
	hint := data.paused ? "F7 继续   F8 停止   F10 隐藏" : data.playing ? "F7 暂停   F8 停止   F10 隐藏" : data.follow ? "F4 结束跟读   F10 隐藏" : "F9 播放   F10 隐藏"
	game_hud_text(graphics, hint, box.w, 24*s, Max(8, Round(11*s)), "Center", "BBD7DBE4")
}

game_hud_text(graphics, text, width, y, size, align, color)
{
	; NoWrap + ellipsis for filenames. Text remains within each narrow edge surface.
	family := Gdip_FontFamilyCreate("Microsoft YaHei UI")
	if(!family)
		family := Gdip_FontFamilyCreate("Segoe UI")
	font := Gdip_FontCreate(family, size, 0)
	format := Gdip_StringFormatCreate(0x5000)
	Gdip_SetStringFormatAlign(format, align="Center" ? 1 : align="Right" ? 2 : 0)
	DllCall("gdiplus\GdipSetStringFormatTrimming", "Ptr", format, "Int", 3)
	brush := Gdip_BrushCreateSolid("0x" color)
	shadowBrush := Gdip_BrushCreateSolid(0xC0000000)
	; A subtle dark shadow provides contrast on both pale and dark game scenes.
	CreateRectF(rect, 3, y+1, width-6, size*1.8)
	Gdip_DrawString(graphics, text, font, format, shadowBrush, rect)
	CreateRectF(rect, 2, y, width-6, size*1.8)
	Gdip_DrawString(graphics, text, font, format, brush, rect)
	Gdip_DeleteBrush(shadowBrush), Gdip_DeleteBrush(brush)
	Gdip_DeleteStringFormat(format), Gdip_DeleteFont(font), Gdip_DeleteFontFamily(family)
}

game_hud_fill(graphics, color, x, y, w, h)
{
	brush := Gdip_BrushCreateSolid(color)
	Gdip_FillRectangle(graphics, brush, x, y, w, h)
	Gdip_DeleteBrush(brush)
}

game_hud_time(ms)
{
	seconds := Floor(Max(0, ms) / 1000)
	return seconds >= 3600 ? Format("{:02}:{:02}:{:02}", Floor(seconds/3600), Floor(Mod(seconds,3600)/60), Mod(seconds,60))
		: Format("{:02}:{:02}", Floor(seconds/60), Mod(seconds,60))
}

game_hud_voice_label(mode)
{
	return mode="melody" ? "旋律" : mode="harmony" ? "和声" : mode="bass" ? "低音" : mode="accompaniment" ? "伴奏" : "全部"
}

game_hud_clamp(value, low, high)
{
	return Max(low, Min(high, value+0))
}
