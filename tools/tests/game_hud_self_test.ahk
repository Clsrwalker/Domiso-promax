#Requires AutoHotkey v1.1.34
#NoEnv
#NoTrayIcon
#SingleInstance Off
SetBatchLines, -1
FileEncoding, UTF-8
OnError(Func("hud_test_unhandled_error"))
#Include %A_ScriptDir%\..\..\Domiso\lib\Gdip.ahk
#Include %A_ScriptDir%\..\..\Domiso\GameHud.ahk

failures := [], assertions := 0
fixtureIni := A_Temp "\domiso-hud-test-" DllCall("GetCurrentProcessId") ".ini"
IniWrite, 0, %fixtureIni%, gamehud, enabled
assert(game_hud_init(fixtureIni, 0), "GDI+ initialization")
assert(!game_hud.enabled, "isolated saved preference loaded")
assert(!game_hud.timerAllowed, "test timer disabled")
assert(!game_hud_should_show(0, 10, 10), "disabled hidden")
assert(!game_hud_should_show(1, 0, 0), "missing game hidden")
assert(!game_hud_should_show(1, 10, 20), "other foreground hidden")
assert(!game_hud_should_show(1, 10, 10, 1), "minimized game hidden")
assert(game_hud_should_show(1, 10, 10, 0), "foreground game visible")
assert(game_hud_should_show(0, 10, 10, 0, 1), "calibration overrides disabled HUD only while active")
assert(!game_hud_should_show(0, 10, 20, 0, 1), "calibration respects foreground target")
assert(!game_hud_should_show(0, 10, 10, 1, 1), "calibration respects minimized target")
assert(!game_hud_should_show(0, 0, 0, 0, 1), "calibration requires target")

settings := {margin_x:18, margin_y:12, side_percent:28, scale:100}
for _, bounds in [{x:0,y:0,w:1920,h:1040,dpi:96}, {x:-1920,y:0,w:1920,h:1040,dpi:144}
	, {x:1920,y:-240,w:2560,h:1400,dpi:192}, {x:100,y:100,w:800,h:520,dpi:96}
	, {x:0,y:0,w:640,h:360,dpi:144}, {x:0,y:0,w:320,h:200,dpi:96}
	, {x:0,y:0,w:3840,h:2080,dpi:240}, {x:0,y:0,w:900,h:1600,dpi:144}]
{
	layout := game_hud_layout(bounds, settings)
	for id, box in layout
	{
		if(!IsObject(box))
			continue
		assert(box.x >= bounds.x && box.y >= bounds.y, "layout origin " bounds.w "x" bounds.h " " id)
		assert(box.x+box.w <= bounds.x+bounds.w && box.y+box.h <= bounds.y+bounds.h, "layout containment " bounds.w "x" bounds.h " " id)
	}
	assert(layout.left.x+layout.left.w < layout.right.x, "open center " bounds.w "x" bounds.h)
	assert(layout.status.y=layout.top.y+layout.top.h && layout.status.x=layout.top.x, "status aligned below progress " bounds.w "x" bounds.h)
	assert(layout.status.y+layout.status.h <= layout.left.y, "header/side separation " bounds.w "x" bounds.h)
}

isBtn1Playing := 1, isBtn1Paused := 0, isBtn2Playing := 0, isBtn2Paused := 0, ensemble_active := 0
score_output_muted := 1, voice_active_mode := "melody", voice_pending_mode := "harmony", voice_target_mode := "melody"
struggle_enabled := 1, chord_humanize_enabled := 0, playback_total_ms := 180000, playback_seek_ms := 0
live_playhead_ms := 62000, genshin_pause_offset := 23000, yihuan_play_speed_percent := 85, live_speed_offset_current_percent := 2
game_hud.title := "晴天 · MIDI"
data := game_hud_snapshot()
assert(data.position=62000 && data.state="正在演奏", "playing position reads passive clock")
assert(data.speed=87, "live speed adjustment displayed")
assert(data.muted=1 && data.voice="melody" && data.pending="harmony" && data.human=1 && data.chord=0, "function key states reflect globals")
isBtn1Playing := 0, isBtn1Paused := 1
paused := game_hud_snapshot()
assert(paused.position=23000 && paused.state="已暂停", "paused position frozen")
assert(paused.speed=85, "paused speed excludes temporary adjustment")
isBtn1Paused := 0, ensemble_active := 1
assert(game_hud_snapshot().state="实时跟读", "F4 state")
ensemble_active := 0
assert(game_hud_snapshot().state="待播放", "stopped HUD persists")
isBtn2Paused := 1, playback_seek_ms := 1200
listenPaused := game_hud_snapshot()
assert(listenPaused.state="试听已暂停" && listenPaused.paused && listenPaused.position=1200, "paused Listen shows pause and resume hint")
isBtn2Paused := 0, isBtn2Playing := 1
assert(game_hud_snapshot().playing && game_hud_snapshot().state="正在试听", "active Listen shows F7 pause hint")
isBtn2Playing := 0
assert(game_hud_time(62000)="01:02" && game_hud_time(3661000)="01:01:01", "time formats")

; Calibration reads only controller fields. It never persists a temporary override.
f4_cal := {busy:1, status:"声音校准进行中", progress:"可以弹下一键", acceptedTrials:7, requiredTrials:42, nextKey:"A"}
calibrationData := game_hud_snapshot()
assert(calibrationData.calibration.busy && calibrationData.calibration.prompt="下一键  A", "calibration exposes current ready key")
assert(calibrationData.calibration.accepted=7 && calibrationData.calibration.required=42, "calibration accepted count preserved")
assert(Abs(calibrationData.calibration.progress-1/6)<0.000001, "calibration progress fraction")
assert(game_hud_calibration_refresh(), "controller refresh accepts initialized HUD")
assert(!game_hud.enabled && !game_hud.timerRunning && !game_hud.visible, "disabled timer permission respected during isolated test")
game_hud.timerAllowed := 1
game_hud_calibration_refresh()
assert(game_hud.timerRunning && !game_hud.enabled, "calibration starts timer without changing preference")
IniRead, savedEnabled, %fixtureIni%, gamehud, enabled, -1
assert(savedEnabled=0, "temporary calibration leaves persisted preference disabled")
game_hud_setenabled(0, 0)
assert(game_hud.timerRunning, "turning ordinary HUD off cannot hide active calibration")
f4_cal.nextKey := "", f4_cal.progress := "等待尾音结束，请不要弹奏"
waitingData := game_hud_snapshot()
assert(!waitingData.calibration.ready && waitingData.calibration.prompt="请等待提示", "cooldown never requests a key")
assert(waitingData.calibration.detail="等待尾音结束，请不要弹奏", "cooldown detail retained")
f4_cal.busy := 0
game_hud_calibration_refresh()
assert(!game_hud.timerRunning && !game_hud.visible && !game_hud.enabled, "finish restores disabled HUD and stops temporary timer")
assert(!game_hud_snapshot().calibration.busy, "finish removes calibration snapshot")
game_hud_setenabled(1, 0), f4_cal.busy := 1
game_hud_calibration_refresh()
f4_cal.busy := 0
game_hud_calibration_refresh()
assert(game_hud.enabled && game_hud.timerRunning, "finish preserves enabled HUD and ordinary timer")
game_hud_setenabled(0, 0)
game_hud.timerAllowed := 0
f4_cal := {busy:1, acceptedTrials:99, requiredTrials:6, nextKey:"`nQ`t", status:"检查校准", progress:""}
assert(game_hud_calibration_snapshot().accepted=6, "calibration count clamped to required total")
assert(game_hud_calibration_snapshot().prompt="下一键  Q", "key prompt removes multiline input")
f4_cal.requiredTrials := 0
assert(game_hud_calibration_snapshot().progress=0, "waiting for total cannot divide by zero")
f4_cal := {busy:0}

; Allocate and draw hidden, real layered windows without moving or activating any app.
foregroundBefore := DllCall("GetForegroundWindow", "Ptr")
layout := game_hud_layout({x:0,y:0,w:1280,h:720,dpi:96}, settings)
assert(game_hud_panel_key("top", data, layout)!=game_hud_panel_key("top", calibrationData, layout), "calibration changes top render cache")
assert(game_hud_panel_key("status", calibrationData, layout)!=game_hud_panel_key("status", waitingData, layout), "waiting detail invalidates render cache")
gdiBefore := DllCall("GetGuiResources", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "UInt", 0)
for _, id in ["top", "left", "right", "status"]
{
	surface := game_hud_create_surface(id)
	game_hud.surfaces[id] := surface
	box := layout[id]
	assert(game_hud_size_surface(surface, box.w, box.h), "surface allocation " id)
	exStyle := DllCall("GetWindowLong", "Ptr", surface.hwnd, "Int", -20, "UInt")
	assert((exStyle & 0x080800A0) = 0x080800A0, "layered click-through no-activate tool window " id)
	game_hud_draw_panel(surface.graphics, id, box, layout, data)
	assert(UpdateLayeredWindow(surface.hwnd, surface.dc, box.x, box.y, box.w, box.h, 235), "real layered composition " id)
	assert(!DllCall("IsWindowVisible", "Ptr", surface.hwnd), "test never shows window " id)
}

; Use the actual HUD drawing code for a transparent calibration preview.
calibrationRenderPath := A_Args.Length()>1 ? A_Args[2] : ""
if(calibrationRenderPath!="")
{
	bitmap := Gdip_CreateBitmap(1280, 720)
	graphics := Gdip_GraphicsFromImage(bitmap)
	Gdip_GraphicsClear(graphics, 0x00000000)
	for _, id in ["top", "status"]
	{
		box := layout[id]
		part := Gdip_CreateBitmap(box.w, box.h)
		partGraphics := Gdip_GraphicsFromImage(part)
		game_hud_draw_panel(partGraphics, id, box, layout, calibrationData)
		Gdip_DeleteGraphics(partGraphics)
		Gdip_DrawImage(graphics, part, box.x, box.y, box.w, box.h)
		Gdip_DisposeImage(part)
	}
	assert(Gdip_GetPixel(bitmap, 640, 360)=0, "calibration center remains transparent")
	assert(Gdip_GetPixel(bitmap, 640, 680)=0, "calibration keeps lower game UI clear")
	assert(Gdip_GetPixel(bitmap, layout.left.x+10, layout.left.y+10)=0, "calibration does not draw side controls")
	assert(Gdip_SaveBitmapToFile(bitmap, calibrationRenderPath)=0, "calibration transparent PNG rendering")
	Gdip_DeleteGraphics(graphics), Gdip_DisposeImage(bitmap)
}
assert(DllCall("GetForegroundWindow", "Ptr")=foregroundBefore, "foreground never changed")

; A transparent PNG with the header/status and side regions for visual inspection.
renderPath := A_Args.Length() ? A_Args[1] : ""
if(renderPath != "")
{
	bitmap := Gdip_CreateBitmap(1280, 720)
	graphics := Gdip_GraphicsFromImage(bitmap)
	Gdip_GraphicsClear(graphics, 0x00000000)
	for _, id in ["top", "left", "right", "status"]
	{
		box := layout[id]
		part := Gdip_CreateBitmap(box.w, box.h)
		partGraphics := Gdip_GraphicsFromImage(part)
		game_hud_draw_panel(partGraphics, id, box, layout, data)
		Gdip_DeleteGraphics(partGraphics)
		Gdip_DrawImage(graphics, part, box.x, box.y, box.w, box.h)
		Gdip_DisposeImage(part)
	}
	assert(Gdip_GetPixel(bitmap, 640, 360)=0, "center pixel transparent")
	assert(Gdip_GetPixel(bitmap, 640, 680)=0, "lower game UI stays clear")
	assert(Gdip_GetPixel(bitmap, 0, 0)=0, "edge outside text transparent")
	assert(Gdip_SaveBitmapToFile(bitmap, renderPath)=0, "PNG rendering")
	Gdip_DeleteGraphics(graphics), Gdip_DisposeImage(bitmap)
}

; Reallocation and cleanup should not leak per-frame resources.
Loop, 30
{
	for id, surface in game_hud.surfaces
	{
		box := layout[id]
		game_hud_size_surface(surface, box.w+Mod(A_Index,2), box.h)
		game_hud_draw_panel(surface.graphics, id, box, layout, data)
	}
}
game_hud_setenabled(1)
IniRead, savedEnabled, %fixtureIni%, gamehud, enabled, -1
assert(savedEnabled=1 && game_hud.enabled=1, "enabled preference persisted")
assert(!game_hud.visible, "enabled without target remains hidden")
game_hud_toggle()
IniRead, savedEnabled, %fixtureIni%, gamehud, enabled, -1
assert(savedEnabled=0, "toggle preference persisted")
handles := []
for _, surface in game_hud.surfaces
	handles.Push(surface.hwnd)
game_hud_shutdown()
for _, hwnd in handles
	assert(!DllCall("IsWindow", "Ptr", hwnd), "shutdown destroys HUD window")
gdiAfter := DllCall("GetGuiResources", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "UInt", 0)
assert(gdiAfter <= gdiBefore+3, "no repeated-draw GDI leak: before=" gdiBefore " after=" gdiAfter)
assert(game_hud_init(fixtureIni, 0) && !game_hud.enabled, "reinitialization remembers disabled state")
game_hud_set_song("  Song`nTitle  ")
assert(game_hud.title="Song Title", "multiline title sanitized")
game_hud_shutdown()
FileDelete, %fixtureIni%
for _, failure in failures
	FileAppend, % "FAIL: " failure "`n", *
FileAppend, % (failures.Length() ? "FAIL" : "PASS") ": game HUD " assertions " assertions, " failures.Length() " failures`n", *
ExitApp, % failures.Length() ? 1 : 0

assert(condition, label)
{
	global failures, assertions
	assertions += 1
	if(!condition)
		failures.Push(label)
}

hud_test_unhandled_error(problem)
{
	FileAppend, % "ERROR: " problem.Message " | " problem.Extra " | " problem.File ":" problem.Line "`n", *
	ExitApp, 2
}

; Stub profile provider: this harness cannot target a running game.
game_profile_window_exist()
{
	return 0
}
