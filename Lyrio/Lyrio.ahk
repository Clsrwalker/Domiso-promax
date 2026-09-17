
#Requires AutoHotkey v1.1.34
#NoEnv  ; Recommended for performance and compatibility with future AutoHotkey releases.
; #Warn  ; Enable warnings to assist with detecting common errors.
SetWorkingDir %A_ScriptDir%  ; Ensures a consistent starting directory.
#SingleInstance force
SetBatchLines, -1
SetWorkingDir %A_ScriptDir%
SetKeyDelay, -1, -1
SendMode Event
FileEncoding, UTF-8

#include meta.ahk

lyrio_ui_test := 0
for _, parameter in A_Args
{
    if(parameter="--ui-test")
        lyrio_ui_test := 1
    if(parameter="--ui-test-no-seed")
        lyrio_ui_test_no_seed := 1
    if(SubStr(parameter,1,15)="--ui-test-midi=")
        lyrio_ui_test_midi := SubStr(parameter,16)
    if(SubStr(parameter,1,15)="--ui-test-game=")
        lyrio_ui_test_game := SubStr(parameter,16)
}
if(lyrio_ui_test)
{
    Suspend, On
    lyrio_test_dir := A_Temp "\lyrio-ui-test-" DllCall("GetCurrentProcessId")
    FileCreateDir, %lyrio_test_dir%
    SetWorkingDir, %lyrio_test_dir%
    IniWrite, 1, setting.ini, update, nonAdminMode
    IniWrite, 0, setting.ini, update, startupMusic
    IniWrite, 0, setting.ini, update, autoupdate
    IniWrite, 0, setting.ini, gamehud, enabled
    if(lyrio_ui_test_game="genshin" || lyrio_ui_test_game="sky" || lyrio_ui_test_game="yihuan")
        IniWrite, %lyrio_ui_test_game%, setting.ini, game, current
}

;@Ahk2Exe-IgnoreBegin
if A_Args.Length() > 0
{
	for n, param in A_Args
	{
		if(param=="--uac-arguments-self-test") {
			uacArgumentsOk := lyrio_uac_arguments_self_test()
			FileAppend, % (uacArgumentsOk ? "PASS: " : "FAIL: ")
				. "UAC argument preservation (no relaunch or elevation)`n", *
			ExitApp, % uacArgumentsOk ? 0 : 2
		}
		if(param=="--ensemble-reference-options-self-test") {
			referenceOptionsOk := ensemble_model_reference_options_self_test()
			FileAppend, % (referenceOptionsOk ? "PASS: " : "FAIL: ")
				. "F4 reference launch options (no audio or key output)`n", *
			ExitApp, % referenceOptionsOk ? 0 : 2
		}
		if(param=="--f4-calibration-self-test") {
			calibrationOk := f4_calibration_self_test()
			FileAppend, % (calibrationOk ? "PASS: " : "FAIL: ") "F4 calibration controller (no audio or keys)`n", *
			ExitApp, % calibrationOk ? 0 : 2
		}
		if(param=="--desktop-library-self-test") {
			ExitApp, % desktop_library_self_test() ? 0 : 2
		}
		if(param=="--output-mute-self-test") {
			output_mute_self_test()
			ExitApp
		}
		if(param=="--voice-self-test") {
			voice_self_test()
			ExitApp
		}
		if(param=="--txt-list-self-test") {
			txt_list_self_test()
			ExitApp
		}
		if(param=="--human-play-self-test") {
			human_play_self_test()
			ExitApp
		}
		if(param=="--ensemble-live-self-test") {
			liveTest := ensemble_live_self_test(1)
			adapterTest := ensemble_piano_adapter_self_test()
			timbreTest := ensemble_timbre_self_test()
			followTest := ensemble_follow_self_test()
			scoreSyncTest := ensemble_score_sync_self_test()
			if(liveTest.ok && adapterTest.ok && timbreTest.ok && followTest.ok && scoreSyncTest.ok) {
				FileAppend, % "PASS: Lyrio AHK runtime self-test (" (liveTest.passed + adapterTest.passed + timbreTest.passed + followTest.passed + scoreSyncTest.passed) ")`n", *
				ExitApp, 0
			}
			For _, failure in liveTest.failures
				FileAppend, % "FAIL: " failure.name (failure.detail!="" ? " | " failure.detail : "") "`n", *
			For _, failure in adapterTest.failures
				FileAppend, % "FAIL: " failure.name (failure.detail!="" ? " | " failure.detail : "") "`n", *
			For _, failure in timbreTest.failures
				FileAppend, % "FAIL: " failure.name (failure.detail!="" ? " | " failure.detail : "") "`n", *
			For _, failure in followTest.failures
				FileAppend, % "FAIL: " failure.name (failure.detail!="" ? " | " failure.detail : "") "`n", *
			For _, failure in scoreSyncTest.failures
				FileAppend, % "FAIL: " failure.name (failure.detail!="" ? " | " failure.detail : "") "`n", *
			ExitApp, 2
		}
		if(param=="--ensemble-model-self-test") {
			modelTest := ensemble_model_bridge_self_test()
			FileAppend, % (modelTest.ok ? "PASS: " : "FAIL: ")
				. "Lyrio ML follower bridge | " modelTest.detail "`n", *
			ExitApp, % modelTest.ok ? 0 : 2
		}
		RegExMatch(param, "--out=(\w+)", outName)
		if(outName1=="version") {
			f := FileOpen(versionFilename,"w","UTF-8-RAW")
			f.Write(version)
			f.Close()
			ExitApp
		}
	}
}
;@Ahk2Exe-IgnoreEnd

;@Ahk2Exe-SetCompanyName HelloWorks
;@Ahk2Exe-SetName Lyrio
;@Ahk2Exe-SetDescription Lyrio MIDI and score player with game HUD and live melody follower
;@Ahk2Exe-SetVersion 1.0.0.0
;@Ahk2Exe-SetMainIcon lyrio_game_music.ico
;@Ahk2Exe-ExeName Lyrio

IniRead, nonAdmin, setting.ini, update, nonAdminMode, 0
if(!nonAdmin){
	UAC()
}
;@Ahk2Exe-IgnoreBegin
	gDebug:=1
	if(!lyrio_ui_test)
	MsgBox, 0x41030,ATTENTION,You are running DEBUG version!!!`n注意，正在运行的是测试版本。
;@Ahk2Exe-IgnoreEnd
if(betaBuild=1) {
	MsgBox, 0x41030,ATTENTION,You are running BETA version`, the BETA version does not support automatic updates!!!`n注意，正在运行的是内测版本。内测版本不支持自动更新。
}

OnExit, TrueExit
#Include log.ahk
log_init()

#include update.ahk

#Include data/midi_data.ahk
#Include lib/Music.ahk
#include Encrypt.ahk

menu()

; 谱面模式normal or cipher
sheet_mode:="normal"
; 谱面内容
sheet_content:=""
; 显示内容
plain_content:=""


isBtn1Playing:=0
isBtn2Playing:=0
isBtn2Paused:=0
isBtn1Paused:=0
score_output_muted:=0
score_output_suppressed_until_ms:=0
genshin_pause_offset:=0
genshin_resume_array:=Array()
playback_total_ms:=0
playback_seek_ms:=0
playback_pending_seek_ms:=0
playback_slider_internal:=0
playback_slider_dragging:=0
playback_mode:=""
live_playhead_ms:=0
live_last_tick_ms:=0
live_speed_offset_target_percent:=0
live_speed_offset_current_percent:=0
live_speed_step_percent:=2
live_speed_max_offset_percent:=50
live_speed_smoothing_ms:=120
live_target_offset_ms:=0
live_applied_offset_ms:=0
live_phase_rate:=0
live_phase_kp:=0.45
live_phase_max_rate:=0.05
live_phase_held_max_rate:=0.10
live_phase_smoothing_ms:=60
live_phase_deadband_ms:=1.5
live_phase_hold_delay_ms:=300
live_phase_held_interval_ms:=140
live_phase_hold_key:=""
live_phase_hold_direction:=0
live_phase_hold_started_ms:=0
live_phase_jog_rate:=0
live_control_status_until_ms:=0
live_control_status_last_ms:=0
live_control_status_kind:=""
beat_time_markers:=Array()
voice_target_mode:="accompaniment"
voice_active_mode:="full"
voice_pending_mode:=""
voice_current_mask:=8
voice_marker_present:=0
voice_count_a:=0
voice_count_b:=0
voice_count_c:=0
voice_count_u:=0
chord_humanize_enabled:=0
chord_humanize_pending_array:=Array()
chord_humanize_last_order:=""
chord_humanize_last_hand_mode:=""
chord_humanize_last_two_hand_delay:=-999999
chord_humanize_min_hold_ms:=30
chord_humanize_min_gap_ms:=14
chord_humanize_max_gap_ms:=22
chord_humanize_min_spread_ms:=32
chord_humanize_max_spread_ms:=55
struggle_enabled:=0
struggle_pause_until_ms:=0
struggle_next_event_ms:=0
struggle_handled_index:=0
struggle_last_lead_pitch:=""
struggle_last_event_delay:=-999999
struggle_replay_active:=0
struggle_replay_start_ms:=0
struggle_replay_end_ms:=0
struggle_replay_pass:=0
struggle_replay_max_passes:=0
struggle_direction_bias:=0
human_play_pending_array:=Array()
struggle_state:="steady"
struggle_confidence:=68
struggle_last_action:=""
struggle_mild_next_ms:=0
struggle_improv_next_ms:=0
struggle_simplify_until_ms:=0
struggle_stumble_offsets:=Array()
struggle_stumble_step:=0
struggle_previous_group_delay:=-999999
struggle_previous_group_end_ms:=-999999
struggle_last_scheduled_onset:=-999999
human_play_test_force:=0
sky_play_hold_min_ms:=100
sky_play_same_key_gap_ms:=75
sky_play_key_delay_ms:=8
sky_play_press_ms:=40
sky_play_release_lead_min_ms:=20
sky_play_release_lead_max_ms:=50
sky_play_release_lead_ratio:=0.25
txt_list_paths:=Array()
txt_list_index:=0
txt_list_game:=""
hTxtListGui:=0
hTxtListBox:=0
txt_list_main_hidden:=0

_Instrument:=inst

DllCall("QueryPerformanceFrequency", "Int64P", freq)

baseOffset := [0,2,4,5,7,9,11]

; DONE: non admin & global mode display

Notes := new NotePlayer()
if(Notes.Device==0) {
	midi_device := False
} else {
	midi_device := True
}
IniRead, startup_music, setting.ini, update, startupMusic, 1
IniRead, global_mode, setting.ini, setup, globalMode, 0
load_yihuan_play_settings()
load_voice_switch_settings()
#Include GameProfiles.ahk
game_profile_init()
#Include EnsembleScore.ahk
#Include EnsembleFollower.ahk
#Include EnsembleLive.ahk
#Include EnsembleTimbreProfiles.ahk
#Include EnsembleTimbre.ahk
#Include EnsembleModel.ahk
#Include F4Calibration.ahk
#Include F4Memory.ahk
#Include EnsembleFollow.ahk
#Include Ensemble.ahk
ensemble_init()
f4_calibration_init()
f4_memory_init()
txt_list_load_settings()
midi_direct_init()

#Include gui.ahk
Gosub resolve
; setup_gui.ahk creates an owned helper GUI after the first main:Show.  Re-show
; the completed main window once initialization and score resolution finish so
; a fresh compiled launch cannot remain tray-only or untargetable.
main_show()
game_hud_init(A_WorkingDir "\setting.ini", !lyrio_ui_test)
if(lyrio_ui_test)
{
    midi_direct_cache_dir := lyrio_test_dir "\midi-cache"
    FileCreateDir, %midi_direct_cache_dir%
    uiTestTimeout := lyrio_ui_test_midi!="" ? -45000 : -300000
    SetTimer, lyrio_ui_test_expire, %uiTestTimeout%
    if(!lyrio_ui_test_no_seed && IsFunc("desktop_ui_self_test"))
        Func("desktop_ui_self_test").Call()
    if(lyrio_ui_test_midi!="")
    {
        score_load_file(lyrio_ui_test_midi)
        SetTimer, lyrio_ui_test_midi_check, 200
    }
}
if(midi_device && startup_music){
	Notes.Start()
}
Return

#Include MidiConvert.ahk
#Include MidiDirect.ahk
#Include GameHud.ahk
#Include WebUI.ahk
#Include HumanPerformance.ahk
#Include HumanPlayback.ahk

lyrio_ui_test_expire:
if(lyrio_ui_test_midi!="")
{
    FileAppend, FAIL: MIDI preparation timeout`n, %lyrio_test_dir%\ui-midi-check.txt, UTF-8
    ExitApp, 2
}
ExitApp
Return

lyrio_ui_test_midi_check:
if(midi_direct_status="ready" || midi_direct_status="failed" || midi_direct_status="cancelled")
{
    uiMidiPassed := midi_direct_status="ready" && sheet_mode="midi" && midi_direct_notes.Length()>0
        && genshin_play_array.Length()>0 && !isBtn1Playing && !isBtn2Playing
        && game_hud.config=lyrio_test_dir "\setting.ini" && !game_hud.enabled
    FileAppend, % (uiMidiPassed ? "PASS" : "FAIL") ": compiled/source MIDI import without autoplay`nstatus=" midi_direct_status
        . "`nrecipe=" midi_direct_current_recipe "`nnotes=" midi_direct_notes.Length() "`nevents=" genshin_play_array.Length()
        . "`ndetail=" midi_direct_detail "`n", %lyrio_test_dir%\ui-midi-check.txt, UTF-8
    ExitApp, % uiMidiPassed ? 0 : 2
}
Return

titleMove:
PostMessage 0xA1, 2
Return

genshin_array_sort(ByRef array)
{
	array_string:=""
	For index, v in array
	{
		pitch := v.HasKey("pitch") ? v.pitch : 0
		voiceMask := v.HasKey("voiceMask") ? v.voiceMask : 8
		array_string .= v.delay "," pitch "," v.note "," v.time "," voiceMask "`n"
	}
	Sort, array_string, N
	array:={}
	Loop, Parse, array_string, `n
	{
		if(RegExMatch(A_LoopField, "O)^(\d+),(-?\d+),([^,]+),(\d+),(\d+)$", note))
		{
			array.Push({"delay":note[1], "pitch":note[2], "note":note[3]
				, "time":note[4], "voiceMask":note[5]})
		}
	}
}

load_voice_switch_settings()
{
	global voice_target_mode
	IniRead, configuredTarget, setting.ini, voiceswitch, target, accompaniment
	configuredTarget := Trim(configuredTarget)
	StringLower, configuredTarget, configuredTarget
	if(!voice_mode_is_target(configuredTarget))
		configuredTarget := "accompaniment"
	voice_target_mode := configuredTarget
	IniWrite, %voice_target_mode%, setting.ini, voiceswitch, target
}

voice_mode_is_target(mode)
{
	return mode = "melody" || mode = "harmony" || mode = "bass"
		|| mode = "accompaniment"
}

voice_mode_mask(mode)
{
	if(mode = "melody")
		return 1
	if(mode = "harmony")
		return 2
	if(mode = "bass")
		return 4
	if(mode = "accompaniment")
		return 6
	return 15
}

voice_mode_name(mode)
{
	if(mode = "melody")
		return "MELODY A"
	if(mode = "harmony")
		return "HARMONY B"
	if(mode = "bass")
		return "BASS C"
	if(mode = "accompaniment")
		return "ACCOMP B+C"
	return "FULL A+B+C"
}

voice_event_mask(elem)
{
	if(IsObject(elem) && elem.HasKey("voiceMask"))
		return elem.voiceMask + 0
	return 8
}

voice_event_allowed(elem, mode := "")
{
	global voice_active_mode
	if(mode = "")
		mode := voice_active_mode
	if(mode = "full")
		return 1
	; Keep the user's F6 state across score changes.  A score without the
	; selected Voice markers plays safely in FULL instead of becoming silent.
	if(!voice_target_available(mode))
		return 1
	return (voice_event_mask(elem) & voice_mode_mask(mode)) != 0
}

voice_target_available(mode := "")
{
	global voice_target_mode, voice_marker_present
	global voice_count_a, voice_count_b, voice_count_c
	if(mode = "")
		mode := voice_target_mode
	if(mode = "full")
		return 1
	if(!voice_marker_present)
		return 0
	if(mode = "melody")
		return voice_count_a > 0
	if(mode = "harmony")
		return voice_count_b > 0
	if(mode = "bass")
		return voice_count_c > 0
	if(mode = "accompaniment")
		return voice_count_b > 0 || voice_count_c > 0
	return 0
}

voice_parse_begin()
{
	global voice_current_mask, voice_marker_present
	global voice_count_a, voice_count_b, voice_count_c, voice_count_u
	voice_current_mask := 8
	voice_marker_present := 0
	voice_count_a := 0
	voice_count_b := 0
	voice_count_c := 0
	voice_count_u := 0
}

voice_parse_line_marker(line)
{
	global voice_current_mask, voice_marker_present
	if(RegExMatch(line, "iO)^\s*;\s*Voice\s+([ABC])\b", marker))
	{
		letter := marker.Value(1)
		StringUpper, letter, letter
		voice_current_mask := letter = "A" ? 1 : letter = "B" ? 2 : 4
		voice_marker_present := 1
		return 1
	}
	; The two-file duet exporter uses equivalent explicit part labels.
	if(RegExMatch(line, "iO)^\s*;\s*Ensemble\s+Part\s+([AB])\b", part))
	{
		letter := part.Value(1)
		StringUpper, letter, letter
		voice_current_mask := letter = "A" ? 1 : 6
		voice_marker_present := 1
		return 1
	}
	return 0
}

voice_record_note(mask)
{
	global voice_count_a, voice_count_b, voice_count_c, voice_count_u
	mask += 0
	if(mask & 1)
		voice_count_a += 1
	if(mask & 2)
		voice_count_b += 1
	if(mask & 4)
		voice_count_c += 1
	if(mask & 8)
		voice_count_u += 1
}

voice_resolve_finalize()
{
	global voice_active_mode, voice_pending_mode
	if(voice_active_mode != "full" && !voice_mode_is_target(voice_active_mode))
		voice_active_mode := "full"
	if(voice_pending_mode != "" && voice_pending_mode != "full"
	&& !voice_mode_is_target(voice_pending_mode))
		voice_pending_mode := ""
	voice_switch_update_button()
	voice_target_update_control()
}

voice_reset_for_new_score()
{
	global voice_active_mode, voice_pending_mode
	; Historical function name: score changes now preserve the F6 state.  If a
	; live switch was waiting for the next onset, preserve what the button showed.
	if(voice_pending_mode != "")
		voice_active_mode := voice_pending_mode
	voice_pending_mode := ""
	voice_switch_update_button()
}

voice_commit_pending()
{
	global voice_pending_mode, voice_active_mode
	if(voice_pending_mode = "")
		return 0
	voice_active_mode := voice_pending_mode
	voice_pending_mode := ""
	human_play_voice_changed()
	voice_switch_update_button()
	statubar_txt("Voice: " voice_mode_name(voice_active_mode)
		. " | Shift+F6 target")
	return 1
}

voice_request_mode(mode, source := "")
{
	global isBtn1Playing, isBtn2Playing, ensemble_active, struggle_enabled
	global voice_active_mode, voice_pending_mode
	if(ensemble_active)
	{
		statubar_txt("Voice switch is for F9 score playback | F4 Stop")
		return 0
	}
	if(isBtn2Playing)
	{
		statubar_txt("Voice switch is not used by MIDI Listen")
		return 0
	}
	if(mode != "full" && !voice_target_available(mode))
	{
		statubar_txt("Voice unavailable: " voice_mode_name(mode)
			. " | this TXT has no matching Voice label")
		return 0
	}
	if(isBtn1Playing)
	{
		voice_pending_mode := mode
		statubar_txt("Voice: " voice_mode_name(voice_active_mode) " -> "
			. voice_mode_name(mode) " | next onset")
	} else {
		voice_active_mode := mode
		human_play_voice_changed()
		voice_pending_mode := ""
		statubar_txt("Voice: " voice_mode_name(mode) " | F6 toggle")
	}
	voice_switch_update_button()
	return 1
}

voice_toggle(source := "")
{
	global voice_marker_present, voice_target_mode, ensemble_active, isBtn2Playing
	global voice_active_mode, voice_pending_mode
	if(ensemble_active)
	{
		statubar_txt("Voice switch is for F9 score playback | F4 Stop")
		return 0
	}
	if(isBtn2Playing)
	{
		statubar_txt("Voice switch is not used by MIDI Listen")
		return 0
	}
	baseMode := voice_pending_mode != "" ? voice_pending_mode : voice_active_mode
	nextMode := baseMode = "full" ? voice_target_mode : "full"
	return voice_request_mode(nextMode, source)
}

voice_set_target(mode, source := "")
{
	global voice_target_mode, voice_active_mode, voice_pending_mode
	if(!voice_mode_is_target(mode))
		return 0
	voice_target_mode := mode
	IniWrite, %voice_target_mode%, setting.ini, voiceswitch, target
	voice_target_update_control()
	effectiveMode := voice_pending_mode != "" ? voice_pending_mode : voice_active_mode
	if(effectiveMode != "full" && voice_target_available(voice_target_mode))
	{
		voice_request_mode(voice_target_mode, source)
		return 1
	}
	availability := voice_target_available(voice_target_mode) ? "" : " | unavailable in this TXT"
	statubar_txt("Voice target: " voice_mode_name(voice_target_mode)
		. availability . " | F6 toggle")
	voice_switch_update_button()
	return 1
}

voice_cycle_target(source := "")
{
	global voice_target_mode
	modes := Array("melody", "harmony", "bass", "accompaniment")
	currentIndex := 0
	Loop, % modes.Length()
	{
		if(modes[A_Index] = voice_target_mode)
		{
			currentIndex := A_Index
			break
		}
	}
	nextIndex := currentIndex + 1
	if(nextIndex > modes.Length())
		nextIndex := 1
	voice_set_target(modes[nextIndex], source)
}

;@Ahk2Exe-IgnoreBegin
output_mute_self_test()
{
	global score_output_muted, score_output_suppressed_until_ms
	global isBtn1Playing, isBtn1Paused, voice_active_mode, voice_pending_mode

	isBtn1Playing := 1
	isBtn1Paused := 0
	voice_active_mode := "full"
	voice_pending_mode := "accompaniment"
	score_output_muted := 0
	score_output_suppressed_until_ms := 0

	if(!score_output_allowed())
		output_mute_self_test_fail("initial output state")
	score_output_set_muted(1, 0, 0)
	if(score_output_allowed() || !isBtn1Playing || isBtn1Paused)
		output_mute_self_test_fail("mute transition")
	if(voice_active_mode != "full" || voice_pending_mode != "accompaniment")
		output_mute_self_test_fail("F6 state isolation while muted")
	score_output_record_suppressed({"delay":1200, "time":350, "note":"q"})
	if(score_output_suppressed_until_ms != 1550)
		output_mute_self_test_fail("suppressed duration guard")
	score_output_set_muted(0, 0, 0)
	if(!score_output_allowed() || score_output_suppressed_until_ms != 1550)
		output_mute_self_test_fail("unmute without catch-up")
	score_output_set_muted(1, 0, 0)
	score_output_prepare_play()
	if(!score_output_muted || score_output_suppressed_until_ms != 0)
		output_mute_self_test_fail("persistent mute across playback lifecycle")
	if(voice_active_mode != "full" || voice_pending_mode != "accompaniment")
		output_mute_self_test_fail("F6 state preserved after reset")
	isBtn1Playing := 0
	score_output_mute_toggle("self-test", 0)
	if(score_output_muted)
		output_mute_self_test_fail("idle F5 toggle")

	FileAppend, % "PASS: Lyrio Output Mute AHK runtime self-test`n", *
	ExitApp, 0
}

output_mute_self_test_fail(detail)
{
	FileAppend, % "FAIL: " detail "`n", *
	ExitApp, 2
}

voice_self_test()
{
	global voice_active_mode, voice_pending_mode, voice_target_mode
	global voice_current_mask, voice_marker_present
	global voice_count_a, voice_count_b, voice_count_c, voice_count_u
	global current_game, sky_play_same_key_gap_ms, yihuan_play_time_scale

	eventA := {"delay":0, "time":100, "note":"q", "pitch":60, "voiceMask":1}
	eventB := {"delay":30, "time":200, "note":"q", "pitch":60, "voiceMask":2}
	eventC := {"delay":100, "time":100, "note":"w", "pitch":48, "voiceMask":4}
	eventU := {"delay":200, "time":100, "note":"e", "pitch":55, "voiceMask":8}
	voice_marker_present := 1
	voice_count_a := 1
	voice_count_b := 1
	voice_count_c := 1
	voice_count_u := 1

	voice_active_mode := "full"
	if(!voice_event_allowed(eventA) || !voice_event_allowed(eventU))
		voice_self_test_fail("FULL filter")
	voice_active_mode := "accompaniment"
	if(voice_event_allowed(eventA) || !voice_event_allowed(eventB)
	|| !voice_event_allowed(eventC) || voice_event_allowed(eventU))
		voice_self_test_fail("B+C filter")
	voice_marker_present := 0
	if(!voice_event_allowed(eventU))
		voice_self_test_fail("missing marker FULL fallback")
	voice_resolve_finalize()
	if(voice_active_mode != "accompaniment")
		voice_self_test_fail("cross-score active mode persistence")
	voice_pending_mode := "melody"
	voice_reset_for_new_score()
	if(voice_active_mode != "melody" || voice_pending_mode != "")
		voice_self_test_fail("cross-score pending mode persistence")

	voice_parse_begin()
	if(!voice_parse_line_marker("; Voice A Melody") || voice_current_mask != 1)
		voice_self_test_fail("Voice A marker")
	voice_record_note(voice_current_mask)
	if(!voice_parse_line_marker("; Voice B Harmony") || voice_current_mask != 2)
		voice_self_test_fail("Voice B marker")
	voice_record_note(voice_current_mask)
	if(!voice_parse_line_marker("; Voice C Bass") || voice_current_mask != 4)
		voice_self_test_fail("Voice C marker")
	voice_record_note(voice_current_mask)
	if(!voice_marker_present || voice_count_a != 1
	|| voice_count_b != 1 || voice_count_c != 1 || voice_count_u != 0)
		voice_self_test_fail("Voice counts")

	testArray := Array(eventA, eventB, eventC, eventU)
	genshin_array_sort(testArray)
	current_game := "sky"
	sky_play_same_key_gap_ms := 75
	yihuan_play_time_scale := 1
	report := optimize_genshin_play_array(testArray)
	if(testArray.Length() != 3 || report.merged != 1)
		voice_self_test_fail("same-key merge")
	if(testArray[1].delay != 0 || testArray[1].time != 230
	|| testArray[1].voiceMask != 3)
		voice_self_test_fail("merged Voice mask")

	FileAppend, % "PASS: Lyrio Voice Switch AHK runtime self-test`n", *
	ExitApp, 0
}

voice_self_test_fail(detail)
{
	FileAppend, % "FAIL: " detail "`n", *
	ExitApp, 2
}

human_play_self_test()
{
	global human_play_pending_array, genshin_note_map
	global struggle_confidence, struggle_state
	global genshin_play_array, beat_time_markers, yihuan_play_time_scale
	global struggle_improv_next_ms, struggle_last_action
	global struggle_last_lead_pitch, struggle_previous_group_end_ms
	global struggle_previous_group_delay, struggle_last_scheduled_onset
	global human_play_test_force

	human_play_pending_array := Array()
	human_play_pending_push({"delay":200, "humanOriginal":0})
	human_play_pending_push({"delay":100, "humanOriginal":1})
	human_play_pending_push({"delay":150, "humanOriginal":0})
	if(human_play_pending_array.Length()!=3
	|| human_play_pending_array[1].delay!=100
	|| human_play_pending_array[2].delay!=150
	|| human_play_pending_array[3].delay!=200)
		human_play_self_test_fail("pending queue order")
	human_play_clear_pending(1)
	if(human_play_pending_array.Length()!=1
	|| human_play_pending_array[1].delay!=100
	|| !human_play_pending_array[1].humanOriginal)
		human_play_self_test_fail("preserve delayed originals")
	human_play_clear_pending(0)
	if(human_play_pending_array.Length()!=0)
		human_play_self_test_fail("clear queue")

	genshin_note_map := {}
	genshin_note_map[48] := "z"
	genshin_note_map[49] := "Shift+z"
	genshin_note_map[50] := "x"
	genshin_note_map[52] := "c"
	genshin_note_map[53] := "v"
	genshin_note_map[55] := "b"
	genshin_note_map[57] := "n"
	genshin_note_map[59] := "m"
	pitches := human_play_diatonic_pitches()
	if(pitches.Length()!=7 || pitches[1]!=48 || pitches[7]!=59)
		human_play_self_test_fail("diatonic run pitches")
	if(human_play_pitch_is_diatonic(49)
	|| !human_play_pitch_is_diatonic(50))
		human_play_self_test_fail("diatonic pitch classes")

	struggle_confidence := 68
	struggle_state := "steady"
	struggle_set_state("nervous", -4)
	if(struggle_state!="nervous" || struggle_confidence!=64)
		human_play_self_test_fail("performance state")

	genshin_note_map := {}
	naturalPitches := Array(48,50,52,53,55,57,59
		,60,62,64,65,67,69,71,72,74,76,77,79,81,83)
	Loop, % naturalPitches.Length()
		genshin_note_map[naturalPitches[A_Index]] := "k" A_Index
	genshin_play_array := Array()
	genshin_play_array.Push({"delay":0, "time":120, "note":"k8"
		, "pitch":60, "voiceMask":8})
	genshin_play_array.Push({"delay":1200, "time":120, "note":"k15"
		, "pitch":72, "voiceMask":8})
	beat_time_markers := Array({"delay":0, "beatMs":500})
	yihuan_play_time_scale := 1
	struggle_improv_next_ms := 0
	struggle_confidence := 82
	struggle_state := "steady"
	struggle_last_action := ""
	struggle_last_lead_pitch := ""
	struggle_previous_group_end_ms := -999999
	struggle_previous_group_delay := -999999
	struggle_last_scheduled_onset := -999999
	human_play_pending_array := Array()
	human_play_test_force := 1
	metrics := struggle_group_metrics(1, 1, 1200)
	if(!human_play_schedule_scale_fill(1, 1, 1200, metrics))
		human_play_self_test_fail("scale run scheduling")
	if(human_play_pending_array.Length() < 3)
		human_play_self_test_fail("scale run note count")
	For _, elem in human_play_pending_array
	{
		if(elem.delay >= 1140 || elem.humanOriginal)
			human_play_self_test_fail("scale run safety window")
	}
	human_play_test_force := 0

	modelTest := human_model_self_test()
	if(!modelTest.ok)
		human_play_self_test_fail("performance model: " modelTest.failures[1])
	FileAppend, % "PASS: Lyrio Human Play AHK runtime self-test + " modelTest.checks " model checks`n", *
	ExitApp, 0
}

human_play_self_test_fail(detail)
{
	FileAppend, % "FAIL: " detail "`n", *
	ExitApp, 2
}

txt_list_self_test()
{
	if(txt_list_guess_game("song_domiso_script_sky_melodylock_v1.txt", "genshin")!="sky"
	|| txt_list_guess_game("song_domiso_script_sky8_handpan_v1.txt", "genshin")!="sky"
	|| txt_list_guess_game("song_domiso_script_yihuan_restore36_v1.txt", "genshin")!="yihuan"
	|| txt_list_path_matches_game("song_domiso_script_guitar_v1.txt", "genshin")
	|| txt_list_path_matches_game("song_domiso_script_horn_v1.txt", "genshin")
	|| txt_list_path_matches_game("song_domiso_script_literal_arranged_v1.txt", "genshin"))
		txt_list_self_test_fail("legacy score filename classification")
	if(txt_list_profile_section("yihuan")!="txtlist_yihuan"
	|| txt_list_profile_section("genshin")!="txtlist_genshin"
	|| txt_list_profile_section("sky")!="txtlist_sky")
		txt_list_self_test_fail("profile sections")
	if(txt_list_guess_game("song_lyrio_script_sky_melodylock_v1.txt", "genshin")!="sky")
		txt_list_self_test_fail("Sky classification")
	if(txt_list_guess_game("song_lyrio_script_sky8_handpan_v1.txt", "genshin")!="sky")
		txt_list_self_test_fail("Sky8 classification")
	if(txt_list_guess_game("song_lyrio_script_yihuan_restore36_v1.txt", "genshin")!="yihuan")
		txt_list_self_test_fail("Yihuan classification")
	if(txt_list_guess_game("song_lyrio_script_literal_v1.txt", "sky")!="sky")
		txt_list_self_test_fail("untagged fallback")
	if(!txt_list_path_matches_game("song_lyrio_script_literal_v1.txt", "genshin")
	|| txt_list_path_matches_game("song_lyrio_script_literal_v1.txt", "sky"))
		txt_list_self_test_fail("Genshin folder filter")
	if(!txt_list_path_matches_game("song_lyrio_script_sky_duet_A_v1.txt", "sky")
	|| txt_list_path_matches_game("song_lyrio_script_sky_duet_A_v1.txt", "genshin"))
		txt_list_self_test_fail("Sky folder filter")
	if(!txt_list_path_matches_game("song_lyrio_script_yihuan_ballad36_v1.txt", "yihuan")
	|| txt_list_path_matches_game("song_lyrio_script_yihuan_ballad36_v1.txt", "sky"))
		txt_list_self_test_fail("Yihuan folder filter")
	if(txt_list_path_matches_game("song_lyrio_script_guitar_v1.txt", "genshin"))
		txt_list_self_test_fail("Other folder filter")
	txt_list_migration_self_test()
	txt_list_gui_control_self_test()
	FileAppend, % "PASS: Lyrio per-game TXT List runtime self-test`n", *
	ExitApp, 0
}

txt_list_migration_self_test()
{
	global current_game, txt_list_settings_override
	pid := DllCall("GetCurrentProcessId")
	testDir := A_Temp "\lyrio_txt_list_selftest_" pid "_" A_TickCount
	FileCreateDir, %testDir%
	if(!InStr(FileExist(testDir), "D"))
		txt_list_self_test_fail("migration temp directory")
	skyPath := testDir "\song_lyrio_script_sky_melodylock_v1.txt"
	yihuanPath := testDir "\song_lyrio_script_yihuan_restore36_v1.txt"
	genshinPath := testDir "\song_lyrio_script_literal_v1.txt"
	FileAppend, test, %skyPath%, UTF-8
	FileAppend, test, %yihuanPath%, UTF-8
	FileAppend, test, %genshinPath%, UTF-8
	iniFile := testDir "\setting.ini"
	txt_list_settings_override := iniFile
	current_game := "yihuan"
	IniWrite, 4, %iniFile%, txtlist, count
	IniWrite, 2, %iniFile%, txtlist, index
	IniWrite, %testDir%, %iniFile%, txtlist, lastDir
	IniWrite, %skyPath%, %iniFile%, txtlist, item1
	IniWrite, %yihuanPath%, %iniFile%, txtlist, item2
	IniWrite, %genshinPath%, %iniFile%, txtlist, item3
	IniWrite, % testDir "\missing.txt", %iniFile%, txtlist, item4
	txt_list_migrate_legacy()
	skyProfile := txt_list_read_profile("sky")
	yihuanProfile := txt_list_read_profile("yihuan")
	genshinProfile := txt_list_read_profile("genshin")
	failure := ""
	if(skyProfile.paths.Length()!=1 || skyProfile.paths[1]!=skyPath)
		failure := "Sky migration"
	else if(yihuanProfile.paths.Length()!=1 || yihuanProfile.paths[1]!=yihuanPath
	|| yihuanProfile.index!=1)
		failure := "Yihuan migration"
	else if(genshinProfile.paths.Length()!=1 || genshinProfile.paths[1]!=genshinPath)
		failure := "Genshin migration"
	IniRead, legacyCount, %iniFile%, txtlist, count, 0
	IniRead, migrationVersion, %iniFile%, txtlist_profiles, migrationVersion, 0
	if(failure="" && (legacyCount+0!=4 || migrationVersion+0!=1))
		failure := "legacy preservation"
	txt_list_settings_override := ""
	FileRemoveDir, %testDir%, 1
	if(failure!="")
		txt_list_self_test_fail(failure)
}

txt_list_gui_control_self_test()
{
	global txt_list_game_select
	gameChoose := 2
	ddlOptions := txt_list_game_ddl_options(gameChoose)
	Gui, txtlisttest:New
	Gui, txtlisttest:+Delimiter|
	Gui, txtlisttest:Add, DropDownList, %ddlOptions%, Yihuan|Genshin|Sky
	GuiControlGet, selected, txtlisttest:, txt_list_game_select
	Gui, txtlisttest:Destroy
	if(selected+0!=2)
		txt_list_self_test_fail("Library DropDownList")
}

txt_list_self_test_fail(detail)
{
	FileAppend, % "FAIL: " detail "`n", *
	ExitApp, 2
}
;@Ahk2Exe-IgnoreEnd

analyseNotes(Notes, preparedCounts := "")
{
	global genshin_note_map, genshin_play_report, yihuan_play_speed_percent, yihuan_play_hold_min_ms, current_game_name
	global voice_marker_present, voice_count_a, voice_count_b, voice_count_c, voice_active_mode
	global lyrio_score_diagnostics
	notesCount:=0
	genshinNotesCount:=0
	if(IsObject(preparedCounts))
	{
		notesCount := preparedCounts.notes
		genshinNotesCount := preparedCounts.playable
	}
	else
	{
		For Key, Array in Notes.Timeline
		{
			For k, v in Array
			{
				if(v.Type=="NoteOn") {
					notesCount+=1
					if(genshin_note_map.HasKey(v.Index)){
						genshinNotesCount+=1
					}
				}
			}
		}
	}
	fitPercent := notesCount > 0 ? Round(100*genshinNotesCount/notesCount, 2) : 0
	statusTxt := Round(Notes.total_beats,2) " beats | " genshinNotesCount "/" notesCount " Notes | " fitPercent "% fits " current_game_name
	if(IsObject(genshin_play_report) && genshin_play_report.HasKey("count")) {
		statusTxt .= " | Play " genshin_play_report.count
		statusTxt .= " | peak " genshin_play_report.peak "/s"
		if(genshin_play_report.minGap > 0) {
			statusTxt .= " | min " genshin_play_report.minGap "ms"
		}
		statusTxt .= " | " yihuan_play_speed_percent "% spd"
		statusTxt .= " | hold min " play_hold_min_ms() "ms"
		if(genshin_play_report.merged > 0) {
			statusTxt .= " | merge " genshin_play_report.merged
		}
	}
	if(voice_marker_present) {
		statusTxt .= " | V " voice_count_a "/" voice_count_b "/" voice_count_c
		if(voice_active_mode != "full")
			statusTxt .= " | " voice_mode_name(voice_active_mode)
	}
	lyrio_score_diagnostics := statusTxt
	if(IsFunc("log_write"))
		Func("log_write").Call(statusTxt, 1)
	if(!notesCount)
		statubar_txt("使用 File 打开一首曲目。")
	else if(!genshinNotesCount)
		statubar_txt("当前游戏没有可弹音符，请检查游戏和乐谱。")
	else
		statubar_txt(genshinNotesCount=notesCount ? "已就绪 · " notesCount " 个音符" : "已就绪 · 当前游戏可弹 " genshinNotesCount " / " notesCount " 个音符")
}

score_speed_format(value)
{
	value += 0
	rounded := Round(value, 1)
	if(Abs(rounded - Round(rounded)) < 0.05) {
		return Round(rounded)
	}
	return rounded
}

score_speed_apply(value, update_control := 0)
{
	global yihuan_play_speed_percent, yihuan_play_time_scale
	text := Trim(value)
	if(!RegExMatch(text, "O)^\d+(?:\.\d+)?$")) {
		text := "100"
	}
	speed := text + 0.0
	if(speed < 50) {
		speed := 50
	} else if(speed > 150) {
		speed := 150
	}
	yihuan_play_speed_percent := Round(speed, 1)
	yihuan_play_time_scale := 100.0 / yihuan_play_speed_percent
	if(update_control) {
		GuiControl, main:, score_speed_input, % score_speed_format(yihuan_play_speed_percent)
	}
}

score_speed_reset()
{
	score_speed_apply(100, 1)
	live_speed_reset()
	live_phase_reset()
}

live_speed_reset()
{
	global live_speed_offset_target_percent, live_speed_offset_current_percent
	live_speed_offset_target_percent := 0
	live_speed_offset_current_percent := 0
}

live_phase_reset()
{
	global live_target_offset_ms, live_applied_offset_ms, live_phase_rate
	global live_phase_jog_rate, live_phase_hold_key, live_phase_hold_direction, live_phase_hold_started_ms
	live_target_offset_ms := 0
	live_applied_offset_ms := 0
	live_phase_rate := 0
	live_phase_jog_rate := 0
	live_phase_hold_key := ""
	live_phase_hold_direction := 0
	live_phase_hold_started_ms := 0
	SetTimer, live_phase_hold_tick, Off
}

live_clock_start(positionMs, resetSpeed := 1, startDelayMs := 0)
{
	global live_playhead_ms, live_last_tick_ms
	live_playhead_ms := playback_clamp_ms(positionMs)
	live_last_tick_ms := genshin_now_ms() + startDelayMs
	if(resetSpeed) {
		live_speed_reset()
		live_phase_reset()
	}
}

live_clock_tick(nowMs := "")
{
	global live_playhead_ms, live_last_tick_ms
	global live_speed_offset_target_percent, live_speed_offset_current_percent
	global live_speed_smoothing_ms, yihuan_play_speed_percent
	global live_target_offset_ms, live_applied_offset_ms, live_phase_rate
	global live_phase_kp, live_phase_max_rate, live_phase_held_max_rate
	global live_phase_smoothing_ms, live_phase_deadband_ms, live_phase_jog_rate
	global live_control_status_until_ms, live_control_status_last_ms, live_control_status_kind
	global struggle_pause_until_ms
	if(nowMs = "") {
		nowMs := genshin_now_ms()
	}
	if(struggle_pause_until_ms > nowMs) {
		live_last_tick_ms := nowMs
		return Max(0,live_playhead_ms)
	}
	if(struggle_pause_until_ms > 0) {
		struggle_pause_until_ms := 0
	}
	if(live_last_tick_ms <= 0) {
		live_last_tick_ms := nowMs
	}
	dtMs := nowMs - live_last_tick_ms
	if(dtMs <= 0) {
		return Max(0,live_playhead_ms)
	}
	smoothTau := Max(1, live_speed_smoothing_ms)
	alpha := 1 - Exp(-dtMs / smoothTau)
	live_speed_offset_current_percent += (live_speed_offset_target_percent - live_speed_offset_current_percent) * alpha
	baseSpeed := Max(1, yihuan_play_speed_percent + 0.0)
	phaseBeatMs := live_current_beat_ms(live_playhead_ms)
	if(live_phase_jog_rate != 0) {
		live_target_offset_ms += live_phase_jog_rate * dtMs
	}
	phaseErrorMs := live_target_offset_ms - live_applied_offset_ms
	desiredPhaseRate := live_phase_jog_rate + live_phase_kp * (phaseErrorMs / phaseBeatMs)
	phaseLimit := live_phase_jog_rate != 0 ? live_phase_held_max_rate : live_phase_max_rate
	if(desiredPhaseRate > phaseLimit) {
		desiredPhaseRate := phaseLimit
	} else if(desiredPhaseRate < -phaseLimit) {
		desiredPhaseRate := -phaseLimit
	}
	phaseTau := Max(1, live_phase_smoothing_ms)
	phaseAlpha := 1 - Exp(-dtMs / phaseTau)
	live_phase_rate += (desiredPhaseRate - live_phase_rate) * phaseAlpha
	live_applied_offset_ms += live_phase_rate * dtMs
	if(Abs(phaseErrorMs) < live_phase_deadband_ms && Abs(live_phase_rate) < 0.001) {
		live_applied_offset_ms := live_target_offset_ms
		live_phase_rate := 0
	}
	rate := (baseSpeed + live_speed_offset_current_percent) / baseSpeed + live_phase_rate
	if(rate < 0.1) {
		rate := 0.1
	}
	rate *= human_play_clock_ratio(dtMs)
	live_playhead_ms += dtMs * rate
	live_last_tick_ms := nowMs
	if(live_control_status_until_ms > nowMs && nowMs - live_control_status_last_ms >= 200) {
		live_control_status_last_ms := nowMs
		live_control_status(live_control_status_kind, 0)
	}
	return Max(0,live_playhead_ms)
}

live_speed_adjust(direction)
{
	global live_speed_offset_target_percent, live_speed_step_percent, live_speed_max_offset_percent
	live_speed_offset_target_percent += direction * live_speed_step_percent
	if(live_speed_offset_target_percent > live_speed_max_offset_percent) {
		live_speed_offset_target_percent := live_speed_max_offset_percent
	} else if(live_speed_offset_target_percent < -live_speed_max_offset_percent) {
		live_speed_offset_target_percent := -live_speed_max_offset_percent
	}
	live_control_status("speed")
}

live_speed_home()
{
	global live_speed_offset_target_percent
	live_speed_offset_target_percent := 0
	live_control_status("speed")
}

live_format_signed(value, decimals := 1)
{
	value += 0
	rounded := Round(value, decimals)
	if(Abs(rounded - Round(rounded)) < 0.05) {
		rounded := Round(rounded)
	}
	return (rounded > 0 ? "+" : "") rounded
}

live_control_status(kind := "", pinMs := 1600)
{
	global live_speed_offset_target_percent, live_speed_offset_current_percent, live_target_offset_ms, live_applied_offset_ms
	global live_phase_rate, yihuan_play_speed_percent
	global live_control_status_until_ms, live_control_status_last_ms, live_control_status_kind
	if(pinMs > 0) {
		nowMs := genshin_now_ms()
		live_control_status_until_ms := nowMs + pinMs
		live_control_status_last_ms := nowMs
		live_control_status_kind := kind
	}
	if(kind="phase") {
		statubar_txt("Live phase target " live_format_signed(live_target_offset_ms, 0) "ms | current " live_format_signed(live_applied_offset_ms, 0) "ms | rate " live_format_signed(live_phase_rate * 100, 1) "%")
		return
	}
	baseSpeed := Max(1, yihuan_play_speed_percent + 0.0)
	totalRate := ((baseSpeed + live_speed_offset_current_percent) / baseSpeed + live_phase_rate) * 100
	statubar_txt("Live speed target " live_format_signed(live_speed_offset_target_percent, 1) "% | current " live_format_signed(live_speed_offset_current_percent, 1) "% | rate " Round(totalRate, 1) "%")
}

live_phase_step_ms(fine := 0)
{
	beatMs := live_current_beat_ms()
	if(fine) {
		stepMs := beatMs * 0.025
		if(stepMs < 8) {
			stepMs := 8
		} else if(stepMs > 18) {
			stepMs := 18
		}
	} else {
		stepMs := beatMs * 0.08
		if(stepMs < 20) {
			stepMs := 20
		} else if(stepMs > 50) {
			stepMs := 50
		}
	}
	return stepMs
}

live_current_beat_ms(positionMs := "")
{
	global beat_time_markers, yihuan_play_time_scale, live_playhead_ms
	if(positionMs = "") {
		positionMs := live_playhead_ms
	}
	scale := yihuan_play_time_scale + 0.0
	if(scale <= 0) {
		scale := 1.0
	}
	rawPositionMs := (positionMs + 0.0) / scale
	currentBeatMs := 750.0
	if(IsObject(beat_time_markers)) {
		Loop, % beat_time_markers.Length()
		{
			marker := beat_time_markers[A_Index]
			if(marker.delay <= rawPositionMs) {
				currentBeatMs := marker.beatMs
			}
		}
	}
	return Max(1, currentBeatMs * scale)
}

live_phase_nudge(direction, fine := 0)
{
	global live_target_offset_ms
	stepMs := live_phase_step_ms(fine)
	live_target_offset_ms += direction * stepMs
	live_control_status("phase")
}

live_phase_compute_jog_rate(direction)
{
	global live_phase_held_interval_ms, live_phase_held_max_rate
	rawRate := live_phase_step_ms(1) / Max(1, live_phase_held_interval_ms)
	if(rawRate > live_phase_held_max_rate) {
		rawRate := live_phase_held_max_rate
	}
	return direction * rawRate
}

live_phase_key_down(direction, fine, keyName)
{
	global live_phase_hold_key, live_phase_hold_direction, live_phase_hold_started_ms, live_phase_jog_rate
	if(live_phase_hold_key != "") {
		return
	}
	live_phase_nudge(direction, fine)
	live_phase_hold_key := keyName
	live_phase_hold_direction := direction
	live_phase_hold_started_ms := genshin_now_ms()
	live_phase_jog_rate := 0
	SetTimer, live_phase_hold_tick, 20
}

live_phase_hold_tick:
if(!isBtn1Playing || live_phase_hold_key = "")
{
	live_phase_jog_rate := 0
	live_phase_hold_key := ""
	live_phase_hold_direction := 0
	live_phase_hold_started_ms := 0
	SetTimer, live_phase_hold_tick, Off
	Return
}
if(!GetKeyState(live_phase_hold_key, "P"))
{
	live_phase_jog_rate := 0
	live_phase_hold_key := ""
	live_phase_hold_direction := 0
	live_phase_hold_started_ms := 0
	SetTimer, live_phase_hold_tick, Off
	Return
}
if(genshin_now_ms() - live_phase_hold_started_ms >= live_phase_hold_delay_ms)
{
	if(live_phase_jog_rate = 0) {
		live_phase_jog_rate := live_phase_compute_jog_rate(live_phase_hold_direction)
		live_control_status("phase")
	} else {
		live_phase_jog_rate := live_phase_compute_jog_rate(live_phase_hold_direction)
	}
}
Return

playback_clamp_ms(ms)
{
	global playback_total_ms
	ms := Round(ms)
	if(ms < 0) {
		ms := 0
	}
	if(playback_total_ms > 0 && ms > playback_total_ms) {
		ms := playback_total_ms
	}
	return ms
}

playback_format_ms(ms)
{
	ms := playback_clamp_ms(ms)
	totalSec := Floor(ms / 1000)
	hh := Floor(totalSec / 3600)
	mm := Floor(Mod(totalSec, 3600) / 60)
	ss := Mod(totalSec, 60)
	if(hh > 0) {
		return Format("{:02}:{:02}:{:02}", hh, mm, ss)
	}
	return Format("{:02}:{:02}", mm, ss)
}

playback_compute_total_ms()
{
	global Notes, genshin_play_array
	maxMs := 0
	For offset, _ in Notes.Timeline
	{
		offset += 0
		if(offset > maxMs) {
			maxMs := offset
		}
	}
	Loop, % genshin_play_array.Length()
	{
		ev := genshin_play_array[A_Index]
		evEnd := ev.delay + ev.time
		if(evEnd > maxMs) {
			maxMs := evEnd
		}
	}
	return Round(maxMs)
}

playback_ms_to_slider(ms)
{
	global playback_total_ms
	ms := playback_clamp_ms(ms)
	if(playback_total_ms <= 0) {
		return 0
	}
	return Round((ms * 1000.0) / playback_total_ms)
}

playback_slider_to_ms(sliderValue)
{
	global playback_total_ms
	sliderValue += 0
	if(sliderValue < 0) {
		sliderValue := 0
	}
	if(sliderValue > 1000) {
		sliderValue := 1000
	}
	if(playback_total_ms <= 0) {
		return 0
	}
	return Round((sliderValue * playback_total_ms) / 1000.0)
}

playback_get_current_ms()
{
	global isBtn1Playing, isBtn1Paused, isBtn2Playing, genshin_pause_offset, Notes, playback_seek_ms
	if(isBtn1Playing) {
		return playback_clamp_ms(live_clock_tick())
	}
	if(isBtn1Paused) {
		return playback_clamp_ms(genshin_pause_offset)
	}
	if(isBtn2Playing) {
		return playback_clamp_ms(Notes.GetPosition())
	}
	return playback_clamp_ms(playback_seek_ms)
}

playback_update_labels(currentMs := "", forceSlider := 0)
{
	global playback_total_ms, playback_seek_ms, playback_slider_dragging, playback_slider_internal
	if(currentMs = "") {
		currentMs := playback_get_current_ms()
	}
	currentMs := playback_clamp_ms(currentMs)
	playback_seek_ms := currentMs
	GuiControl, main:, playback_elapsed_label, % playback_format_ms(currentMs)
	GuiControl, main:, playback_total_label, % playback_format_ms(playback_total_ms)
	if(forceSlider || !playback_slider_dragging) {
		playback_slider_internal := 1
		GuiControl, main:, playback_slider, % playback_ms_to_slider(currentMs)
		playback_slider_internal := 0
	}
}

playback_refresh_after_resolve(resetSeek := 0)
{
	global playback_total_ms, playback_seek_ms, playback_pending_seek_ms
	playback_total_ms := playback_compute_total_ms()
	if(resetSeek) {
		playback_seek_ms := 0
	} else if(playback_seek_ms > playback_total_ms) {
		playback_seek_ms := 0
	}
	playback_pending_seek_ms := playback_seek_ms
	playback_update_labels(playback_seek_ms, 1)
}

playback_start_progress(mode := "")
{
	global playback_mode
	if(mode != "") {
		playback_mode := mode
	}
	SetTimer, playback_progress_tick, 100
}

playback_stop_progress()
{
	SetTimer, playback_progress_tick, Off
}

playback_apply_seek(targetMs)
{
	global isBtn1Playing, isBtn1Paused, isBtn2Playing, playback_pending_seek_ms
	global genshin_pause_offset, genshin_resume_array, genshin_pressed_p, Notes
	targetMs := playback_clamp_ms(targetMs)
	playback_pending_seek_ms := targetMs
	if(isBtn1Playing) {
		genshin_stop(0, 1)
		genshin_play(targetMs, 0)
		return
	}
	if(isBtn1Paused) {
		genshin_pause_offset := targetMs
		chord_humanize_clear_pending(1)
		struggle_reset_runtime(1)
		genshin_pressed_p := genshin_build_resume_from_offset(targetMs)
		playback_update_labels(targetMs, 1)
		return
	}
	if(isBtn2Playing) {
		Notes.Stop()
		Notes.Start(targetMs)
		playback_start_progress("listen")
		playback_update_labels(targetMs, 1)
		return
	}
	playback_update_labels(targetMs, 1)
}

load_yihuan_play_settings(update_speed_control := 0)
{
	global score_speed_input, yihuan_play_speed_percent, yihuan_play_time_scale, yihuan_play_hold_min_ms
	global yihuan_play_same_key_gap_ms, yihuan_play_key_delay_ms, yihuan_play_press_ms

	if(score_speed_input != "") {
		score_speed_apply(score_speed_input, update_speed_control)
	} else {
		score_speed_apply(100, update_speed_control)
	}

	IniRead, yihuan_play_hold_min_ms, setting.ini, yihuanplay, holdMinMs, 150
	IniWrite, % yihuan_play_hold_min_ms, setting.ini, yihuanplay, holdMinMs
	yihuan_play_hold_min_ms += 0
	if(yihuan_play_hold_min_ms < 80 || yihuan_play_hold_min_ms > 400) {
		yihuan_play_hold_min_ms := 150
	}

	IniRead, yihuan_play_same_key_gap_ms, setting.ini, yihuanplay, sameKeyMinGapMs, 110
	IniWrite, % yihuan_play_same_key_gap_ms, setting.ini, yihuanplay, sameKeyMinGapMs
	yihuan_play_same_key_gap_ms += 0
	if(yihuan_play_same_key_gap_ms < 20 || yihuan_play_same_key_gap_ms > 400) {
		yihuan_play_same_key_gap_ms := 110
	}

	IniRead, yihuan_play_key_delay_ms, setting.ini, yihuanplay, keyDelayMs, 8
	IniWrite, % yihuan_play_key_delay_ms, setting.ini, yihuanplay, keyDelayMs
	yihuan_play_key_delay_ms += 0
	if(yihuan_play_key_delay_ms < -1 || yihuan_play_key_delay_ms > 80) {
		yihuan_play_key_delay_ms := 8
	}

	IniRead, yihuan_play_press_ms, setting.ini, yihuanplay, keyPressMs, 14
	IniWrite, % yihuan_play_press_ms, setting.ini, yihuanplay, keyPressMs
	yihuan_play_press_ms += 0
	if(yihuan_play_press_ms < -1 || yihuan_play_press_ms > 120) {
		yihuan_play_press_ms := 14
	}
}

play_hold_min_ms()
{
	global current_game, yihuan_play_hold_min_ms, sky_play_hold_min_ms
	if(current_game="sky")
		return sky_play_hold_min_ms
	return yihuan_play_hold_min_ms
}

play_same_key_gap_ms()
{
	global current_game, yihuan_play_same_key_gap_ms, sky_play_same_key_gap_ms
	if(current_game="sky")
		return sky_play_same_key_gap_ms
	return yihuan_play_same_key_gap_ms
}

play_key_delay_ms()
{
	global current_game, yihuan_play_key_delay_ms, sky_play_key_delay_ms
	if(current_game="sky")
		return sky_play_key_delay_ms
	return yihuan_play_key_delay_ms
}

play_key_press_ms()
{
	global current_game, yihuan_play_press_ms, sky_play_press_ms
	if(current_game="sky")
		return sky_play_press_ms
	return yihuan_play_press_ms
}

play_release_lead_ms(noteTime)
{
	global current_game, sky_play_release_lead_min_ms, sky_play_release_lead_max_ms, sky_play_release_lead_ratio
	if(current_game!="sky")
		return 80
	lead := Round(noteTime * sky_play_release_lead_ratio)
	if(lead < sky_play_release_lead_min_ms)
		lead := sky_play_release_lead_min_ms
	if(lead > sky_play_release_lead_max_ms)
		lead := sky_play_release_lead_max_ms
	if(noteTime > 30 && lead > noteTime - 20)
		lead := Max(0, noteTime - 20)
	return lead
}

optimize_genshin_play_array(ByRef array)
{
	global yihuan_play_time_scale, sheet_mode
	out := Array()
	lastByKey := {}
	merged := 0
	sameKeyGapMs := play_same_key_gap_ms()

	Loop, % array.Length()
	{
		ev := array[A_Index]
		delay := Round(ev.delay * yihuan_play_time_scale)
		time := Round(ev.time * yihuan_play_time_scale)
		note := ev.note
		voiceMask := voice_event_mask(ev)
		if(time < 1) {
			time := 1
		}
		if(lastByKey.HasKey(note))
		{
			prevIndex := lastByKey[note]
			prev := out[prevIndex]
			gap := delay - prev.delay
			if(gap >= 0 && gap < sameKeyGapMs && (sheet_mode!="midi" || voice_event_mask(prev)=voiceMask))
			{
				prevEnd := prev.delay + prev.time
				currEnd := delay + time
				if(currEnd > prevEnd) {
					prev.time := currEnd - prev.delay
				}
				prev.voiceMask := voice_event_mask(prev) | voiceMask
				out[prevIndex] := prev
				merged += 1
				Continue
			}
		}
		pitch := ev.HasKey("pitch") ? ev.pitch : 0
		out.Push({"delay":delay, "time":time, "note":note, "pitch":pitch
			, "voiceMask":voiceMask})
		lastByKey[note] := out.Length()
	}
	array := out
	return build_genshin_play_report(array, merged)
}

struggle_clamp(value, minimum, maximum)
{
	if(value < minimum)
		return minimum
	if(value > maximum)
		return maximum
	return value
}

struggle_reset_runtime(clearLead := 1)
{
	global struggle_pause_until_ms, struggle_next_event_ms, struggle_handled_index
	global struggle_last_lead_pitch, struggle_last_event_delay
	global struggle_replay_active, struggle_replay_start_ms, struggle_replay_end_ms
	global struggle_replay_pass, struggle_replay_max_passes
	global struggle_state, struggle_confidence, struggle_last_action
	global struggle_mild_next_ms, struggle_improv_next_ms, struggle_simplify_until_ms
	global struggle_stumble_offsets, struggle_stumble_step
	global struggle_previous_group_delay, struggle_previous_group_end_ms
	global struggle_last_scheduled_onset
	struggle_pause_until_ms := 0
	struggle_next_event_ms := 0
	struggle_handled_index := 0
	struggle_last_event_delay := -999999
	struggle_replay_active := 0
	struggle_replay_start_ms := 0
	struggle_replay_end_ms := 0
	struggle_replay_pass := 0
	struggle_replay_max_passes := 0
	struggle_state := "steady"
	struggle_confidence := 68
	struggle_last_action := ""
	struggle_mild_next_ms := 0
	struggle_improv_next_ms := 0
	struggle_simplify_until_ms := 0
	struggle_stumble_offsets := Array()
	struggle_stumble_step := 0
	struggle_previous_group_delay := -999999
	struggle_previous_group_end_ms := -999999
	struggle_last_scheduled_onset := -999999
	human_play_clear_pending(0)
	human_play_runtime_reset()
	if(clearLead)
		struggle_last_lead_pitch := ""
}

struggle_arm(positionMs, initial := 0)
{
	global struggle_next_event_ms, struggle_direction_bias
	beatMs := live_current_beat_ms(positionMs)
	if(initial)
		Random, waitRatio, 400, 700
	else
		Random, waitRatio, 800, 1600
	struggle_next_event_ms := positionMs + beatMs * waitRatio / 100.0
	if(struggle_direction_bias = 0)
	{
		Random, directionRoll, 0, 1
		struggle_direction_bias := directionRoll ? 1 : -1
	}
}

struggle_arm_mild(positionMs, initial := 0)
{
	global struggle_mild_next_ms
	beatMs := live_current_beat_ms(positionMs)
	if(initial)
		Random, waitRatio, 120, 260
	else
		Random, waitRatio, 240, 520
	struggle_mild_next_ms := positionMs + beatMs * waitRatio / 100.0
}

struggle_arm_improv(positionMs, initial := 0)
{
	global struggle_improv_next_ms
	beatMs := live_current_beat_ms(positionMs)
	if(initial)
		Random, waitRatio, 800, 1400
	else
		Random, waitRatio, 1200, 2400
	struggle_improv_next_ms := positionMs + beatMs * waitRatio / 100.0
}

struggle_toggle(source := "")
{
	global struggle_enabled, struggle_pause_until_ms, struggle_replay_active
	global struggle_handled_index, isBtn1Playing
	global voice_active_mode, voice_pending_mode
	struggle_enabled := !struggle_enabled
	if(struggle_enabled)
	{
		struggle_reset_runtime(1)
		struggle_arm(playback_get_current_ms(), 1)
		struggle_arm_mild(playback_get_current_ms(), 1)
		struggle_arm_improv(playback_get_current_ms(), 1)
		message := "Human Play ON | steady"
		if(isBtn1Playing)
			message .= " | shaping begins in the next few beats"
	} else {
		; Cancel generated fills immediately, but let delayed copies of original
		; score notes finish so toggling off cannot silently drop a chord.
		struggle_pause_until_ms := 0
		struggle_replay_active := 0
		struggle_handled_index := 0
		human_play_clear_pending(1)
		human_play_runtime_reset()
		message := "Human Play OFF | normal playback continues"
	}
	struggle_update_button()
	statubar_txt(message)
}

struggle_group_metrics(startIndex, count, nextDelay := 0)
{
	global genshin_play_array, struggle_last_lead_pitch
	global struggle_previous_group_delay, struggle_previous_group_end_ms
	group := Array()
	lowest := 9999
	highest := -9999
	groupEnd := 0
	Loop, %count%
	{
		elem := genshin_play_array[startIndex + A_Index - 1]
		if(!voice_event_allowed(elem))
			continue
		group.Push(elem)
		pitch := elem.HasKey("pitch") ? elem.pitch + 0 : 0
		if(pitch < lowest)
			lowest := pitch
		if(pitch > highest)
			highest := pitch
		elemEnd := elem.delay + elem.time - play_release_lead_ms(elem.time)
		if(elemEnd > groupEnd)
			groupEnd := elemEnd
	}
	count := group.Length()
	baseDelay := genshin_play_array[startIndex].delay
	beatMs := live_current_beat_ms(baseDelay)
	leap := struggle_last_lead_pitch = "" ? 0 : Abs(highest - struggle_last_lead_pitch)
	span := count > 1 ? highest - lowest : 0
	nextGap := nextDelay > baseDelay ? nextDelay - baseDelay : beatMs
	hands := chord_humanize_classify_hands(group)
	score := Min(42, leap * 3.5)
	score += Max(0, count - 1) * 11
	score += Max(0, span - 7) * 1.8
	if(nextGap < beatMs * 0.35)
		score += 18
	else if(nextGap < beatMs * 0.60)
		score += 8
	if(hands.twoHand)
		score += 14
	score := struggle_clamp(score, 0, 100)
	restBefore := struggle_previous_group_end_ms > -900000
		? Max(0, baseDelay - struggle_previous_group_end_ms) : 0
	restAfter := nextDelay > 0 ? Max(0, nextDelay - groupEnd) : 0
	return {"group":group, "baseDelay":baseDelay, "beatMs":beatMs, "lead":highest
		, "leap":leap, "span":span, "score":score, "twoHand":hands.twoHand
		, "groupEnd":groupEnd, "restBefore":restBefore, "restAfter":restAfter
		, "count":count, "sourceIndex":startIndex, "sourceCount":chord_humanize_group_count(startIndex)
		, "nextDelay":nextDelay, "hands":hands, "voiceMask":human_play_group_mask(group)}
}

struggle_group_contains_note(startIndex, count, note)
{
	global genshin_play_array
	Loop, %count%
	{
		if(genshin_play_array[startIndex + A_Index - 1].note = note)
			return 1
	}
	return 0
}

struggle_note_is_pressed(note)
{
	global genshin_pressed_array
	Loop, % genshin_pressed_array.Length()
	{
		if(genshin_pressed_array[A_Index].note = note)
			return 1
	}
	return 0
}

struggle_play_wrong_note(startIndex, count, metrics)
{
	global genshin_note_map, struggle_last_lead_pitch, struggle_direction_bias
	targetPitch := metrics.lead + 0
	lowerPitch := -9999
	upperPitch := 9999
	lowerNote := ""
	upperNote := ""
	For pitchKey, mappedNote in genshin_note_map
	{
		pitch := pitchKey + 0
		if(struggle_group_contains_note(startIndex, count, mappedNote) || struggle_note_is_pressed(mappedNote))
			Continue
		if(pitch < targetPitch && pitch > lowerPitch)
		{
			lowerPitch := pitch
			lowerNote := mappedNote
		}
		if(pitch > targetPitch && pitch < upperPitch)
		{
			upperPitch := pitch
			upperNote := mappedNote
		}
	}
	preferredDirection := struggle_direction_bias
	if(struggle_last_lead_pitch != "")
	{
		if(targetPitch > struggle_last_lead_pitch)
			preferredDirection := -1
		else if(targetPitch < struggle_last_lead_pitch)
			preferredDirection := 1
	}
	Random, preferenceRoll, 1, 100
	if(preferenceRoll > 78)
		preferredDirection *= -1
	wrongNote := preferredDirection < 0 ? lowerNote : upperNote
	if(wrongNote = "")
		wrongNote := preferredDirection < 0 ? upperNote : lowerNote
	if(wrongNote = "" || !chord_humanize_target_active())
		return 0
	human_play_queue_generated(human_play_lead_event(metrics), wrongNote
		, wrongNote=lowerNote ? lowerPitch : upperPitch, metrics.baseDelay, 65, "wrong")
	return 1
}

struggle_hold(pauseMs, releaseNotes := 0)
{
	global struggle_pause_until_ms
	pauseMs := struggle_clamp(Round(pauseMs), 1, 700)
	if(releaseNotes)
		genshin_release_all_notes()
	struggle_pause_until_ms := genshin_now_ms() + pauseMs
}

struggle_find_event_index(targetMs)
{
	global genshin_play_array
	Loop, % genshin_play_array.Length()
	{
		if(genshin_play_array[A_Index].delay >= targetMs)
			return A_Index
	}
	return genshin_play_array.Length() + 1
}

struggle_find_phrase_anchor(failureMs, beatMs)
{
	global genshin_play_array
	searchStart := Max(0, failureMs - beatMs * 6)
	latestAllowed := failureMs - beatMs * 0.85
	bestMs := -1
	previousEnd := 0
	index := 1
	while(index <= genshin_play_array.Length())
	{
		count := chord_humanize_group_count(index)
		if(count < 1)
		{
			index += 1
			continue
		}
		baseDelay := genshin_play_array[index].delay
		groupEnd := baseDelay, selectedCount := 0
		Loop, %count%
		{
			elem := genshin_play_array[index + A_Index - 1]
			if(!voice_event_allowed(elem))
				continue
			selectedCount += 1
			elemEnd := elem.delay + elem.time - play_release_lead_ms(elem.time)
			if(elemEnd > groupEnd)
				groupEnd := elemEnd
		}
		restBefore := Max(0, baseDelay - previousEnd)
		if(selectedCount && baseDelay >= searchStart && baseDelay <= latestAllowed
		&& restBefore >= beatMs * 0.32)
			bestMs := baseDelay
		if(baseDelay > latestAllowed)
			break
		if(selectedCount)
			previousEnd := Max(previousEnd, groupEnd)
		index += count
	}
	return bestMs
}

struggle_begin_replay(failureMs, beatMs, requestedTarget := "")
{
	global genshin_pressed_p, genshin_resume_array, live_playhead_ms, live_last_tick_ms
	global playback_seek_ms, playback_pending_seek_ms, startTime
	global struggle_replay_active, struggle_replay_start_ms, struggle_replay_end_ms
	global struggle_replay_pass, struggle_replay_max_passes, struggle_handled_index
	global struggle_last_scheduled_onset,struggle_previous_group_delay,struggle_previous_group_end_ms,struggle_last_lead_pitch
	if(failureMs < beatMs * 1.25)
		return 0
	target := human_play_replay_target(failureMs,beatMs,requestedTarget)
	if(!IsObject(target))
		return 0
	targetMs := target.delay, targetIndex := target.index
	if(!struggle_replay_active)
	{
		struggle_replay_pass := 1
		Random, repeatRoll, 1, 100
		struggle_replay_max_passes := repeatRoll <= 28 ? 2 : 1
		struggle_replay_end_ms := failureMs
	} else {
		struggle_replay_pass += 1
	}
	struggle_replay_active := 1
	struggle_replay_start_ms := targetMs
	struggle_handled_index := 0
	struggle_last_scheduled_onset := -999999
	struggle_previous_group_delay := -999999, struggle_previous_group_end_ms := -999999
	struggle_last_lead_pitch := ""
	genshin_release_all_notes()
	chord_humanize_clear_pending()
	human_play_clear_pending(0)
	genshin_resume_array := Array()
	genshin_pressed_p := targetIndex
	live_playhead_ms := targetMs
	live_last_tick_ms := genshin_now_ms()
	startTime := live_last_tick_ms - targetMs
	playback_seek_ms := targetMs
	playback_pending_seek_ms := targetMs
	if(struggle_replay_pass = 1)
		Random, stopMs, 320, 650
	else
		Random, stopMs, 180, 360
	struggle_hold(stopMs)
	return 1
}

human_play_fake_start(startIndex, count, metrics)
{
	global genshin_play_array, struggle_handled_index, struggle_last_action
	leadNote := ""
	Loop, %count%
	{
		elem := genshin_play_array[startIndex + A_Index - 1]
		if(elem.pitch = metrics.lead)
		{
			leadNote := elem.note
			break
		}
	}
	if(leadNote = "" || !chord_humanize_target_active())
		return 0
	human_play_queue_generated(human_play_lead_event(metrics), leadNote, metrics.lead, metrics.baseDelay, 65, "falseStart")
	Random, pauseRatio, 32, 62
	pauseMs := struggle_clamp(metrics.beatMs * pauseRatio / 100.0, 170, 420)
	struggle_handled_index := startIndex
	struggle_last_action := "falseStart"
	struggle_set_state("mistake", -8)
	struggle_hold(pauseMs, pauseMs >= 220)
	statubar_txt("Human Play: false start | entering the phrase again")
	return 1
}

struggle_schedule_chord(startIndex, count, nextDelay, metrics)
{
	global genshin_play_array
	count := metrics.group.Length()
	if(count < 2)
		return 0
	group := chord_humanize_sort_by_pitch(metrics.group)
	anchor := group[group.Length()]
	group.RemoveAt(group.Length())
	group.InsertAt(1, anchor)
	baseDelay := metrics.baseDelay
	maxSpread := Min(120, Round(metrics.beatMs * 0.22))
	if(nextDelay > baseDelay)
		maxSpread := Min(maxSpread, Round((nextDelay - baseDelay) * 0.42))
	Loop, %count%
	{
		elem := group[A_Index]
		releaseAt := baseDelay + elem.time - play_release_lead_ms(elem.time)
		maxSpread := Min(maxSpread, Floor(releaseAt - baseDelay - 20))
	}
	if(maxSpread < 28)
		return 0
	Random, spreadRatio, 78, 100
	totalSpread := Round(maxSpread * spreadRatio / 100.0)
	Loop, %count%
	{
		elem := group[A_Index]
		offset := count > 1 ? Round(totalSpread * (A_Index - 1) / (count - 1)) : 0
		releaseAt := baseDelay + elem.time - play_release_lead_ms(elem.time)
		played := {"delay":baseDelay + offset, "time":Max(1, elem.time - offset)
			, "note":elem.note, "pitch":elem.HasKey("pitch") ? elem.pitch : 0
			, "voiceMask":voice_event_mask(elem)
			, "releaseAt":releaseAt, "humanized":1, "struggle":1
			, "humanPlay":1, "humanOriginal":1, "humanKind":"lateChord"}
		human_play_pending_push(played)
	}
	return 1
}

human_play_pending_push(elem)
{
	global human_play_pending_array
	elem := human_play_shape_event(elem)
	insertIndex := human_play_pending_array.Length() + 1
	Loop, % human_play_pending_array.Length()
	{
		if(elem.delay < human_play_pending_array[A_Index].delay)
		{
			insertIndex := A_Index
			break
		}
	}
	human_play_pending_array.InsertAt(insertIndex, elem)
}

human_play_clear_pending(keepOriginal := 0)
{
	global human_play_pending_array
	if(!keepOriginal)
	{
		human_play_pending_array := Array()
		return
	}
	kept := Array()
	For _, elem in human_play_pending_array
	{
		if(elem.HasKey("humanOriginal") && elem.humanOriginal)
			kept.Push(elem)
	}
	human_play_pending_array := kept
}

human_play_play_pending(deltaMs)
{
	global human_play_pending_array,struggle_pause_until_ms
	if(struggle_pause_until_ms>genshin_now_ms())
		return
	while(human_play_pending_array.Length() > 0
	&& deltaMs >= human_play_pending_array[1].delay)
	{
		elem := human_play_pending_array[1]
		human_play_pending_array.RemoveAt(1)
		if(chord_humanize_target_active() && voice_event_allowed(elem))
		{
			note_release(elem)
			note_play(elem)
		}
	}
}

human_play_make_event(elem, scheduledDelay, durationScale, kind, isOriginal := 1)
{
	duration := Max(35, Round(elem.time * durationScale))
	releaseAt := scheduledDelay + duration - play_release_lead_ms(duration)
	if(releaseAt <= scheduledDelay)
		releaseAt := scheduledDelay + Max(20, Round(duration * 0.60))
	return {"delay":Round(scheduledDelay), "time":duration
		, "note":elem.note, "pitch":elem.HasKey("pitch") ? elem.pitch : 0
		, "voiceMask":voice_event_mask(elem), "releaseAt":Round(releaseAt)
		, "humanized":1, "humanPlay":1, "humanOriginal":isOriginal
		, "humanKind":kind}
}

human_play_schedule_group(startIndex, count, offsetMs := 0
	, kind := "timing", durationScale := 1.0, mode := "all", catchUpMs := 0)
{
	global genshin_play_array, struggle_last_scheduled_onset, chord_humanize_enabled
	if(count < 1)
		return 0
	baseDelay := genshin_play_array[startIndex].delay
	scheduledDelay := Round(baseDelay + Max(0, offsetMs))
	if(struggle_last_scheduled_onset > -900000
	&& scheduledDelay < struggle_last_scheduled_onset + 30)
		scheduledDelay := struggle_last_scheduled_onset + 30

	group := Array()
	group := human_play_selected_group(startIndex, count)
	if(!group.Length())
		return 0
	sorted := chord_humanize_sort_by_pitch(group)
	highestPitch := sorted[sorted.Length()].pitch
	omitNote := ""
	if(mode = "missInner" && sorted.Length() >= 3)
	{
		Random, omitIndex, 1, % sorted.Length() - 1
		omitNote := sorted[omitIndex].note
	}

	chordOffsets := human_play_chord_offsets(group, kind, baseDelay)
	playedCount := 0
	For groupIndex, elem in group
	{
		if(mode = "melody" && elem.pitch != highestPitch)
			continue
		if(omitNote != "" && elem.note = omitNote)
			continue
		played := human_play_make_event(elem, scheduledDelay+chordOffsets[groupIndex], durationScale, kind, 1)
		human_play_pending_push(played)
		playedCount += 1
	}
	if(omitNote != "" && catchUpMs > 0)
	{
		For _, elem in group
		{
			if(elem.note != omitNote)
				continue
			catchDelay := scheduledDelay + catchUpMs
			played := human_play_make_event(elem, catchDelay, 0.78
				, "catchUp", 1)
			human_play_pending_push(played)
			break
		}
	}
	if(playedCount <= 0)
		return 0
	struggle_last_scheduled_onset := scheduledDelay
	return 1
}

human_play_schedule_hand_lag(startIndex, count, nextDelay, metrics)
{
	global genshin_play_array, struggle_last_scheduled_onset
	if(count < 2)
		return 0
	hands := chord_humanize_classify_hands(metrics.group)
	if(!hands.twoHand)
		return struggle_schedule_chord(startIndex, count, nextDelay, metrics)

	Random, leadRoll, 1, 100
	rightFirst := leadRoll <= 68
	Random, handGapRatio, 5, 13
	handGap := struggle_clamp(metrics.beatMs * handGapRatio / 100.0, 22, 90)
	baseDelay := metrics.baseDelay
	if(nextDelay > baseDelay)
		handGap := Min(handGap, Max(18, nextDelay - baseDelay - 32))

	first := rightFirst ? hands.right : hands.left
	second := rightFirst ? hands.left : hands.right
	For _, elem in first
		human_play_pending_push(human_play_make_event(elem, baseDelay, 1.0
			, "handLag", 1))
	For _, elem in second
		human_play_pending_push(human_play_make_event(elem, baseDelay + handGap
			, 0.94, "handLag", 1))
	struggle_last_scheduled_onset := baseDelay
	return 1
}

struggle_set_state(state, confidenceDelta := 0)
{
	global struggle_state, struggle_confidence
	struggle_state := state
	struggle_confidence := struggle_clamp(struggle_confidence + confidenceDelta, 15, 95)
}

human_play_start_stumble(metrics)
{
	global struggle_stumble_offsets, struggle_stumble_step, struggle_last_action
	if(struggle_last_action = "stumble")
		return 0
	Random, count, 4, 6
	Random, strength, 88, 125
	ratios := Array(8, 20, 4, 31, 13, 3)
	struggle_stumble_offsets := Array()
	Loop, %count%
	{
		Random, jitter, -8, 10
		ratio := Max(2, ratios[A_Index] * strength / 100.0 + jitter)
		struggle_stumble_offsets.Push(Round(metrics.beatMs * ratio / 100.0))
	}
	struggle_stumble_step := 1
	struggle_last_action := "stumble"
	struggle_set_state("nervous", -4)
	statubar_txt("Human Play: nervous | uneven note gaps")
	return 1
}

human_play_apply_stumble(startIndex, count, nextDelay, metrics)
{
	global struggle_stumble_offsets, struggle_stumble_step
	if(struggle_stumble_step < 1
	|| struggle_stumble_step > struggle_stumble_offsets.Length())
		return 0
	offset := struggle_stumble_offsets[struggle_stumble_step]
	if(nextDelay > metrics.baseDelay)
		offset := Min(offset, Max(0, nextDelay - metrics.baseDelay - 30))
	Random, durationRatio, 84, 108
	if(!human_play_schedule_group(startIndex, count, offset, "stumble"
		, durationRatio / 100.0))
		return 0
	struggle_stumble_step += 1
	if(struggle_stumble_step > struggle_stumble_offsets.Length())
	{
		struggle_stumble_offsets := Array()
		struggle_stumble_step := 0
		struggle_set_state("recovery", 2)
		statubar_txt("Human Play: recovering the pulse")
	}
	return 2
}

human_play_apply_catchup(startIndex, count, nextDelay, metrics)
{
	global struggle_last_scheduled_onset, struggle_stumble_step
	if(struggle_stumble_step > 0 || struggle_last_scheduled_onset < -900000)
		return 0
	minOnset := struggle_last_scheduled_onset + 30
	if(minOnset <= metrics.baseDelay)
		return 0
	offset := minOnset - metrics.baseDelay
	if(nextDelay > metrics.baseDelay)
		offset := Min(offset, Max(0, nextDelay - metrics.baseDelay - 30))
	if(offset <= 0)
		return 0
	if(human_play_schedule_group(startIndex, count, offset, "recovery", 0.96))
		return 2
	return 0
}

human_play_pitch_is_diatonic(pitch)
{
	pc := Mod(pitch, 12)
	return pc = 0 || pc = 2 || pc = 4 || pc = 5
		|| pc = 7 || pc = 9 || pc = 11
}

human_play_diatonic_pitches()
{
	global genshin_note_map
	pitches := Array()
	For pitchKey, mappedNote in genshin_note_map
	{
		pitch := pitchKey + 0
		if(!human_play_pitch_is_diatonic(pitch))
			continue
		insertIndex := pitches.Length() + 1
		Loop, % pitches.Length()
		{
			if(pitch < pitches[A_Index])
			{
				insertIndex := A_Index
				break
			}
		}
		pitches.InsertAt(insertIndex, pitch)
	}
	return pitches
}

human_play_next_group_lead(startIndex)
{
	future := human_play_next_selected(startIndex)
	return IsObject(future) ? future.lead : ""
}

human_play_schedule_scale_fill(startIndex, count, nextDelay, metrics)
{
	global genshin_play_array, genshin_note_map
	global struggle_improv_next_ms, struggle_confidence, struggle_last_action
	global struggle_state, human_play_test_force
	if(nextDelay <= 0 || metrics.baseDelay < struggle_improv_next_ms)
		return 0
	if(struggle_confidence < 70 || struggle_last_action = "scaleRun"
	|| (struggle_state != "steady" && struggle_state != "confident"))
		return 0
	minRest := Max(320, metrics.beatMs * 0.85)
	if(metrics.restAfter < minRest)
		return 0

	Random, chance, 1, 100
	if(!human_play_test_force && chance > 38)
		return 0
	nextIndex := startIndex + count
	targetPitch := human_play_next_group_lead(nextIndex)
	if(targetPitch = "")
		return 0
	pitches := human_play_diatonic_pitches()
	if(pitches.Length() < 5)
		return 0

	guardMs := struggle_clamp(metrics.beatMs * 0.14, 60, 105)
	fillStart := metrics.groupEnd + struggle_clamp(metrics.beatMs * 0.08, 35, 70)
	fillEnd := nextDelay - guardMs
	available := fillEnd - fillStart
	if(available < minRest * 0.70)
		return 0
	stepMs := struggle_clamp(metrics.beatMs * 0.18, 65, 135)
	maxNotes := Min(9, Floor(available / stepMs))
	if(maxNotes < 3)
		return 0
	Random, desired, 3, %maxNotes%

	targetIndex := 0
	Loop, % pitches.Length()
	{
		if(pitches[A_Index] >= targetPitch)
		{
			targetIndex := A_Index
			break
		}
	}
	if(targetIndex = 0)
		targetIndex := pitches.Length()

	ascending := targetPitch >= metrics.lead
	if(ascending && targetIndex - desired < 1)
		ascending := 0
	if(!ascending && targetIndex + desired > pitches.Length())
		ascending := 1
	if(ascending)
		startPitchIndex := Max(1, targetIndex - desired)
	else
		startPitchIndex := Min(pitches.Length(), targetIndex + desired)

	run := Array()
	index := startPitchIndex
	Loop, %desired%
	{
		if(index < 1 || index > pitches.Length() || index = targetIndex)
			break
		run.Push(pitches[index])
		index += ascending ? 1 : -1
	}
	if(run.Length() < 3)
		return 0

	actualStep := Min(stepMs, Floor(available / run.Length()))
	onset := fillEnd - actualStep * (run.Length() - 1)
	if(onset < fillStart)
		onset := fillStart
	For _, pitch in run
	{
		if(!genshin_note_map.HasKey(pitch))
			continue
		duration := struggle_clamp(actualStep * 0.62, 45, 105)
		elem := {"delay":Round(onset), "time":Round(duration)
			, "note":genshin_note_map[pitch], "pitch":pitch, "voiceMask":human_play_lead_mask(metrics)}
		played := human_play_make_event(elem, onset, 1.0, "scaleRun", 0)
		human_play_pending_push(played)
		onset += actualStep
	}
	struggle_last_action := "scaleRun"
	struggle_set_state("confident", 3)
	struggle_arm_improv(metrics.baseDelay)
	statubar_txt("Human Play: confident | improvised scale run")
	return 1
}

human_play_schedule_neighbor_fill(startIndex, count, nextDelay, metrics)
{
	global genshin_note_map, struggle_improv_next_ms
	global struggle_confidence, struggle_state, struggle_last_action
	global human_play_test_force
	if(nextDelay <= 0 || metrics.baseDelay < struggle_improv_next_ms)
		return 0
	if(struggle_confidence < 74
	|| (struggle_state != "steady" && struggle_state != "confident"))
		return 0
	if(metrics.restAfter < Max(240, metrics.beatMs * 0.48))
		return 0
	Random, chance, 1, 100
	if(!human_play_test_force && chance > 24)
		return 0

	targetPitch := human_play_next_group_lead(startIndex + count)
	if(targetPitch = "")
		return 0
	pitches := human_play_diatonic_pitches()
	targetIndex := 0
	Loop, % pitches.Length()
	{
		if(pitches[A_Index] >= targetPitch)
		{
			targetIndex := A_Index
			break
		}
	}
	if(targetIndex = 0)
		targetIndex := pitches.Length()
	neighbors := Array()
	if(targetIndex > 1)
		neighbors.Push(pitches[targetIndex - 1])
	if(targetIndex < pitches.Length())
	{
		Random, turnRoll, 1, 100
		if(turnRoll <= 45)
			neighbors.Push(pitches[targetIndex + 1])
	}
	if(neighbors.Length() < 1)
		return 0

	stepMs := struggle_clamp(metrics.beatMs * 0.16, 65, 110)
	guardMs := struggle_clamp(metrics.beatMs * 0.12, 55, 90)
	onset := nextDelay - guardMs - stepMs * neighbors.Length()
	if(onset < metrics.groupEnd + 35)
		return 0
	For _, pitch in neighbors
	{
		if(!genshin_note_map.HasKey(pitch))
			continue
		duration := struggle_clamp(stepMs * 0.58, 42, 80)
		elem := {"delay":Round(onset), "time":Round(duration)
			, "note":genshin_note_map[pitch], "pitch":pitch, "voiceMask":human_play_lead_mask(metrics)}
		human_play_pending_push(human_play_make_event(elem, onset, 1.0
			, "neighborTurn", 0))
		onset += stepMs
	}
	struggle_last_action := "neighborTurn"
	struggle_set_state("confident", 2)
	struggle_arm_improv(metrics.baseDelay)
	statubar_txt("Human Play: confident | added a neighbor turn")
	return 1
}

human_play_apply_mild(startIndex, count, nextDelay, metrics)
{
	global struggle_mild_next_ms, struggle_last_action
	if(metrics.baseDelay < struggle_mild_next_ms)
		return 0
	struggle_arm_mild(metrics.baseDelay)
	Random, actionRoll, 1, 100

	if(actionRoll <= 42 && human_play_start_stumble(metrics))
		return human_play_apply_stumble(startIndex, count, nextDelay, metrics)

	if(actionRoll <= 60 && metrics.restBefore >= metrics.beatMs * 0.35)
	{
		Random, breathRatio, 7, 19
		offset := struggle_clamp(metrics.beatMs * breathRatio / 100.0, 35, 110)
		if(nextDelay > metrics.baseDelay)
			offset := Min(offset, Max(0, nextDelay - metrics.baseDelay - 35))
		Random, durationRatio, 94, 112
		if(offset > 0 && human_play_schedule_group(startIndex, count, offset
			, "phraseBreath", durationRatio / 100.0))
		{
			struggle_last_action := "phraseBreath"
			struggle_set_state("steady", 1)
			statubar_txt("Human Play: phrase breath")
			return 2
		}
	}

	if(actionRoll <= 76 && count >= 2)
	{
		if(human_play_schedule_hand_lag(startIndex, count, nextDelay, metrics))
		{
			struggle_last_action := "handLag"
			struggle_set_state("steady", 1)
			statubar_txt("Human Play: hands landing apart")
			return 2
		}
	}

	if(actionRoll <= 89 && count >= 3)
	{
		catchUpMax := nextDelay > metrics.baseDelay
			? nextDelay - metrics.baseDelay - 45 : Round(metrics.beatMs * 0.30)
		Random, catchRatio, 14, 32
		catchUp := Min(catchUpMax, metrics.beatMs * catchRatio / 100.0)
		if(catchUp >= 70 && human_play_schedule_group(startIndex, count, 0
			, "missInner", 0.94, "missInner", Round(catchUp)))
		{
			struggle_last_action := "missInner"
			struggle_set_state("nervous", -2)
			statubar_txt("Human Play: missed an inner note | caught it late")
			return 2
		}
	}

	Random, durationRatio, 78, 116
	if(human_play_schedule_group(startIndex, count, 0, "touch"
		, durationRatio / 100.0))
	{
		struggle_last_action := "touch"
		struggle_set_state("steady", 1)
		statubar_txt("Human Play: uneven finger release")
		return 2
	}
	return 0
}

struggle_prepare_group(startIndex, count, nextDelay := 0)
{
	global struggle_enabled
	if(!struggle_enabled)
		return 0
	return human_play_perform_group(startIndex, count, nextDelay)
}

struggle_record_group(startIndex, count)
{
	global genshin_play_array, struggle_last_lead_pitch
	global struggle_previous_group_delay, struggle_previous_group_end_ms
	global struggle_last_scheduled_onset
	highest := -9999
	groupEnd := 0
	Loop, %count%
	{
		elem := genshin_play_array[startIndex + A_Index - 1]
		if(!voice_event_allowed(elem))
			continue
		pitch := elem.HasKey("pitch") ? elem.pitch + 0 : 0
		if(pitch > highest)
			highest := pitch
		elemEnd := elem.delay + elem.time - play_release_lead_ms(elem.time)
		if(elemEnd > groupEnd)
			groupEnd := elemEnd
	}
	if(highest = -9999)
		return
	if(highest > -9999)
		struggle_last_lead_pitch := highest
	baseDelay := genshin_play_array[startIndex].delay
	struggle_previous_group_delay := baseDelay
	struggle_previous_group_end_ms := groupEnd
	if(struggle_last_scheduled_onset < baseDelay)
		struggle_last_scheduled_onset := baseDelay
}

chord_humanize_group_count(startIndex)
{
	global genshin_play_array
	if(startIndex < 1 || startIndex > genshin_play_array.Length())
		return 0
	baseDelay := genshin_play_array[startIndex].delay
	count := 0
	index := startIndex
	while(index <= genshin_play_array.Length() && genshin_play_array[index].delay = baseDelay)
	{
		if(!genshin_play_array[index].note)
			return 0
		count += 1
		index += 1
	}
	return count
}

chord_humanize_adjacent_chord_gap(startIndex, count)
{
	global genshin_play_array
	baseDelay := genshin_play_array[startIndex].delay
	nearestGap := 0

	nextIndex := startIndex + count
	if(nextIndex <= genshin_play_array.Length() && chord_humanize_group_count(nextIndex) >= 2)
	{
		gap := genshin_play_array[nextIndex].delay - baseDelay
		if(gap > 0)
			nearestGap := gap
	}

	previousIndex := startIndex - 1
	if(previousIndex >= 1)
	{
		previousDelay := genshin_play_array[previousIndex].delay
		previousStart := previousIndex
		while(previousStart > 1 && genshin_play_array[previousStart - 1].delay = previousDelay)
			previousStart -= 1
		previousCount := previousIndex - previousStart + 1
		if(previousCount >= 2)
		{
			gap := baseDelay - previousDelay
			if(gap > 0 && (nearestGap = 0 || gap < nearestGap))
				nearestGap := gap
		}
	}
	return nearestGap
}

chord_humanize_shuffle(ByRef group)
{
	global chord_humanize_last_order
	count := group.Length()
	if(count <= 1)
		return

	Loop, 4
	{
		attempt := A_Index
		Loop, % count - 1
		{
			index := count - A_Index + 1
			Random, swapIndex, 1, %index%
			if(swapIndex != index)
			{
				temp := group[index]
				group[index] := group[swapIndex]
				group[swapIndex] := temp
			}
		}

		highestPitch := -9999
		lowestPitch := 9999
		highestIndex := 1
		lowestIndex := 1
		Loop, %count%
		{
			pitch := group[A_Index].HasKey("pitch") ? group[A_Index].pitch : 0
			if(pitch > highestPitch)
			{
				highestPitch := pitch
				highestIndex := A_Index
			}
			if(pitch < lowestPitch)
			{
				lowestPitch := pitch
				lowestIndex := A_Index
			}
		}

		; Human block chords favor melody lead, with occasional bass/inner anticipation.
		Random, leadRoll, 1, 100
		if(leadRoll <= 70 || count = 1)
		{
			firstIndex := highestIndex
		} else if(leadRoll <= 90 || count = 2) {
			firstIndex := lowestIndex
		} else {
			innerIndexes := Array()
			Loop, %count%
			{
				if(A_Index != highestIndex && A_Index != lowestIndex)
					innerIndexes.Push(A_Index)
			}
			if(innerIndexes.Length() > 0)
			{
				Random, innerChoice, 1, % innerIndexes.Length()
				firstIndex := innerIndexes[innerChoice]
			} else {
				firstIndex := lowestIndex
			}
		}
		if(firstIndex != 1)
		{
			temp := group[1]
			group[1] := group[firstIndex]
			group[firstIndex] := temp
		}

		; When another voice anticipates, keep the melody second to protect recognition.
		if(group[1].pitch != highestPitch && count >= 2)
		{
			highestIndex := 0
			Loop, %count%
			{
				if(group[A_Index].pitch = highestPitch)
				{
					highestIndex := A_Index
					break
				}
			}
			if(highestIndex > 0 && highestIndex != 2)
			{
				temp := group[2]
				group[2] := group[highestIndex]
				group[highestIndex] := temp
			}
		}

		signature := ""
		Loop, %count%
			signature .= (A_Index > 1 ? "|" : "") group[A_Index].note
		if(signature != chord_humanize_last_order || attempt >= 4)
			break
	}
	chord_humanize_last_order := signature
}

chord_humanize_sort_by_pitch(group)
{
	sorted := Array()
	Loop, % group.Length()
	{
		elem := group[A_Index]
		insertIndex := sorted.Length() + 1
		Loop, % sorted.Length()
		{
			if(elem.pitch < sorted[A_Index].pitch)
			{
				insertIndex := A_Index
				break
			}
		}
		sorted.InsertAt(insertIndex, elem)
	}
	return sorted
}

chord_humanize_classify_hands(group)
{
	sorted := chord_humanize_sort_by_pitch(group)
	count := sorted.Length()
	result := {"twoHand":0, "single":sorted, "left":Array(), "right":Array(), "split":0}
	if(count < 2)
		return result

	span := sorted[count].pitch - sorted[1].pitch
	largestGap := 0
	Loop, % count - 1
	{
		gap := sorted[A_Index + 1].pitch - sorted[A_Index].pitch
		if(gap > largestGap)
			largestGap := gap
	}

	if(count = 2 && span < 10)
		return result
	if(count <= 3 && span <= 9 && largestGap < 7)
		return result
	if(count = 4 && span <= 12 && largestGap < 7)
		return result

	bestScore := -99999
	bestSplit := 0
	Loop, % count - 1
	{
		split := A_Index
		leftCount := split
		rightCount := count - split
		boundaryGap := sorted[split + 1].pitch - sorted[split].pitch
		leftSpan := sorted[split].pitch - sorted[1].pitch
		rightSpan := sorted[count].pitch - sorted[split + 1].pitch
		score := boundaryGap * 3.0
		score -= Max(0, leftSpan - 12) * 4.0
		score -= Max(0, rightSpan - 12) * 4.0
		score -= Abs(leftCount - rightCount) * 1.5
		if(leftCount = 1 && boundaryGap >= 7)
			score += 4
		if(rightCount = 1 && boundaryGap >= 7)
			score += 2
		if(score > bestScore)
		{
			bestScore := score
			bestSplit := split
		}
	}
	if(bestSplit <= 0)
		return result

	Loop, %count%
	{
		if(A_Index <= bestSplit)
			result.left.Push(sorted[A_Index])
		else
			result.right.Push(sorted[A_Index])
	}
	result.twoHand := 1
	result.split := bestSplit
	return result
}

chord_humanize_order_hand(ByRef hand, anchor)
{
	count := hand.Length()
	if(count <= 1)
		return
	Loop, % count - 1
	{
		index := count - A_Index + 1
		Random, swapIndex, 1, %index%
		if(swapIndex != index)
		{
			temp := hand[index]
			hand[index] := hand[swapIndex]
			hand[swapIndex] := temp
		}
	}

	anchorPitch := hand[1].pitch
	anchorIndex := 1
	Loop, %count%
	{
		if((anchor = "high" && hand[A_Index].pitch > anchorPitch)
			|| (anchor = "low" && hand[A_Index].pitch < anchorPitch))
		{
			anchorPitch := hand[A_Index].pitch
			anchorIndex := A_Index
		}
	}
	Random, anchorRoll, 1, 100
	anchorSlot := anchorRoll <= 80 ? 1 : 2
	if(anchorIndex != anchorSlot)
	{
		temp := hand[anchorSlot]
		hand[anchorSlot] := hand[anchorIndex]
		hand[anchorIndex] := temp
	}
}

chord_humanize_append_hand(ByRef ordered, ByRef offsets, hand, startOffset, innerGap)
{
	currentOffset := startOffset
	Loop, % hand.Length()
	{
		ordered.Push(hand[A_Index])
		offsets.Push(Round(currentOffset))
		if(A_Index < hand.Length())
		{
			gapMin := Max(3, Round(innerGap * 0.70))
			gapMax := Max(gapMin, Round(innerGap * 1.30))
			Random, handGap, %gapMin%, %gapMax%
			currentOffset += handGap
		}
	}
	return currentOffset
}

chord_humanize_build_two_hand(ByRef ordered, ByRef offsets, hands, beatMs, maxSpread, baseDelay)
{
	global chord_humanize_last_hand_mode, chord_humanize_last_two_hand_delay
	if(!hands.twoHand || maxSpread < 18)
		return 0
	left := hands.left
	right := hands.right
	chord_humanize_order_hand(left, "low")
	chord_humanize_order_hand(right, "high")

	innerGap := Round(beatMs * 0.014)
	if(innerGap < 4)
		innerGap := 4
	else if(innerGap > 10)
		innerGap := 10

	handMode := ""
	reuseMode := chord_humanize_last_hand_mode != "" && baseDelay - chord_humanize_last_two_hand_delay <= beatMs * 0.60
	if(reuseMode)
	{
		Random, reuseRoll, 1, 100
		if(reuseRoll <= 80)
			handMode := chord_humanize_last_hand_mode
	}
	if(handMode = "")
	{
		Random, handRoll, 1, 100
		if(handRoll <= 60)
			handMode := "right"
		else if(handRoll <= 85)
			handMode := "left"
		else {
			Random, nearSide, 0, 1
			handMode := nearSide ? "nearRight" : "nearLeft"
		}
	}
	nearTogether := InStr(handMode, "near") = 1
	rightLeads := InStr(handMode, "Right") || handMode = "right"
	if(nearTogether)
	{
		nearMin := Max(8, Round(beatMs * 0.018))
		if(nearMin > 18)
			nearMin := 18
		nearMax := Min(18, Max(nearMin, Round(beatMs * 0.036)))
		Random, secondStart, %nearMin%, %nearMax%
	} else {
		handGapMin := Round(beatMs * 0.05)
		handGapMax := Round(beatMs * 0.08)
		if(handGapMin < 18)
			handGapMin := 18
		else if(handGapMin > 55)
			handGapMin := 55
		if(handGapMax < handGapMin)
			handGapMax := handGapMin
		else if(handGapMax > 55)
			handGapMax := 55
		Random, secondStart, %handGapMin%, %handGapMax%
	}
	chord_humanize_last_hand_mode := handMode
	chord_humanize_last_two_hand_delay := baseDelay

	if(rightLeads)
	{
		chord_humanize_append_hand(ordered, offsets, right, 0, innerGap)
		chord_humanize_append_hand(ordered, offsets, left, secondStart, innerGap)
	} else {
		chord_humanize_append_hand(ordered, offsets, left, 0, innerGap)
		chord_humanize_append_hand(ordered, offsets, right, secondStart, innerGap)
	}

	totalOffset := 0
	Loop, % offsets.Length()
	{
		if(offsets[A_Index] > totalOffset)
			totalOffset := offsets[A_Index]
	}
	if(totalOffset > maxSpread)
	{
		scale := maxSpread / totalOffset
		Loop, % offsets.Length()
			offsets[A_Index] := Round(offsets[A_Index] * scale)
	}
	return 1
}

chord_humanize_pending_push(elem)
{
	global chord_humanize_pending_array
	insertIndex := chord_humanize_pending_array.Length() + 1
	Loop, % chord_humanize_pending_array.Length()
	{
		if(elem.delay < chord_humanize_pending_array[A_Index].delay)
		{
			insertIndex := A_Index
			break
		}
	}
	chord_humanize_pending_array.InsertAt(insertIndex, elem)
}

chord_humanize_schedule_group(startIndex, count, nextDelay := 0)
{
	global genshin_play_array
	global chord_humanize_min_hold_ms, chord_humanize_min_gap_ms, chord_humanize_max_gap_ms
	global chord_humanize_min_spread_ms, chord_humanize_max_spread_ms
	if(count < 2)
		return 0

	group := Array()
	baseDelay := genshin_play_array[startIndex].delay
	maxSpread := chord_humanize_max_spread_ms
	Loop, %count%
	{
		elem := genshin_play_array[startIndex + A_Index - 1]
		if(voice_event_allowed(elem))
		{
			group.Push(elem)
			releaseAt := baseDelay + elem.time - play_release_lead_ms(elem.time)
			available := Floor(releaseAt - baseDelay - chord_humanize_min_hold_ms)
			if(available < maxSpread)
				maxSpread := available
		}
	}
	activeCount := group.Length()
	if(activeCount < 2)
		return 0

	beatMs := live_current_beat_ms(baseDelay)
	spreadCap := Round(beatMs * 0.09)
	if(spreadCap < chord_humanize_min_spread_ms)
		spreadCap := chord_humanize_min_spread_ms
	else if(spreadCap > chord_humanize_max_spread_ms)
		spreadCap := chord_humanize_max_spread_ms
	if(spreadCap < maxSpread)
		maxSpread := spreadCap
	if(nextDelay > baseDelay)
	{
		nextAvailable := Floor(nextDelay - baseDelay - 2)
		if(nextAvailable < maxSpread)
			maxSpread := nextAvailable
	}
	adjacentChordGap := chord_humanize_adjacent_chord_gap(startIndex, count)
	if(adjacentChordGap > 0 && adjacentChordGap < beatMs * 0.75)
	{
		rapidChordCap := Round(adjacentChordGap * 0.25)
		if(rapidChordCap < maxSpread)
			maxSpread := rapidChordCap
	}
	if(maxSpread < chord_humanize_min_gap_ms)
		return 0

	baseGap := Round(beatMs * 0.032)
	if(baseGap < chord_humanize_min_gap_ms)
		baseGap := chord_humanize_min_gap_ms
	else if(baseGap > chord_humanize_max_gap_ms)
		baseGap := chord_humanize_max_gap_ms

	hands := chord_humanize_classify_hands(group)
	ordered := Array()
	offsets := Array()
	isTwoHand := chord_humanize_build_two_hand(ordered, offsets, hands, beatMs, maxSpread, baseDelay)
	if(isTwoHand)
	{
		group := ordered
	} else {
		chord_humanize_shuffle(group)
		offsets := Array(0)
		totalOffset := 0
		Loop, % activeCount - 1
		{
			gapMin := Max(chord_humanize_min_gap_ms, Round(baseGap * 0.75))
			gapMax := Max(gapMin, Round(baseGap * 1.25))
			Random, randomGap, %gapMin%, %gapMax%
			totalOffset += randomGap
			offsets.Push(totalOffset)
		}
		if(totalOffset > maxSpread)
		{
			scale := maxSpread / totalOffset
			Loop, % offsets.Length()
				offsets[A_Index] := Round(offsets[A_Index] * scale)
		}
	}

	Loop, %activeCount%
	{
		elem := group[A_Index]
		offset := offsets[A_Index]
		releaseAt := baseDelay + elem.time - play_release_lead_ms(elem.time)
		humanized := {"delay":baseDelay + offset
			, "time":Max(1, elem.time - offset)
			, "note":elem.note
			, "pitch":elem.HasKey("pitch") ? elem.pitch : 0
			, "voiceMask":voice_event_mask(elem)
			, "releaseAt":releaseAt
			, "twoHand":isTwoHand
			, "humanized":1}
		chord_humanize_pending_push(humanized)
	}
	return 1
}

chord_humanize_target_active()
{
	global global_mode, lyrio_active_hwnd, genshin_win_hwnd
	if(global_mode)
		return WinActive("ahk_id " lyrio_active_hwnd)
	return WinActive("ahk_id " genshin_win_hwnd)
}

chord_humanize_play_pending(deltaMs)
{
	global chord_humanize_pending_array
	while(chord_humanize_pending_array.Length() > 0 && deltaMs >= chord_humanize_pending_array[1].delay)
	{
		elem := chord_humanize_pending_array[1]
		chord_humanize_pending_array.RemoveAt(1)
		if(chord_humanize_target_active() && voice_event_allowed(elem))
		{
			note_release(elem)
			note_play(elem)
		}
	}
}

chord_humanize_clear_pending(resetOrder := 0)
{
	global chord_humanize_pending_array, chord_humanize_last_order
	global chord_humanize_last_hand_mode, chord_humanize_last_two_hand_delay
	chord_humanize_pending_array := Array()
	if(resetOrder)
	{
		chord_humanize_last_order := ""
		chord_humanize_last_hand_mode := ""
		chord_humanize_last_two_hand_delay := -999999
	}
}

chord_humanize_toggle(source := "")
{
	global chord_humanize_enabled, isBtn1Playing
	chord_humanize_enabled := !chord_humanize_enabled
	chord_humanize_update_button()
	state := chord_humanize_enabled ? "ON" : "OFF"
	message := "Human Chord " state
	if(isBtn1Playing)
		message .= " | applies next chord"
	statubar_txt(message)
}

build_genshin_play_report(array, merged := 0)
{
	report := {"count": array.Length(), "merged": merged, "peak": 0, "minGap": 0}
	if(array.Length() <= 0) {
		return report
	}
	windowStart := 1
	Loop, % array.Length()
	{
		curDelay := array[A_Index].delay
		while(windowStart < A_Index && curDelay - array[windowStart].delay > 1000)
		{
			windowStart += 1
		}
		curCount := A_Index - windowStart + 1
		if(curCount > report.peak) {
			report.peak := curCount
		}
		if(A_Index > 1)
		{
			gap := curDelay - array[A_Index-1].delay
			if(gap > 0 && (report.minGap = 0 || gap < report.minGap)) {
				report.minGap := gap
			}
		}
	}
	return report
}

load_yihuan_note_map()
{
	; 36-key piano: 3 chromatic octaves, C3-B5 / MIDI 48-83.
	noteMap := {}

	; Natural notes use the standard 21-key three-row layout.
	noteMap[48] := "z"
	noteMap[50] := "x"
	noteMap[52] := "c"
	noteMap[53] := "v"
	noteMap[55] := "b"
	noteMap[57] := "n"
	noteMap[59] := "m"
	noteMap[60] := "a"
	noteMap[62] := "s"
	noteMap[64] := "d"
	noteMap[65] := "f"
	noteMap[67] := "g"
	noteMap[69] := "h"
	noteMap[71] := "j"
	noteMap[72] := "q"
	noteMap[74] := "w"
	noteMap[76] := "e"
	noteMap[77] := "r"
	noteMap[79] := "t"
	noteMap[81] := "y"
	noteMap[83] := "u"

	; Semitones follow the game's UI: Shift raises a natural key, Ctrl lowers a natural key.
	noteMap[49] := "Shift+z"  ; C#3
	noteMap[51] := "Ctrl+c"   ; Eb3
	noteMap[54] := "Shift+v"  ; F#3
	noteMap[56] := "Shift+b"  ; G#3
	noteMap[58] := "Ctrl+m"   ; Bb3
	noteMap[61] := "Shift+a"  ; C#4
	noteMap[63] := "Ctrl+d"   ; Eb4
	noteMap[66] := "Shift+f"  ; F#4
	noteMap[68] := "Shift+g"  ; G#4
	noteMap[70] := "Ctrl+j"   ; Bb4
	noteMap[73] := "Shift+q"  ; C#5
	noteMap[75] := "Ctrl+e"   ; Eb5
	noteMap[78] := "Shift+r"  ; F#5
	noteMap[80] := "Shift+t"  ; G#5
	noteMap[82] := "Ctrl+u"   ; Bb5

	return noteMap
}

queue_game_note(noteTune, noteTime)
{
	global genshin_note_map, genshin_delay, genshin_output, genshin_play_array
	global voice_current_mask
	if(!genshin_note_map.HasKey(noteTune)) {
		return
	}
	mappedKey := genshin_note_map[noteTune]
	genshin_output.="[" Round(genshin_delay) "]-(" mappedKey ")-{" Round(noteTime) "}`n"
	genshin_play_array.Push({"delay":Round(genshin_delay),"time":Round(noteTime)
		,"note":mappedKey,"pitch":noteTune,"voiceMask":voice_current_mask})
	voice_record_note(voice_current_mask)
}

score_output_allowed()
{
	global score_output_muted
	return !score_output_muted
}

score_output_record_suppressed(elem)
{
	global score_output_suppressed_until_ms
	if(!IsObject(elem))
		return
	startMs := elem.HasKey("delay") ? elem.delay + 0 : 0
	durationMs := elem.HasKey("time") ? elem.time + 0 : 0
	endMs := startMs + Max(0, durationMs)
	if(endMs > score_output_suppressed_until_ms)
		score_output_suppressed_until_ms := endMs
}

score_output_capture_pressed_end()
{
	global genshin_pressed_array
	For _, elem in genshin_pressed_array
		score_output_record_suppressed(elem)
}

score_output_prepare_play()
{
	global score_output_suppressed_until_ms
	score_output_suppressed_until_ms := 0
	score_output_mute_update_button()
}

score_output_set_muted(muted, announce := 1, releaseNotes := 1)
{
	global score_output_muted, isBtn1Playing
	newState := muted ? 1 : 0
	if(newState = score_output_muted)
	{
		score_output_mute_update_button()
		return score_output_muted
	}
	score_output_muted := newState
	if(score_output_muted && releaseNotes)
	{
		score_output_capture_pressed_end()
		genshin_release_all_notes()
	}
	score_output_mute_update_button()
	if(announce)
	{
		if(score_output_muted)
			statubar_txt("Output MUTED | F9 game keys suppressed | F5 Sound On")
		else if(isBtn1Playing)
			statubar_txt("Output ON | resumed @" playback_format_ms(playback_get_current_ms()))
		else
			statubar_txt("Output ON | F9 game keys enabled")
	}
	return score_output_muted
}

score_output_mute_toggle(source := "", announce := 1)
{
	global isBtn1Playing, score_output_muted
	return score_output_set_muted(!score_output_muted, announce, isBtn1Playing)
}

score_output_tap_fast(note)
{
	if(!score_output_allowed())
		return 0
	game_note_send_fast(note, "tap")
	return 1
}

note_release(elem)
{
	global sendHistory, deltaMS, genshin_pressed_array, gDebug
	if(!IsObject(elem))
		return 0
	physicalKey := game_note_physical_key(elem.note)
	newArray := Array()
	released := 0, stillHeld := 0
	for _, owner in genshin_pressed_array
	{
		; A future attack is not an owner yet. Pre-attack cleanup must not
		; release an older overlapping note merely because its key matches.
		matches := owner=elem || (owner.HasKey("holdOwner") && elem.HasKey("holdOwner")
			&& owner.holdOwner=elem.holdOwner)
		if(matches)
			released := 1
		else
		{
			newArray.Push(owner)
			if(game_note_physical_key(owner.note)=physicalKey)
				stillHeld := 1
		}
	}
	if(!released)
		return 0
	genshin_pressed_array := newArray
	if(stillHeld)
		return 1
	send_key := game_note_send_text(elem.note, "up")
	if(gDebug)
		sendHistory.=Round(deltaMS) "ms " send_key "`n"
	if(elem.HasKey("humanized"))
		game_note_send_fast(elem.note, "up")
	else
		game_note_send(elem.note, "up")
	return 1
}
note_play(elem)
{
	global sendHistory, deltaMS, genshin_pressed_array, gDebug
	static holdSequence := 0
	if(!voice_event_allowed(elem))
		return 0
	if(!score_output_allowed())
	{
		score_output_record_suppressed(elem)
		return 0
	}
	send_key:=""
	holdMinMs := play_hold_min_ms()
	physicalKey := game_note_physical_key(elem.note)
	alreadyHeld := 0, lastAttack := -1
	for _, owner in genshin_pressed_array
		if(game_note_physical_key(owner.note)=physicalKey)
			alreadyHeld := 1, lastAttack := Max(lastAttack, owner.delay)
	if (alreadyHeld || elem.HasKey("humanized") || elem.HasKey("resume") || elem.time >= holdMinMs)
	{
		send_key:=game_note_send_text(elem.note, "down")
		; Rearticulate a later attack while keeping the older logical owners.
		; Same-onset duplicate voices share one physical attack.
		if(!alreadyHeld || elem.delay > lastAttack)
		{
			if(alreadyHeld)
				game_note_send_fast(elem.note, "up")
			if(elem.HasKey("humanized") || alreadyHeld)
				game_note_send_fast(elem.note, "down")
			else
				game_note_send(elem.note, "down")
		}
		held := elem.Clone()
		held.holdOwner := ++holdSequence
		genshin_pressed_array.Push(held)
	} else {
		send_key:=game_note_send_text(elem.note, "tap")
		game_note_send(elem.note, "tap")
	}
	if(gDebug) {
		sendHistory.=Round(deltaMS) "ms " send_key " " elem.time "ms`n"
	}
	return 1
}

game_note_physical_key(note)
{
	game_note_parts(note, modifier, keyName)
	StringLower, keyName, keyName
	return keyName
}

game_note_parts(note, ByRef modKey, ByRef keyName)
{
	modKey := ""
	keyName := note
	if(RegExMatch(note, "iO)^(Shift|Ctrl)\+(.+)$", m)) {
		modKey := m.Value(1)
		keyName := m.Value(2)
	}
}

game_note_send_text(note, action)
{
	local modKey, keyName
	game_note_parts(note, modKey, keyName)
	if(modKey != "") {
		if(action == "down")
			return "{" modKey " down}{" keyName " down}{" modKey " up}"
		if(action == "up")
			return "{" keyName " up}"
		return "{" modKey " down}{" keyName "}{" modKey " up}"
	}
	if(action == "down")
		return "{" keyName " down}"
	if(action == "up")
		return "{" keyName " up}"
	return "{" keyName "}"
}

game_note_send(note, action)
{
	send_key := game_note_send_text(note, action)
	Send, % send_key
}

game_note_send_fast(note, action)
{
	send_key := game_note_send_text(note, action)
	SetKeyDelay, 1, -1
	Send, % send_key
	keyDelayMs := play_key_delay_ms()
	keyPressMs := play_key_press_ms()
	SetKeyDelay, %keyDelayMs%, %keyPressMs%
}

genshin_now_ms()
{
	global freq
	DllCall("QueryPerformanceCounter", "Int64P", nowTime)
	Return nowTime//(freq/1000)
}

genshin_release_all_notes()
{
	global genshin_note_map, genshin_pressed_array
	genshin_pressed_array := Array()
	For k, v in genshin_note_map
	{
		game_note_send(v, "up")
	}
	game_note_send("Shift", "up")
	game_note_send("Ctrl", "up")
}

genshin_build_resume_from_offset(targetMs)
{
	global genshin_play_array, genshin_resume_array
	targetMs := playback_clamp_ms(targetMs)
	genshin_resume_array := Array()
	nextIndex := 1
	holdMinMs := play_hold_min_ms()
	Loop, % genshin_play_array.Length()
	{
		ev := genshin_play_array[A_Index]
		if(ev.delay < targetMs)
		{
			remainingTime := Round(ev.delay + ev.time - targetMs)
			if(ev.time >= holdMinMs && remainingTime > 40)
			{
				genshin_resume_array.Push({"delay":Round(targetMs), "time":remainingTime
					, "note":ev.note, "pitch":ev.HasKey("pitch") ? ev.pitch : 0
					, "voiceMask":voice_event_mask(ev), "resume":1})
			}
			nextIndex := A_Index + 1
			Continue
		}
		break
	}
	return nextIndex
}

genshin_pause()
{
	global startTime, genshin_pressed_array, genshin_pause_offset, genshin_resume_array
	global isBtn1Playing, isBtn1Paused, yihuan_play_key_delay_ms, yihuan_play_press_ms
	if(!isBtn1Playing)
	{
		Return
	}
	genshin_pause_offset := playback_get_current_ms()
	if(genshin_pause_offset < 0) {
		genshin_pause_offset := 0
	}
	genshin_resume_array := Array()
	For _, elem in genshin_pressed_array
	{
		remainingTime := Round(elem.delay + elem.time - genshin_pause_offset)
		if(remainingTime > 0)
		{
			genshin_resume_array.Push({"delay":Round(genshin_pause_offset), "time":remainingTime
				, "note":elem.note, "pitch":elem.HasKey("pitch") ? elem.pitch : 0
				, "voiceMask":voice_event_mask(elem), "resume":1})
		}
	}
	isBtn1Playing:=0
	isBtn1Paused:=1
	btn1update()
	SetTimer, genshin_main, Off
	SetKeyDelay, -1, -1
	genshin_release_all_notes()
	playback_stop_progress()
	playback_update_labels(genshin_pause_offset, 1)
	statubar_txt("已暂停 | F7 继续 · F10 显示/隐藏游戏 UI")
}

genshin_resume()
{
	global startTime, isBtn1Playing, isBtn1Paused, global_mode, lyrio_active_hwnd, gui_id
	global genshin_pause_offset, Notes, ensemble_active
	if(ensemble_active)
	{
		statubar_txt("Stop accompaniment with F4 before resuming score playback.")
		Return
	}
	if(!isBtn1Paused || isBtn1Playing)
	{
		Return
	}
	lyrio_active_hwnd:=0
	if(global_mode) {
		lyrio_active_hwnd:=WinExist("A")
		if(lyrio_active_hwnd == gui_id) {
			Return
		}
	} else {
		genshin_hwnd := genshin_window_active(genshin_window_exist())
		WinWaitActive, ahk_id %genshin_hwnd%,, 0
		if(ErrorLevel==1)
		{
			MsgBox, 0x41010,,% game_profile_not_running_message()
			Return
		}
	}
	isBtn1Playing:=1
	isBtn1Paused:=0
	btn1update()
	startTime:=genshin_now_ms() + 250 - genshin_pause_offset
	live_clock_start(genshin_pause_offset, 0, 250)
	keyDelayMs := play_key_delay_ms()
	keyPressMs := play_key_press_ms()
	SetKeyDelay, %keyDelayMs%, %keyPressMs%
	analyseNotes(Notes)
	SetTimer, genshin_main, 1
	playback_start_progress("auto")
}

genshin_main:
if(!global_mode) {
	genshin_win_hwnd:=genshin_window_exist()
}
if((genshin_pressed_p > genshin_play_array.Length()
and genshin_pressed_array.Length() == 0
and chord_humanize_pending_array.Length() == 0
and human_play_pending_array.Length() == 0
and !IsObject(human_player.pendingError)
and playback_get_current_ms() >= playback_total_ms
and playback_get_current_ms() >= score_output_suppressed_until_ms)
or (!global_mode && !genshin_win_hwnd))
{
	playback_seek_ms := playback_get_current_ms()
	if(playback_total_ms > 0 && playback_seek_ms >= playback_total_ms - 50) {
		playback_seek_ms := playback_total_ms
	}
	genshin_stop(1, 1)
	Return
}
DllCall("QueryPerformanceCounter", "Int64P",  nowTime)
; genshin_window_active(genshin_window_exist())
deltaMS:=live_clock_tick(nowTime//(freq/1000))
playbackTargetHwnd := global_mode ? lyrio_active_hwnd : genshin_win_hwnd
if(!WinActive("ahk_id " playbackTargetHwnd) && genshin_pressed_array.Length())
	genshin_release_all_notes()
if(genshin_resume_array.Length() > 0 and deltaMS >= genshin_pause_offset)
{
	For _, elem in genshin_resume_array
	{
		if(global_mode) {
			if WinActive("ahk_id " lyrio_active_hwnd)
			{
				note_play(elem)
			}
		} else {
			if WinActive("ahk_id " genshin_win_hwnd)
			{
				note_play(elem)
			}
		}
	}
	genshin_resume_array := Array()
}
; Releases mutate the owner list. Snapshot iteration visits every expired owner.
pressedSnapshot := genshin_pressed_array.Clone()
For _, elem in pressedSnapshot
{
	releaseAt := elem.HasKey("releaseAt") ? elem.releaseAt : elem.delay + elem.time - play_release_lead_ms(elem.time)
	if(deltaMS >= releaseAt) {
		if(global_mode) {
			if WinActive("ahk_id " lyrio_active_hwnd)
			{
				note_release(elem)
			}
		} else {
			if WinActive("ahk_id " genshin_win_hwnd)
			{
				note_release(elem)
			}
		}
	}
}

if(voice_pending_mode != ""
&& genshin_pressed_p <= genshin_play_array.Length()
&& deltaMS >= genshin_play_array[genshin_pressed_p].delay)
	voice_commit_pending()
if(human_play_finish_pending(deltaMS)=1)
	Return
human_play_play_pending(deltaMS)
chord_humanize_play_pending(deltaMS)


genshin_prepare_p:=genshin_pressed_p
While(genshin_prepare_p <= genshin_play_array.Length() and deltaMS + 40 >= genshin_play_array[genshin_prepare_p].delay)
{
	if(voice_event_allowed(genshin_play_array[genshin_prepare_p]))
		note_release(genshin_play_array[genshin_prepare_p])
	genshin_prepare_p += 1
}
While(genshin_pressed_p <= genshin_play_array.Length() and deltaMS >= genshin_play_array[genshin_pressed_p].delay)
{
	if not genshin_play_array[genshin_pressed_p].note
	{
		genshin_pressed_p += 1
		Break
	}
	isGroupStart := genshin_pressed_p = 1 || genshin_play_array[genshin_pressed_p - 1].delay != genshin_play_array[genshin_pressed_p].delay
	if(isGroupStart)
	{
		if(voice_pending_mode != "")
			voice_commit_pending()
		groupCount := chord_humanize_group_count(genshin_pressed_p)
		nextIndex := genshin_pressed_p + groupCount
		nextDelay := nextIndex <= genshin_play_array.Length() ? genshin_play_array[nextIndex].delay : 0
		struggleAction := struggle_prepare_group(genshin_pressed_p, groupCount, nextDelay)
		if(struggleAction = 1)
			Break
		if(struggleAction = 2)
		{
			struggle_record_group(genshin_pressed_p, groupCount)
			genshin_pressed_p := nextIndex
			human_play_play_pending(deltaMS)
			chord_humanize_play_pending(deltaMS)
			Continue
		}
		if(chord_humanize_enabled && groupCount >= 2)
		{
			if(chord_humanize_schedule_group(genshin_pressed_p, groupCount, nextDelay))
			{
				struggle_record_group(genshin_pressed_p, groupCount)
				genshin_pressed_p := nextIndex
				chord_humanize_play_pending(deltaMS)
				Continue
			}
		}
		struggle_record_group(genshin_pressed_p, groupCount)
	}
	if(global_mode) {
		if WinActive("ahk_id " lyrio_active_hwnd)
		{
			note_play(genshin_play_array[genshin_pressed_p])
		}
	} else {
		if WinActive("ahk_id " genshin_win_hwnd)
		{
			note_play(genshin_play_array[genshin_pressed_p])
		}
	}
	genshin_pressed_p += 1
}
human_play_play_pending(deltaMS)
chord_humanize_play_pending(deltaMS)
Return

; 管理员权限下，无法直接使用拖入文件的功能，改由文件选择器调用此方法
GuiDropFiles(GuiHwnd, FileArray, CtrlHwnd, X, Y) {
	global hEdit1, hTxtListGui, hTxtListBox
	if CtrlHwnd+0=hEdit1+0
	{
		if FileArray.MaxIndex() > 1
		{
			MsgBox, 0x41010, ERROR, More than 1 file detected.
			Return
		}
		score_load_file(FileArray[1])
		Return
	}
	if((hTxtListGui && GuiHwnd+0=hTxtListGui+0) || (hTxtListBox && CtrlHwnd+0=hTxtListBox+0))
	{
		added := txt_list_add_dropped(FileArray)
		statubar_txt("TXT List: added " added)
		Return
	}
}

score_busy_for_load()
{
	global isBtn1Playing, isBtn1Paused, isBtn2Playing, isBtn2Paused, ensemble_active
	return isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused || ensemble_active
}

playback_toggle_pause()
{
	global isBtn1Playing, isBtn1Paused, isBtn2Playing, isBtn2Paused, Notes
	global playback_seek_ms, playback_pending_seek_ms
	if(isBtn1Paused)
		genshin_resume()
	else if(isBtn1Playing)
		genshin_pause()
	else if(isBtn2Playing)
	{
		playback_seek_ms := Notes.GetPosition()
		playback_pending_seek_ms := playback_seek_ms
		Notes.Stop()
		isBtn2Playing := 0, isBtn2Paused := 1
		SetTimer, midi_playing_check, Off
		playback_stop_progress()
		playback_update_labels(playback_seek_ms, 1)
		btn2update()
		statubar_txt("试听已暂停，按 F7 继续。")
	}
	else if(isBtn2Paused)
	{
		Notes.Start(playback_seek_ms)
		isBtn2Playing := 1, isBtn2Paused := 0
		SetTimer, midi_playing_check, 100
		playback_start_progress("listen")
		btn2update()
	}
}

playback_stop_all()
{
	global isBtn2Playing, isBtn2Paused, Notes
	if(isBtn2Playing || isBtn2Paused)
		Notes.Stop()
	isBtn2Playing := 0, isBtn2Paused := 0
	SetTimer, midi_playing_check, Off
	midi_direct_cancel()
	genshin_stop()
	btn2update()
}

score_load_file(path)
{
	global hEdit1, editer, sheet_mode, plain_content, sheet_content, playback_seek_ms, playback_pending_seek_ms
	global current_score_path, current_game, genshin_note_map
	if(score_busy_for_load())
	{
		statubar_txt("请先停止当前演奏或跟读，再载入曲目。")
		Return 0
	}
	if(!FileExist(path))
	{
		MsgBox, 0x41010, ERROR, Sheet file not found.
		Return 0
	}
	if(midi_direct_is_file(path))
		return midi_direct_open(path)
	SplitPath, path,,, ext
	if(ext!="txt" && ext!="dms")
	{
		statubar_txt("请选择 MIDI、TXT 或 DMS 文件。")
		Return 0
	}
	FileGetSize, size, %path%, K
	if size >= 256
	{
		MsgBox, 0x41010, ERROR, The file is too LARGE.
		Return 0
	}
	f:=FileOpen(path, "r")
	if(!IsObject(f))
	{
		MsgBox, 0x41010, ERROR, Can not open sheet file.
		Return 0
	}
	midi_direct_cancel(1)
	genshin_note_map := game_profile_note_map(current_game)
	if(is_dms_file(f))
	{
		sheet_mode:="cipher"
		GuiControl, +ReadOnly +Disabled, editer
		f.Seek(0)
		_temp:=Decrypt_file(f)
		plain_content:=_temp[1]
		sheet_content:=_temp[2]
	}
	Else
	{
		sheet_mode:="normal"
		GuiControl, -ReadOnly -Disabled, editer
		f.Seek(0)
		plain_content:=f.Read()
		sheet_content:=plain_content
	}
	f.Close()
	ControlSetText,, % plain_content, ahk_id %hEdit1%
	score_speed_reset()
	voice_reset_for_new_score()
	playback_seek_ms := 0
	playback_pending_seek_ms := 0
	Gosub, resolve
	current_score_path := path
	if(IsFunc("desktop_song_loaded"))
		Func("desktop_song_loaded").Call(path)
	SplitPath, path,,,, title
	game_hud_set_song(title)
	Return 1
}

txt_list_profile_section(gameId := "")
{
	global current_game
	if(gameId="")
		gameId := current_game
	if(!game_profile_valid(gameId))
		gameId := "yihuan"
	Return "txtlist_" gameId
}

txt_list_ini_path()
{
	global txt_list_settings_override
	Return txt_list_settings_override!="" ? txt_list_settings_override : "setting.ini"
}

txt_list_explicit_game(path)
{
	SplitPath, path, name
	StringLower, lowerName, name
	; Existing personal scores keep their original filenames after the rebrand.
	lowerName := StrReplace(lowerName, "_domiso_script_", "_lyrio_script_")
	if(InStr(lowerName, "_lyrio_script_sky"))
		Return "sky"
	if(InStr(lowerName, "_lyrio_script_yihuan"))
		Return "yihuan"
	if(InStr(lowerName, "_lyrio_script_guitar")
	|| InStr(lowerName, "_lyrio_script_horn")
	|| InStr(lowerName, "_lyrio_script_literal_arranged"))
		Return "other"
	Return ""
}

txt_list_guess_game(path, fallbackGame := "")
{
	global current_game
	tag := txt_list_explicit_game(path)
	if(game_profile_valid(tag))
		Return tag
	if(!game_profile_valid(fallbackGame))
		fallbackGame := current_game
	if(!game_profile_valid(fallbackGame))
		fallbackGame := "genshin"
	Return fallbackGame
}

txt_list_path_matches_game(path, gameId := "")
{
	global current_game
	if(midi_direct_is_file(path))
		Return 1
	if(!game_profile_valid(gameId))
		gameId := current_game
	tag := txt_list_explicit_game(path)
	if(tag="other")
		Return 0
	if(game_profile_valid(tag))
		Return tag=gameId
	Return gameId="genshin"
}

txt_list_array_add_path(paths, path)
{
	if(!IsObject(paths) || path="" || !FileExist(path))
		Return 0
	SplitPath, path,,, ext
	StringLower, ext, ext
	if(ext!="txt" && ext!="dms" && ext!="mid" && ext!="midi")
		Return 0
	pathKey := path
	StringLower, pathKey, pathKey
	Loop, % paths.Length()
	{
		existing := paths[A_Index]
		StringLower, existing, existing
		if(existing=pathKey)
			Return 0
	}
	paths.Push(path)
	Return 1
}

txt_list_find_path(paths, path)
{
	if(!IsObject(paths) || path="")
		Return 0
	pathKey := path
	StringLower, pathKey, pathKey
	Loop, % paths.Length()
	{
		existing := paths[A_Index]
		StringLower, existing, existing
		if(existing=pathKey)
			Return A_Index
	}
	Return 0
}

txt_list_read_profile(gameId)
{
	iniFile := txt_list_ini_path()
	section := txt_list_profile_section(gameId)
	profile := {"paths":Array(), "index":0}
	IniRead, count, %iniFile%, %section%, count, 0
	count += 0
	Loop, %count%
	{
		key := "item" A_Index
		IniRead, p, %iniFile%, %section%, %key%,
		txt_list_array_add_path(profile.paths, p)
	}
	IniRead, idx, %iniFile%, %section%, index, 0
	profile.index := idx + 0
	if(profile.index < 1 || profile.index > profile.paths.Length())
		profile.index := profile.paths.Length() ? 1 : 0
	Return profile
}

txt_list_write_profile(gameId, profile, fallbackLastDir := "")
{
	iniFile := txt_list_ini_path()
	section := txt_list_profile_section(gameId)
	IniRead, lastDir, %iniFile%, %section%, lastDir,
	if(lastDir="" && fallbackLastDir!="")
		lastDir := fallbackLastDir
	paths := IsObject(profile) && IsObject(profile.paths) ? profile.paths : Array()
	idx := IsObject(profile) ? profile.index + 0 : 0
	if(idx < 1 || idx > paths.Length())
		idx := paths.Length() ? 1 : 0
	IniDelete, %iniFile%, %section%
	IniWrite, % paths.Length(), %iniFile%, %section%, count
	IniWrite, %idx%, %iniFile%, %section%, index
	if(lastDir!="")
		IniWrite, %lastDir%, %iniFile%, %section%, lastDir
	Loop, % paths.Length()
	{
		key := "item" A_Index
		IniWrite, % paths[A_Index], %iniFile%, %section%, %key%
	}
}

txt_list_migrate_legacy()
{
	global current_game
	iniFile := txt_list_ini_path()
	IniRead, migrationVersion, %iniFile%, txtlist_profiles, migrationVersion, 0
	if(migrationVersion+0 >= 1)
		Return
	games := Array("yihuan", "genshin", "sky")
	profiles := {}
	for _, gameId in games
		profiles[gameId] := txt_list_read_profile(gameId)
	IniRead, legacyCount, %iniFile%, txtlist, count, 0
	IniRead, legacyIndex, %iniFile%, txtlist, index, 0
	IniRead, legacyLastDir, %iniFile%, txtlist, lastDir,
	legacyCount += 0
	legacyIndex += 0
	selectedGame := ""
	selectedPath := ""
	Loop, %legacyCount%
	{
		key := "item" A_Index
		IniRead, p, %iniFile%, txtlist, %key%,
		if(p="" || !FileExist(p))
			continue
		targetGame := txt_list_guess_game(p, "genshin")
		profile := profiles[targetGame]
		txt_list_array_add_path(profile.paths, p)
		if(A_Index=legacyIndex)
		{
			selectedGame := targetGame
			selectedPath := p
		}
	}
	for _, gameId in games
	{
		profile := profiles[gameId]
		if(gameId=selectedGame)
		{
			selectedIndex := txt_list_find_path(profile.paths, selectedPath)
			if(selectedIndex)
				profile.index := selectedIndex
		}
		txt_list_write_profile(gameId, profile, legacyLastDir)
	}
	IniWrite, 1, %iniFile%, txtlist_profiles, migrationVersion
}

txt_list_load_settings(gameId := "")
{
	global txt_list_paths, txt_list_index, txt_list_game, current_game
	if(!game_profile_valid(gameId))
		gameId := current_game
	txt_list_migrate_legacy()
	profile := txt_list_read_profile(gameId)
	txt_list_paths := profile.paths
	txt_list_index := profile.index
	txt_list_game := gameId
}

txt_list_save_settings()
{
	global txt_list_paths, txt_list_index, txt_list_game, current_game
	gameId := game_profile_valid(txt_list_game) ? txt_list_game : current_game
	profile := {"paths":txt_list_paths, "index":txt_list_index}
	txt_list_write_profile(gameId, profile)
}

txt_list_game_ddl_options(gameChoose)
{
	Return "x78 y18 w180 h120 AltSubmit r3 vtxt_list_game_select gtxt_list_game_select Choose" gameChoose
}

txt_list_show()
{
	global hTxtListGui, hTxtListBox, txt_list_box, txt_list_status, txt_list_game_select
	global txt_list_game, current_game
	txt_list_hide_main()
	if(!game_profile_valid(txt_list_game))
		txt_list_load_settings(current_game)
	title := "TXT List - " game_profile_name(txt_list_game)
	if(hTxtListGui)
	{
		txt_list_refresh(0)
		Gui, txtlist:Show,, %title%
		Return
	}
	gameChoose := txt_list_game="genshin" ? 2 : txt_list_game="sky" ? 3 : 1
	Gui, txtlist:New, +Resize +MinSize700x460 +HwndhTxtListGui, %title%
	Gui, txtlist:+Delimiter|
	Gui, txtlist:Color, F7F1E6
	Gui, txtlist:Font, s9 c4B3827, Segoe UI
	Gui, txtlist:Add, Text, x18 y14 w58 h32 +0x200, Library
	ddlOptions := txt_list_game_ddl_options(gameChoose)
	Gui, txtlist:Add, DropDownList, %ddlOptions%, Yihuan|Genshin|Sky
	Gui, txtlist:Add, Text, x270 y14 w412 h32 Right +0x200 vtxt_list_status
	Gui, txtlist:Font, s9 c163746, Segoe UI
	Gui, txtlist:Add, ListBox, x18 y56 w664 h284 AltSubmit vtxt_list_box gtxt_list_select hwndhTxtListBox
	Gui, txtlist:Add, Button, x18 y358 w108 h42 gtxt_list_add_files, Add
	Gui, txtlist:Add, Button, x136 y358 w108 h42 gtxt_list_add_folder, Folder
	Gui, txtlist:Add, Button, x254 y358 w108 h42 gtxt_list_prev, Prev
	Gui, txtlist:Add, Button, x372 y358 w108 h42 gtxt_list_next, Next
	Gui, txtlist:Add, Button, x490 y358 w108 h42 gtxt_list_load, Load
	Gui, txtlist:Add, Button, x18 y410 w108 h42 gtxt_list_remove, Remove
	Gui, txtlist:Add, Button, x136 y410 w108 h42 gtxt_list_clear, Clear
	Gui, txtlist:Add, Button, x574 y410 w108 h42 gtxt_list_close, Close
	txt_list_refresh(0)
	Gui, txtlist:Show, w700 h470 Center
}

txt_list_update_game_control()
{
	global hTxtListGui, txt_list_game, current_game
	if(!hTxtListGui)
		Return
	gameId := game_profile_valid(txt_list_game) ? txt_list_game : current_game
	gameChoose := gameId="genshin" ? 2 : gameId="sky" ? 3 : 1
	GuiControl, txtlist:Choose, txt_list_game_select, %gameChoose%
	title := "TXT List - " game_profile_name(gameId)
	WinSetTitle, ahk_id %hTxtListGui%,, %title%
}

txt_list_hide_main()
{
	global gui_id, txt_list_main_hidden
	if(!gui_id)
		Return
	main_keep_non_topmost()
	Gui, main:Hide
	txt_list_main_hidden := 1
}

main_keep_non_topmost()
{
	global gui_id
	if(gui_id)
		WinSet, AlwaysOnTop, Off, ahk_id %gui_id%
}

txt_list_restore_main(activateGame := 0)
{
	global gui_id, txt_list_main_hidden
	if(!txt_list_main_hidden)
		Return
	Gui, main:Show, NoActivate
	main_keep_non_topmost()
	txt_list_main_hidden := 0
	if(activateGame)
	{
		gameHwnd := game_profile_window_exist()
		if(gameHwnd)
			WinActivate, ahk_id %gameHwnd%
	}
}

main_show()
{
	global gui_id, txt_list_main_hidden
	if(web_ui_available() && web_ui_start())
		return
	Gui, main:Show
	main_keep_non_topmost()
	txt_list_main_hidden := 0
}

txt_list_hide()
{
	Gui, txtlist:Hide
	txt_list_restore_main(1)
}

txt_list_current_dir()
{
	global txt_list_game, current_game
	iniFile := txt_list_ini_path()
	gameId := game_profile_valid(txt_list_game) ? txt_list_game : current_game
	section := txt_list_profile_section(gameId)
	IniRead, lastDir, %iniFile%, %section%, lastDir,
	if(lastDir="")
		IniRead, lastDir, %iniFile%, txtlist, lastDir, % A_ScriptDir "\..\txt"
	if(!InStr(FileExist(lastDir), "D"))
		lastDir := "D:\lyrio\txt"
	if(!InStr(FileExist(lastDir), "D"))
		lastDir := A_ScriptDir
	Return lastDir
}

txt_list_set_last_dir(path)
{
	global txt_list_game, current_game
	if(path="" || !InStr(FileExist(path), "D"))
		Return
	gameId := game_profile_valid(txt_list_game) ? txt_list_game : current_game
	section := txt_list_profile_section(gameId)
	iniFile := txt_list_ini_path()
	IniWrite, %path%, %iniFile%, %section%, lastDir
}

txt_list_add_path(path, save := 1)
{
	global txt_list_paths, txt_list_index
	if(path="" || !FileExist(path))
		Return 0
	SplitPath, path,,, ext
	StringLower, ext, ext
	if(ext!="txt" && ext!="dms" && ext!="mid" && ext!="midi")
		Return 0
	pathKey := path
	StringLower, pathKey, pathKey
	Loop, % txt_list_paths.Length()
	{
		existing := txt_list_paths[A_Index]
		StringLower, existing, existing
		if(existing=pathKey)
			Return 0
	}
	txt_list_paths.Push(path)
	if(txt_list_index=0)
		txt_list_index := 1
	if(save)
		txt_list_save_settings()
	Return 1
}

txt_list_add_paths(paths)
{
	added := 0
	for _, p in paths
		added += txt_list_add_path(p, 0)
	txt_list_save_settings()
	txt_list_refresh(0)
	Return added
}

txt_list_add_dropped(fileArray)
{
	added := 0
	Loop, % fileArray.MaxIndex()
	{
		p := fileArray[A_Index]
		if(InStr(FileExist(p), "D"))
			added += txt_list_add_folder_path(p)
		else
			added += txt_list_add_path(p, 0)
	}
	txt_list_save_settings()
	txt_list_refresh(0)
	Return added
}

txt_list_parse_file_selection(selected)
{
	files:=Array()
	lines:=Array()
	Loop, Parse, selected, `n, `r
	{
		if(A_LoopField!="")
			lines.Push(A_LoopField)
	}
	if(lines.Length()=0)
		Return files
	if(lines.Length()>1 && InStr(FileExist(lines[1]), "D"))
	{
		baseDir := lines[1]
		Loop, % lines.Length()-1
			files.Push(baseDir "\" lines[A_Index+1])
	}
	Else
	{
		Loop, % lines.Length()
			files.Push(lines[A_Index])
	}
	Return files
}

txt_list_add_folder_path(folder)
{
	global txt_list_game, current_game
	gameId := game_profile_valid(txt_list_game) ? txt_list_game : current_game
	paths := ""
	pattern := folder "\*.txt"
	Loop, Files, %pattern%, F
	{
		if(txt_list_path_matches_game(A_LoopFileFullPath, gameId))
			paths .= A_LoopFileFullPath "`n"
	}
	pattern := folder "\*.dms"
	Loop, Files, %pattern%, F
	{
		if(txt_list_path_matches_game(A_LoopFileFullPath, gameId))
			paths .= A_LoopFileFullPath "`n"
	}
	for _, extension in ["mid", "midi"]
	{
		pattern := folder "\*." extension
		Loop, Files, %pattern%, F
			paths .= A_LoopFileFullPath "`n"
	}
	Sort, paths
	files:=Array()
	Loop, Parse, paths, `n, `r
	{
		if(A_LoopField!="")
			files.Push(A_LoopField)
	}
	Return txt_list_add_paths(files)
}

txt_list_display_name(path, index)
{
	SplitPath, path, name
	if(name="")
		name := path
	prefix := FileExist(path) ? "" : "[missing] "
	line := index ". " prefix name
	StringReplace, line, line, |, /, All
	Return line
}

txt_list_refresh(save := 1)
{
	global txt_list_paths, txt_list_index, hTxtListGui
	if(txt_list_index < 1 || txt_list_index > txt_list_paths.Length())
		txt_list_index := txt_list_paths.Length() ? 1 : 0
	if(hTxtListGui)
	{
		items := "|"
		Loop, % txt_list_paths.Length()
			items .= txt_list_display_name(txt_list_paths[A_Index], A_Index) "|"
		GuiControl, txtlist:, txt_list_box, %items%
		if(txt_list_index>0)
			GuiControl, txtlist:Choose, txt_list_box, %txt_list_index%
		txt_list_update_game_control()
		txt_list_update_status()
	}
	if(save)
		txt_list_save_settings()
}

txt_list_update_status()
{
	global txt_list_paths, txt_list_index, hTxtListGui, txt_list_game, current_game
	if(!hTxtListGui)
		Return
	count := txt_list_paths.Length()
	if(count=0)
		countTxt := "No files"
	else
		countTxt := txt_list_index "/" count
	gameId := game_profile_valid(txt_list_game) ? txt_list_game : current_game
	txt := game_profile_name(gameId) " | " countTxt
	GuiControl, txtlist:, txt_list_status, %txt%
}

txt_list_get_selected_index()
{
	global txt_list_paths, txt_list_index, hTxtListGui
	idx := 0
	if(hTxtListGui && WinExist("ahk_id " hTxtListGui))
	{
		GuiControlGet, idx, txtlist:, txt_list_box
		idx += 0
	}
	if(idx < 1)
		idx := txt_list_index + 0
	if(idx < 1 && txt_list_paths.Length())
		idx := 1
	if(idx > txt_list_paths.Length())
		idx := txt_list_paths.Length()
	Return idx
}

txt_list_stop_for_load()
{
	global isBtn1Playing, isBtn1Paused, isBtn2Playing, Notes, playback_seek_ms, playback_pending_seek_ms
	if(isBtn1Playing || isBtn1Paused)
		genshin_stop(1, 0)
	if(isBtn2Playing)
	{
		Notes.Stop()
		isBtn2Playing:=0
		btn2update()
		SetTimer, midi_playing_check, Off
		playback_stop_progress()
	}
	playback_seek_ms := 0
	playback_pending_seek_ms := 0
}

txt_list_load_index(idx)
{
	global txt_list_paths, txt_list_index
	if(idx < 1 || idx > txt_list_paths.Length())
	{
		statubar_txt("TXT List: no file selected")
		Return 0
	}
	path := txt_list_paths[idx]
	if(!FileExist(path))
	{
		statubar_txt("TXT List: missing file")
		Return 0
	}
	txt_list_index := idx
	txt_list_save_settings()
	txt_list_refresh(0)
	txt_list_stop_for_load()
	if(score_load_file(path))
	{
		SplitPath, path, name
		statubar_txt("Loaded: " name)
		Return 1
	}
	Return 0
}

txt_list_step(direction)
{
	global txt_list_paths
	count := txt_list_paths.Length()
	if(count=0)
	{
		statubar_txt("TXT List is empty")
		Return
	}
	idx := txt_list_get_selected_index()
	if(idx < 1)
		idx := 1
	idx += direction
	if(idx > count)
		idx := 1
	else if(idx < 1)
		idx := count
	txt_list_load_index(idx)
}

genshin_play(targetMs := 0, resetLive := 1)
{
	global sendHistory, gDebug, startTime, freq, genshin_pressed_p, genshin_pressed_array
	global isBtn1Playing, global_mode, lyrio_active_hwnd, gui_id
	global isBtn1Paused, genshin_pause_offset, genshin_resume_array
	global playback_seek_ms, playback_pending_seek_ms, struggle_enabled, ensemble_active
	if(ensemble_active)
	{
		statubar_txt("Stop accompaniment with F4 before score playback.")
		Return
	}
	targetMs := playback_clamp_ms(targetMs)
	score_output_prepare_play()
	genshin_pressed_array := Array()
	chord_humanize_clear_pending(1)
	struggle_reset_runtime(1)
	if(struggle_enabled)
		struggle_arm(targetMs, 1)
	genshin_pressed_p := genshin_build_resume_from_offset(targetMs)
	genshin_pause_offset := targetMs
	isBtn1Paused := 0
	DllCall("QueryPerformanceCounter", "Int64P",  nowTime)
	lyrio_active_hwnd:=0
	if(global_mode) {
		lyrio_active_hwnd:=WinExist("A")
		if(lyrio_active_hwnd == gui_id) {
			Return
		}
	} else {
		genshin_hwnd := genshin_window_active(genshin_window_exist())
		WinWaitActive, ahk_id %genshin_hwnd%,, 0
		if(ErrorLevel==1)
		{
			MsgBox, 0x41010,,% game_profile_not_running_message()
			Return
		}
	}
	isBtn1Playing:=1
	btn1update()
	startTime:=nowTime//(freq/1000) + 500 - targetMs
	live_clock_start(targetMs, resetLive, 500)
	playback_seek_ms := targetMs
	playback_pending_seek_ms := targetMs
	keyDelayMs := play_key_delay_ms()
	keyPressMs := play_key_press_ms()
	SetKeyDelay, %keyDelayMs%, %keyPressMs%
	if(gDebug) {
		sendHistory:=""
	}
	SetTimer, genshin_main, 1
	playback_start_progress("auto")
	playback_update_labels(targetMs, 1)
}

genshin_stop(clearPause := 1, keepPosition := 0)
{
	global isBtn1Playing, isBtn1Paused, genshin_pause_offset, genshin_resume_array, gDebug, sendHistory, Notes
	global playback_seek_ms, playback_pending_seek_ms
	isBtn1Playing:=0
	score_output_prepare_play()
	if(clearPause) {
		isBtn1Paused:=0
		genshin_pause_offset:=0
		genshin_resume_array:=Array()
		live_speed_reset()
		live_phase_reset()
	}
	if(!keepPosition) {
		playback_seek_ms := 0
		playback_pending_seek_ms := 0
	}
	btn1update()
	SetTimer, genshin_main, Off
	chord_humanize_clear_pending(1)
	struggle_reset_runtime(1)
	SetKeyDelay, -1, -1
	if(gDebug) {
		Clipboard:=sendHistory
	}
	genshin_release_all_notes()
	analyseNotes(Notes)
	playback_stop_progress()
	playback_update_labels(playback_seek_ms, 1)
}

genshin_window_exist()
{
	return game_profile_window_exist()
}

genshin_window_active(hwnd)
{
	WinActivate, ahk_id %hwnd%
	Return hwnd
}


func_btn_play:
play_request_from_current := 1
if(global_mode){
	MsgBox, 0x41010, ERROR, USE Hotkey to play in global mode`n`n全局模式请使用热键开始演奏
	Return
}
Goto, func_start_play_dispatch

func_hotkey_play:
if(f4_calibration_busy())
{
	statubar_txt("声音校准进行中，请完成或停止录制后再播放。")
	Return
}
; Flush pending edits made just before switching from the desktop to the game.
if(IsFunc("web_ui_tick"))
	Func("web_ui_tick").Call()
play_request_from_current := 0
func_start_play_dispatch:
if(f4_calibration_busy())
{
	statubar_txt("声音校准进行中，请完成或停止录制后再播放。")
	Return
}
if(playback_resolving)
	Return
if(sheet_mode="midi" && midi_direct_status!="ready")
{
	statubar_txt("MIDI 尚未准备好，请等待完成或重试。")
	Return
}
if(ensemble_active)
{
	statubar_txt("Stop accompaniment with F4 before score playback.")
	Return
}
if(nonAdmin)
{
	MsgBox, 0x41010, ERROR, Can not play in non Admin Mode`n`n在非管理员模式下无法自动演奏
	Return
}
if(!isBtn1Playing)
{
	if(isBtn2Playing || isBtn2Paused) {
		Gosub, func_btn_listen_stop
	}
	playRequestGeneration := midi_direct_generation
	playback_resolving := 1
	Gosub resolve
	playback_resolving := 0
	if(!score_resolve_ok || playRequestGeneration!=midi_direct_generation || ensemble_active)
		Return
	genshin_array_sort(genshin_play_array)
	if(!genshin_play_array.Length())
	{
		statubar_txt("当前曲目没有可供此游戏演奏的音符。")
		Return
	}
	if(play_request_from_current) {
		genshin_play(playback_seek_ms)
	} else {
		playback_seek_ms := 0
		playback_pending_seek_ms := 0
		genshin_play(0)
	}
}
Return

no_midi_device_warning(){
	MsgBox, 0x41010, ERROR, Midi output Device not found`n`n没有找到可供试听的Midi设备
}

func_btn_listen_stop:
	isBtn2Paused := 0
if(midi_device) {
	playback_seek_ms := playback_get_current_ms()
	playback_pending_seek_ms := playback_seek_ms
	Notes.Stop()
	isBtn2Playing:=0
	btn2update()
	playback_stop_progress()
	playback_update_labels(playback_seek_ms, 1)
} else {
	no_midi_device_warning()
}
Return

func_btn_listen:
if(f4_calibration_busy())
{
	statubar_txt("声音校准进行中，请完成或停止录制后再试听。")
	Return
}
if(playback_resolving)
	Return
if(isBtn1Playing || isBtn1Paused)
{
	statubar_txt("请先停止游戏演奏，再开始本地试听。")
	Return
}
if(sheet_mode="midi" && midi_direct_status!="ready")
{
	statubar_txt("MIDI 尚未准备好，请等待完成或重试。")
	Return
}
if(ensemble_active)
{
	statubar_txt("Stop accompaniment with F4 before MIDI preview.")
	Return
}
if(midi_device) {
	if(!isBtn2Playing)
	{
		isBtn2Paused := 0
		listenRequestGeneration := midi_direct_generation
		playback_resolving := 1
		Gosub resolve
		playback_resolving := 0
		if(!score_resolve_ok || listenRequestGeneration!=midi_direct_generation || ensemble_active)
			Return
		; Clipboard:=output
		Notes.Start(playback_seek_ms)
		SetTimer, midi_playing_check, 1000
		isBtn2Playing:=1
		btn2update()
		playback_start_progress("listen")
		playback_update_labels(playback_seek_ms, 1)
	}
	Else
	{
		Gosub, func_btn_listen_stop
	}
} else {
	no_midi_device_warning()
}
Return

midi_playing_check:
if(isBtn2Playing){
	if(!Notes.Playing){
		playback_seek_ms := Notes.GetPosition()
		isBtn2Playing:=0
		btn2update()
		SetTimer, midi_playing_check, Off
		playback_stop_progress()
		playback_update_labels(playback_seek_ms, 1)
	}
} else {
	SetTimer, midi_playing_check, Off
}
Return

playback_progress_tick:
if(isBtn1Playing || isBtn2Playing)
{
	playback_update_labels(playback_get_current_ms())
}
else if(isBtn1Paused)
{
	playback_update_labels(genshin_pause_offset, 1)
	SetTimer, playback_progress_tick, Off
}
else
{
	playback_update_labels(playback_seek_ms, 1)
	SetTimer, playback_progress_tick, Off
}
Return

func_playback_slider:
if(playback_slider_internal)
{
	Return
}
GuiControlGet, sliderValue, main:, playback_slider
playback_slider_dragging := 1
playback_pending_seek_ms := playback_slider_to_ms(sliderValue)
GuiControl, main:, playback_elapsed_label, % playback_format_ms(playback_pending_seek_ms)
GuiControl, main:, playback_total_label, % playback_format_ms(playback_total_ms)
if !GetKeyState("LButton", "P")
{
	playback_slider_dragging := 0
	playback_apply_seek(playback_pending_seek_ms)
}
Return

func_game_select:
Gui, main:Submit, NoHide
newGame := game_select=2 ? "genshin" : game_select=3 ? "sky" : "yihuan"
if(newGame!=current_game && score_busy_for_load())
{
	GuiControl, main:Choose, game_select, % current_game="genshin" ? 2 : current_game="sky" ? 3 : 1
	statubar_txt("请先停止当前演奏或跟读，再切换游戏。")
	Return
}
if(newGame != current_game)
{
	txt_list_save_settings()
	if(ensemble_active)
		ensemble_stop("game changed")
	if(isBtn1Playing)
		genshin_stop(1, 1)
	if(isBtn2Playing)
		Gosub, func_btn_listen_stop
	game_profile_apply(newGame)
	txt_list_load_settings(newGame)
	txt_list_refresh(0)
	playback_seek_ms := 0
	playback_pending_seek_ms := 0
	if(sheet_mode="midi")
		midi_direct_game_changed()
	else
		Gosub, resolve
	statubar_txt("Game: " current_game_name)
}
else if(txt_list_game != current_game)
{
	txt_list_load_settings(current_game)
	txt_list_refresh(0)
}
Return

func_voice_target_select:
Gui, main:Submit, NoHide
newVoiceTarget := voice_target_select=1 ? "melody"
	: voice_target_select=2 ? "harmony"
	: voice_target_select=3 ? "bass" : "accompaniment"
wasPlaying := isBtn1Playing
voice_set_target(newVoiceTarget, "ui")
if(wasPlaying)
{
	targetHwnd := global_mode ? lyrio_active_hwnd : game_profile_window_exist()
	if(targetHwnd)
		WinActivate, ahk_id %targetHwnd%
}
Return

func_ensemble_select:
Gui, main:Submit, NoHide
newEnsembleMode := ensemble_select<=3 ? "piano"
	: (ensemble_select=4 ? "drum4" : "djem8")
newFollowInstrument := ensemble_select=1 ? "harmonic"
	: (ensemble_select=2 ? "leaping" : (ensemble_select=3 ? "lyre" : ""))
if(ensemble_set_mode(newEnsembleMode, newFollowInstrument))
	statubar_txt("Accompaniment instrument: " ensemble_mode_name())
Return

func_btn_file:
if(score_busy_for_load())
{
	statubar_txt("请先停止当前演奏或跟读，再打开文件。")
	Return
}
Thread, NoTimers
FileSelectFile, select_file, 3, , 打开音乐文件, MIDI / Lyrio (*.mid; *.midi; *.txt; *.dms)
Thread, NoTimers, false
if select_file
{
	GuiDropFiles(0, [select_file], hEdit1, 0, 0)
}
Return

func_btn_list:
txt_list_show()
Return

func_btn_output_mute:
Thread, NoTimers
wasPlaying := isBtn1Playing
if(wasPlaying)
{
	targetHwnd := global_mode ? lyrio_active_hwnd : game_profile_window_exist()
	if(targetHwnd)
		WinActivate, ahk_id %targetHwnd%
}
score_output_mute_toggle("ui")
Thread, NoTimers, false
Return

func_btn_voice_switch:
Thread, NoTimers
wasPlaying := isBtn1Playing
voice_toggle("ui")
if(wasPlaying)
{
	targetHwnd := global_mode ? lyrio_active_hwnd : game_profile_window_exist()
	if(targetHwnd)
		WinActivate, ahk_id %targetHwnd%
}
Thread, NoTimers, false
Return

func_btn_chord_humanize:
Thread, NoTimers
wasPlaying := isBtn1Playing
chord_humanize_toggle("ui")
if(wasPlaying)
{
	targetHwnd := global_mode ? lyrio_active_hwnd : game_profile_window_exist()
	if(targetHwnd)
		WinActivate, ahk_id %targetHwnd%
}
Thread, NoTimers, false
Return

func_btn_struggle:
Thread, NoTimers
wasPlaying := isBtn1Playing
struggle_toggle("ui")
if(wasPlaying)
{
	targetHwnd := global_mode ? lyrio_active_hwnd : game_profile_window_exist()
	if(targetHwnd)
		WinActivate, ahk_id %targetHwnd%
}
Thread, NoTimers, false
Return

txt_list_game_select:
GuiControlGet, listGameIndex, txtlist:, txt_list_game_select
if(listGameIndex>=1 && listGameIndex<=3)
{
	GuiControl, main:Choose, game_select, %listGameIndex%
	Gosub, func_game_select
}
Return

txt_list_select:
GuiControlGet, idx, txtlist:, txt_list_box
if(idx)
{
	txt_list_index := idx + 0
	txt_list_save_settings()
	txt_list_update_status()
}
Return

txt_list_add_files:
Thread, NoTimers
lastDir := txt_list_current_dir()
FileSelectFile, selectedFiles, M3, %lastDir%, 添加音乐文件, MIDI / Lyrio (*.mid; *.midi; *.txt; *.dms)
Thread, NoTimers, false
if(selectedFiles!="")
{
	files := txt_list_parse_file_selection(selectedFiles)
	added := txt_list_add_paths(files)
	if(files.Length())
	{
		firstFile := files[1]
		SplitPath, firstFile,, lastDir
		if(lastDir!="")
			txt_list_set_last_dir(lastDir)
	}
	statubar_txt("TXT List: added " added)
}
Return

txt_list_add_folder:
Thread, NoTimers
lastDir := txt_list_current_dir()
FileSelectFolder, selectedDir, *%lastDir%, 3, Add TXT/DMS Folder
Thread, NoTimers, false
if(selectedDir!="")
{
	added := txt_list_add_folder_path(selectedDir)
	txt_list_set_last_dir(selectedDir)
	statubar_txt("TXT List " game_profile_name(txt_list_game) ": added " added)
}
Return

txt_list_load:
txt_list_load_index(txt_list_get_selected_index())
Return

txt_list_prev:
txt_list_step(-1)
Return

txt_list_next:
txt_list_step(1)
Return

txt_list_remove:
idx := txt_list_get_selected_index()
if(idx > 0 && idx <= txt_list_paths.Length())
{
	txt_list_paths.RemoveAt(idx)
	if(txt_list_index > txt_list_paths.Length())
		txt_list_index := txt_list_paths.Length()
	if(txt_list_index < 1 && txt_list_paths.Length())
		txt_list_index := 1
	txt_list_refresh()
}
Return

txt_list_clear:
txt_list_paths:=Array()
txt_list_index:=0
txt_list_refresh()
Return

txt_list_close:
txtlistGuiClose:
txtlistGuiEscape:
txt_list_hide()
Return

func_btn_publish:
if(sheet_mode!="normal")
{
	Return
}
Gui, main:Submit, NoHide
pub_txt:=editer
If Encrypt_dms_valid(pub_txt)!=1
{
	MsgBox, 0x41010, Wrong, No Publish Mark detected.
	Return
}
pub_filename:=Encrypt_dms_enc(pub_txt)
MsgBox, 0x1040, Success, % "Published as 【" pub_filename "】"
Return

func_btn_exit:
Exit:
ExitApp

winMove:
PostMessage, 0xA1, 2
Return

resolve:
score_resolve_ok := 1
Gui, main:Submit, NoHide
struggle_reset_runtime(1)
load_yihuan_play_settings(1)
_Instrument:=instrument_select-1
if(sheet_mode="midi")
{
	if(midi_direct_status="ready")
		score_resolve_ok := midi_direct_apply_events()
	else
		score_resolve_ok := 0
	Return
}
if(sheet_mode=="normal")
{
	sheet_content:=editer

}
parse_content:=sheet_content
if(sheet_mode="normal")
{
	If Encrypt_dms_valid(sheet_content)=1
	{
		parse_content:=dms_parser(sheet_content)[2]
	}
}

total_beats:=0
genshin_play_array:={}
genshin_output:=""
genshin_delay:=0
genshin_play_report := {"count": 0, "merged": 0, "peak": 0, "minGap": 0}
beat_time_markers:=Array()
voice_parse_begin()

arpeggio_start:=0	;琶音起始
; NOTE: 由于存在变速的情况，无法简单的计算整首曲子的拍子数，此处处理了琶音产生的拍子计数错误
; TODO: 增加设定琶音延时的语法
arpeggio_delay_set:=40	;琶音递增延时
arpeggio_delay:=0	;琶音累计延时

output:=""
Notes.Reset()
if(_Instrument<0 or _Instrument>127){
	_Instrument:=0
}
Notes.Instrument(_Instrument)
base:=60
beatTime:=Round(60000/80, 2)
beat_time_markers.Push({"delay":0, "beatMs":beatTime})
Loop, Parse, parse_content, `n,`r%A_Space%%A_Tab%	;逐行解析
{
	voice_parse_line_marker(A_LoopField)
	chord:=0	;重置和弦标记
	chordTime:=0	;重置和弦长度
	multiplet:=0	;重置多连音标记
	this_chord_beats:=0
	
	If(RegExMatch(A_LoopField,"iO)(?:b|B)(?:p|P)(?:m|M)=(\d+)",o))	;解析bpm标记
	{
		bpm_parser(o)
	}
;~ 	MsgBox, % NoteData
	If(RegExMatch(A_LoopField,"iO)1=([A-G]\d?\d?[#b]?)",p))	;解析调号标记
	{
		tone_parser(p)
	}
	
	If(RegExMatch(A_LoopField,"iO)rollback=(\d+\.?\d*)",r))	;解析rollback标记
	{
		rollback_parser(r)
	}
	
	/*
	琶音 arpeggio
	音阶 scale
	音符 note
	升降调 semitone
	时值 notelen
	*/
	
	currentLine:=A_LoopField
	Loop, Parse, currentLine, %A_Space%%A_Tab%
	{
		If(RegExMatch(A_LoopField,"iSO)^(?P<arpeggio>\~)?(?P<scale>\-*|\+*)(?P<note>[0-7])(?P<semitone>\#|b)?(?P<notelen>(?:\/|\-|\.)*)\s?$",tune))	;解析音符
		{
			note_parser(tune)
		}
		If(RegExMatch(A_LoopField,"iSO)(\(|\{)",mark))	;解析左括号
		{
			bracket_start_parser(mark)
		}
		If(RegExMatch(A_LoopField,"iSO)(\)|\})((?:\/|\-|\.)*)\s?$",mark))	;解析右括号
		{
			bracket_end_parser(mark)
		}
	}
}
Notes.total_beats:=total_beats
genshin_array_sort(genshin_play_array)
genshin_play_report := optimize_genshin_play_array(genshin_play_array)
voice_resolve_finalize()
ensemble_score_snapshot_refresh()
; Clipboard:=genshin_output
; 统计音符并显示到状态栏
analyseNotes(Notes)
playback_refresh_after_resolve()
Return

bpm_parser(obj)
{
	global
	If(o.Value(1)>30 And o.Value(1)<600)
	{
		beatTime:=Round(60000/o.Value(1), 2)
		beat_time_markers.Push({"delay":Round(genshin_delay), "beatMs":beatTime})
	}
}

tone_parser(obj)
{
	global
	If(RegExMatch(NoteData,"(\d\d?\d?)\s" obj.Value(1) "\s",q))
	base:=q1	
}

rollback_parser(obj)
{
	global
	If(obj.Value(1)*beatTime<=Notes.Offset)
	{
		Notes.Delay(-obj.Value(1)*beatTime)
		output.="Notes.Delay(" -obj.Value(1)*beatTime ")`n"
		genshin_delay -= obj.Value(1)*beatTime
	}
	Else
	{
		Notes.Offset:=0
		output.="Notes.Offset:=0`n"
		genshin_delay := 0
	}
}

note_parser(tune)
{
	global
	noteTime:=beatTime
	
	If(tune.Value("scale")!="")	;解析八度偏移量
	{
		If InStr(tune.Value("scale"), "-")
		offs:=-StrLen(tune.Value("scale"))
		Else If InStr(tune.Value("scale"), "+")
		offs:=StrLen(tune.Value("scale"))
		Else offs:=0
	}
	Else offs:=0
	
	noteTune:=base+baseOffset[tune.Value("note")+0]+offs*12	;解析基本音
	
	If(tune.Value("semitone")!="")	;解析升降调
	{
		If InStr(tune.Value("semitone"), "#"){
			noteTune+=1
		}
		Else If InStr(tune.Value("semitone"), "b"){
			noteTune-=1
		}
	}

;~ 			If(tune.Value(4)!="")	;解析基本音符长度
	If(1)
	{
		noteTime:=extra_length_parser(beatTime, tune.Value("notelen"))
		this_note_beats:=noteTime/beatTime
	}
	if(chord=1) {
		if(noteTune>0) {
			chord_cache.Push({"note":noteTune,"time":noteTime})
			chordTime:=noteTime>chordTime ? noteTime : chordTime
		}
	} else if(multiplet=1) {
		multiplet_cache.Push({"note":noteTune,"time":noteTime})
	} else {
		is_arpeggio := false
		If(tune.Value("arpeggio")!="")	;解析琶音标记
		{
			if(noteTime<=arpeggio_delay+20) {
				Return
			}
			is_arpeggio := true
			Notes.Delay(-last_noteTime)
			Notes.Delay(arpeggio_delay_set)
			genshin_delay+=arpeggio_delay_set-last_noteTime
			arpeggio_delay+=arpeggio_delay_set
			noteTime-=arpeggio_delay
		} else {
			arpeggio_start:=genshin_delay
			arpeggio_delay:=0
		}
		if(noteTune>0) {
			Notes.Note(noteTune,noteTime,50).Delay(noteTime)
			output.="Notes.Note(" noteTune "," noteTime ",50).Delay(" noteTime ")`n"
			queue_game_note(noteTune, noteTime)
		} else {
			Notes.Delay(noteTime)
			output.="Notes.Delay(" noteTime ")`n"
		}
		genshin_delay += noteTime
		if(!is_arpeggio) {
			total_beats += this_note_beats
		}
	}
	last_noteTime:=noteTime
}

bracket_start_parser(obj)
{
	global
	If(mark.Value(1)="(" And chord=0)
	{
		chord:=1
		chord_cache:={}
		chordTime:=0
		this_chord_beats:=0
	}
	If(mark.Value(1)="{" And multiplet=0)
	{
		multiplet:=1
		multiplet_cache:={}
	}
}
; 解析额外长度标记
extra_length_parser(basetime, src)
{
	global beatTime
	s := 1
	p := RegExMatch(src, "iO)(\/+|\-+|\.+)", obj, s)
	lastBase := beatTime
	while(p)
	{
		if(InStr(obj.Value(1), "/"))
		{
			_t := lastBase / 2**obj.Len(1)
			basetime := basetime - lastBase + _t
			lastBase := _t
		} else if(InStr(obj.Value(1), "-")) {
			basetime += beatTime*obj.Len(1)
			lastBase := beatTime
		} else {
			db:=lastBase
			Loop, % obj.Len(1)
			{
				db *= 0.5
				basetime += db
			}
		}
		s += obj.Len(1)
		p := RegExMatch(src, "iO)(\/+|\-+|\.+)", obj, s)
	}
	return basetime
}
bracket_end_parser(mark)
{
	global
	local d,p,s,obj,db,mlen,mk,mtime
	If(mark.Value(1)=")" And chord=1)
	{
		chord:=0
		if(mark.Value(2)!="")
		{
			chordTime := extra_length_parser(chordTime, mark.Value(2))
		}
		Loop, % chord_cache.Length()
		{
			Notes.Note(chord_cache[A_Index].note, chordTime, 50)
			; chord_cache[A_Index].time
			output.="Notes.Note(" chord_cache[A_Index].note "," chordTime ",50)`n"
			queue_game_note(chord_cache[A_Index].note, chordTime)
		}
		Notes.Delay(chordTime)
		chord:=0
		output.="Notes.Delay(" chordTime ")`n"
		genshin_delay += chordTime
		this_chord_beats := chordTime/beatTime
		total_beats += this_chord_beats
	}
	If(mark.Value(1)="}" And multiplet=1)
	{
		multiplet:=0
		mtime:=beatTime
		if(mark.Value(2)!="")
		{
			mtime := extra_length_parser(mtime, mark.Value(2))
		}
		mlen:=0
		Loop, % multiplet_cache.Length()
		{
			mlen+=multiplet_cache[A_Index].time
		}
		mk:=mtime/mlen
		Loop, % multiplet_cache.Length()
		{
			if(multiplet_cache[A_Index].note > 0) {
				Notes.Note(multiplet_cache[A_Index].note, mk*multiplet_cache[A_Index].time, 50)
				queue_game_note(multiplet_cache[A_Index].note, mk*multiplet_cache[A_Index].time)
			}
			Notes.Delay(mk*multiplet_cache[A_Index].time)
			output.="Notes.Note(" multiplet_cache[A_Index].note "," mk*multiplet_cache[A_Index].time ",50)`n"
			genshin_delay+=mk*multiplet_cache[A_Index].time
		}
		total_beats += mtime/beatTime
	}
}

UAC()
{
	full_command_line := DllCall("GetCommandLine", "str")
	if not (A_IsAdmin or RegExMatch(full_command_line, " /restart(?!\S)"))
	{
		try
		{
			command := lyrio_uac_relaunch_command(A_IsCompiled, A_AhkPath, A_ScriptFullPath, A_Args)
			Run, % command
		}
		ExitApp
	}
}

; Quote one Windows argument, including empty values, embedded quotes, and
; backslashes before a closing quote. No cmd.exe/shell interpolation is used.
; https://learn.microsoft.com/en-us/cpp/c-language/parsing-c-command-line-arguments
lyrio_quote_windows_argument(argument)
{
	quote := Chr(34)
	result := quote
	slashes := 0
	Loop, Parse, argument
	{
		character := A_LoopField
		if(character = "\")
		{
			slashes += 1
			continue
		}
		count := character = quote ? slashes * 2 + 1 : slashes
		Loop, % count
			result .= "\"
		result .= character
		slashes := 0
	}
	Loop, % slashes * 2
		result .= "\"
	return result quote
}

lyrio_uac_relaunch_command(compiled, ahkPath, scriptPath, parameters)
{
	command := "*RunAs " lyrio_quote_windows_argument(compiled ? scriptPath : ahkPath) " /restart"
	if(!compiled)
		command .= " " lyrio_quote_windows_argument(scriptPath)
	for _, parameter in parameters
		command .= " " lyrio_quote_windows_argument(parameter)
	return command
}

;@Ahk2Exe-IgnoreBegin
lyrio_uac_arguments_self_test()
{
	quote := Chr(34)
	ahkPath := "C:\Program Files\AutoHotkey\AutoHotkey.exe"
	scriptPath := "D:\音乐目录\Lyrio source\Lyrio.ahk"
	parameters := ["--f4-reference-python=C:\Program Files\Python\python.exe"
		, "--f4-reference-bank=D:\测试 音色\samples.npz", "--f4-self-instrument=Lyre"
		, "", "plain", "two words", "tab`tvalue", "C:\trailing slash\", "\", "\\"
		, "literal " quote "quote" quote, "slashes\\" quote "inside", "& | < > ^ % !"]
	for _, compiled in [0, 1]
	{
		command := lyrio_uac_relaunch_command(compiled, ahkPath, scriptPath, parameters)
		if(SubStr(command, 1, 7) != "*RunAs ")
			return 0
		expected := compiled ? [scriptPath, "/restart"] : [ahkPath, "/restart", scriptPath]
		for _, parameter in parameters
			expected.Push(parameter)
		; Parse a string only. Never call Run, ShellExecute, or UAC in this test.
		argc := 0
		argv := DllCall("Shell32\CommandLineToArgvW", "WStr", SubStr(command, 8), "IntP", argc, "Ptr")
		if(!argv)
			return 0
		ok := argc = expected.Length()
		if(ok)
		{
			Loop, % argc
			{
				actual := StrGet(NumGet(argv + (A_Index - 1) * A_PtrSize, 0, "Ptr"), "UTF-16")
				if(!(actual == expected[A_Index]))
					ok := 0
			}
		}
		DllCall("LocalFree", "Ptr", argv, "Ptr")
		if(!ok)
			return 0
	}
	return 1
}
;@Ahk2Exe-IgnoreEnd

free(ByRef var)
{
	VarSetCapacity(var, 0)
}

GuiClose:
ExitApp

TrueExit:
web_ui_shutdown()
midi_direct_cancel()
midi_convert_cancel(0)
game_hud_shutdown()
if(IsObject(Notes))
	Notes.Stop()
genshin_release_all_notes()
ensemble_stop()
f4_calibration_shutdown()
IniWrite, % _Instrument, setting.ini, update, inst
IniWrite, % version, setting.ini, update, ver
log_flush()
ExitApp

;@Ahk2Exe-IgnoreBegin
^!F6::Reload
;@Ahk2Exe-IgnoreEnd

F4::ensemble_toggle()
+F4::ensemble_piano_output_test()
F5::
score_output_mute_toggle("F5")
Return
F6::
voice_toggle("F6")
Return
+F6::
voice_cycle_target("Shift+F6")
Return
F7::playback_toggle_pause()
F8::
if(f4_calibration_busy())
	f4_calibration_cancel()
playback_stop_all()
Return
F9::Gosub, func_hotkey_play
F10::game_hud_toggle()
F11::
struggle_toggle("F11")
Return
F12::
chord_humanize_toggle("F12")
Return

#UseHook On
#If (isBtn1Playing)
Up::
live_speed_adjust(1)
Return

NumpadUp::
live_speed_adjust(1)
Return

Numpad8::
live_speed_adjust(1)
Return

Down::
live_speed_adjust(-1)
Return

NumpadDown::
live_speed_adjust(-1)
Return

Numpad2::
live_speed_adjust(-1)
Return

Home::
live_speed_home()
Return

NumpadHome::
live_speed_home()
Return

Left::
live_phase_key_down(-1, 0, "Left")
Return

NumpadLeft::
live_phase_key_down(-1, 0, "NumpadLeft")
Return

Numpad4::
live_phase_key_down(-1, 0, "Numpad4")
Return

Right::
live_phase_key_down(1, 0, "Right")
Return

NumpadRight::
live_phase_key_down(1, 0, "NumpadRight")
Return

Numpad6::
live_phase_key_down(1, 0, "Numpad6")
Return

+Left::
live_phase_key_down(-1, 1, "Left")
Return

+NumpadLeft::
live_phase_key_down(-1, 1, "NumpadLeft")
Return

+Numpad4::
live_phase_key_down(-1, 1, "Numpad4")
Return

+Right::
live_phase_key_down(1, 1, "Right")
Return

+NumpadRight::
live_phase_key_down(1, 1, "NumpadRight")
Return

+Numpad6::
live_phase_key_down(1, 1, "Numpad6")
Return

#If
#UseHook Off

#include menu.ahk
