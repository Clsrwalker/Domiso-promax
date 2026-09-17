; Experimental real-time accompaniment for Genshin Impact.
; Kept independent from score parsing/playback so failures cannot alter a score.

ensemble_init()
{
	global ensemble_active, ensemble_mode, ensemble_follow_instrument, ensemble_timer_callback
	global ensemble_audio_enumerator, ensemble_audio_device, ensemble_audio_client
	global ensemble_audio_capture, ensemble_audio_mix_format, ensemble_audio_started
	global ensemble_audio_com_initialized, ensemble_audio_last_error
	global ensemble_audio_format, ensemble_audio_channels, ensemble_audio_rate
	global ensemble_audio_block_align, ensemble_audio_bits
	global ensemble_audio_baseline, ensemble_audio_previous, ensemble_audio_warmup
	global ensemble_last_onset_ms, ensemble_ignore_until_ms, ensemble_pattern_step
	global ensemble_beat_ms, ensemble_last_status_ms, ensemble_game_hwnd
	global ensemble_pitch_buffer, ensemble_pitch_window, ensemble_pitch_window_fast
	global ensemble_pitch_window_mid, ensemble_pitch_frequencies
	global ensemble_pitch_classes, ensemble_pitch_histogram, ensemble_pitch_sample_rate
	global ensemble_piano_pending_at_ms, ensemble_piano_pending_strength
	global ensemble_piano_current_chord, ensemble_piano_last_pitch, ensemble_piano_last_note
	global ensemble_piano_pending_onset_ms, ensemble_pitch_events
	global ensemble_piano_pending_attempt, ensemble_piano_pending_candidate
	global ensemble_piano_pending_candidate_confidence
	global ensemble_pitch_collect_after_ms, ensemble_start_ms
	global ensemble_last_pitch_scan_ms, ensemble_last_pitch_event_ms
	global ensemble_piano_scan_candidate, ensemble_piano_scan_candidate_count
	global ensemble_piano_last_harmony_ms
	global ensemble_piano_meter, ensemble_piano_meter_confidence
	global ensemble_piano_meter_candidate, ensemble_piano_meter_candidate_phase
	global ensemble_piano_meter_candidate_count, ensemble_piano_downbeat_phase
	global ensemble_piano_downbeat_ms, ensemble_piano_last_support_note
	global ensemble_own_pitch_classes, ensemble_own_notes, ensemble_own_pitch_until_ms
	global ensemble_phrase_onsets, ensemble_phrase_start_ms, ensemble_phrase_last_source_ms
	global ensemble_phrase_responded_source_ms, ensemble_phrase_response_queue
	global ensemble_phrase_response_chord
	global ensemble_drum_next_beat_ms, ensemble_drum_beat_index
	global ensemble_drum_last_fill_source_ms, ensemble_drum_fill_queue
	global ensemble_drum_meter, ensemble_drum_meter_confidence
	global ensemble_drum_meter_candidate, ensemble_drum_meter_candidate_phase
	global ensemble_drum_meter_candidate_count, ensemble_drum_downbeat_phase
	global ensemble_drum_downbeat_ms, ensemble_drum_last_fill_bar
	global ensemble_onset_history, ensemble_beat_anchor_ms, ensemble_beat_locked
	global ensemble_beat_confidence, ensemble_next_grid_beat_ms, ensemble_grid_beat_index
	global ensemble_harmony_due_ms, ensemble_harmony_role
	global ensemble_piano_candidate_chord, ensemble_piano_candidate_bars
	global ensemble_piano_bar_index
	global ensemble_io_analysis_last_ms, ensemble_io_release_queue
	global ensemble_io_pending_plans, ensemble_io_keys_down
	global ensemble_io_self_mask_until, ensemble_io_self_onset_until_ms
	global ensemble_io_focus_ok, ensemble_io_focus_lost_since_ms
	global ensemble_io_focus_reset_done, ensemble_io_timer_resolution_active
	global ensemble_io_last_packet_energy, ensemble_io_last_packet_peak
	global ensemble_io_last_packet_ms, ensemble_io_last_signal_ms, ensemble_io_last_audio_ms
	global ensemble_io_packet_count, ensemble_io_signal_packet_count
	global ensemble_io_silent_packet_count, ensemble_io_timestamp_error_count
	global ensemble_io_timestamp_clamp_count
	global ensemble_io_last_context
	global ensemble_io_emit_count, ensemble_io_drop_count
	global ensemble_io_emit_attempt_count, ensemble_io_emit_reject_count
	global ensemble_io_last_keydown_ms, ensemble_io_last_status_state
	global ensemble_io_evidence_ema, ensemble_io_lower_ema
	global ensemble_io_melody_activity_ema, ensemble_io_last_context_ms
	global ensemble_io_last_diag_signature, ensemble_io_last_diag_log_ms

	ensemble_active := 0
	IniRead, ensemble_mode, setting.ini, ensemble, instrument, piano
	if(ensemble_mode != "piano" && ensemble_mode != "drum4" && ensemble_mode != "djem8")
		ensemble_mode := "piano"
	IniRead, ensemble_follow_instrument, setting.ini, ensemble, follow_instrument, harmonic
	if(ensemble_follow_instrument != "harmonic"
	&& ensemble_follow_instrument != "leaping" && ensemble_follow_instrument != "lyre")
		ensemble_follow_instrument := "harmonic"

	ensemble_timer_callback := Func("ensemble_audio_tick")
	ensemble_audio_enumerator := 0
	ensemble_audio_device := 0
	ensemble_audio_client := 0
	ensemble_audio_capture := 0
	ensemble_audio_mix_format := 0
	ensemble_audio_started := 0
	ensemble_audio_com_initialized := 0
	ensemble_audio_last_error := ""
	ensemble_audio_format := ""
	ensemble_audio_channels := 0
	ensemble_audio_rate := 0
	ensemble_audio_block_align := 0
	ensemble_audio_bits := 0
	ensemble_audio_baseline := 0.0
	ensemble_audio_previous := 0.0
	ensemble_audio_warmup := 0
	ensemble_last_onset_ms := 0
	ensemble_ignore_until_ms := 0
	ensemble_pattern_step := 0
	ensemble_beat_ms := 0.0
	ensemble_last_status_ms := 0
	ensemble_game_hwnd := 0
	ensemble_pitch_buffer := Array()
	ensemble_pitch_window := Array()
	Loop, 768
		ensemble_pitch_window.Push(0.54 - 0.46 * Cos(6.283185307179586 * (A_Index - 1) / 767.0))
	ensemble_pitch_window_fast := Array()
	Loop, 432
		ensemble_pitch_window_fast.Push(0.54 - 0.46 * Cos(6.283185307179586 * (A_Index - 1) / 431.0))
	ensemble_pitch_window_mid := Array()
	Loop, 600
		ensemble_pitch_window_mid.Push(0.54 - 0.46 * Cos(6.283185307179586 * (A_Index - 1) / 599.0))
	ensemble_pitch_frequencies := [130.8128, 146.8324, 164.8138, 174.6141, 195.9977, 220.0000, 246.9417
		, 261.6256, 293.6648, 329.6276, 349.2282, 391.9954, 440.0000, 493.8833
		, 523.2511, 587.3295, 659.2551, 698.4565, 783.9909, 880.0000, 987.7666]
	ensemble_pitch_classes := [0, 2, 4, 5, 7, 9, 11, 0, 2, 4, 5, 7, 9, 11, 0, 2, 4, 5, 7, 9, 11]
	ensemble_pitch_histogram := Array()
	Loop, 12
		ensemble_pitch_histogram.Push(0.0)
	ensemble_pitch_sample_rate := 12000.0
	ensemble_piano_pending_at_ms := 0
	ensemble_piano_pending_strength := 0.0
	ensemble_piano_pending_onset_ms := 0
	ensemble_piano_pending_attempt := 0
	ensemble_piano_pending_candidate := -1
	ensemble_piano_pending_candidate_confidence := 0.0
	ensemble_piano_current_chord := ""
	ensemble_piano_last_pitch := -1
	ensemble_piano_last_note := -1
	ensemble_pitch_events := Array()
	ensemble_pitch_collect_after_ms := 0
	ensemble_last_pitch_scan_ms := 0
	ensemble_last_pitch_event_ms := 0
	ensemble_piano_scan_candidate := -1
	ensemble_piano_scan_candidate_count := 0
	ensemble_piano_last_harmony_ms := 0
	ensemble_piano_meter := 0
	ensemble_piano_meter_confidence := 0.0
	ensemble_piano_meter_candidate := 0
	ensemble_piano_meter_candidate_phase := 0
	ensemble_piano_meter_candidate_count := 0
	ensemble_piano_downbeat_phase := 0
	ensemble_piano_downbeat_ms := 0.0
	ensemble_piano_last_support_note := -1
	ensemble_own_pitch_classes := Array()
	ensemble_own_notes := Array()
	ensemble_own_pitch_until_ms := 0
	ensemble_phrase_onsets := Array()
	ensemble_phrase_start_ms := 0
	ensemble_phrase_last_source_ms := 0
	ensemble_phrase_responded_source_ms := 0
	ensemble_phrase_response_queue := Array()
	ensemble_phrase_response_chord := ""
	ensemble_drum_next_beat_ms := 0.0
	ensemble_drum_beat_index := 0
	ensemble_drum_last_fill_source_ms := 0
	ensemble_drum_fill_queue := Array()
	ensemble_drum_meter := 0
	ensemble_drum_meter_confidence := 0.0
	ensemble_drum_meter_candidate := 0
	ensemble_drum_meter_candidate_phase := 0
	ensemble_drum_meter_candidate_count := 0
	ensemble_drum_downbeat_phase := 0
	ensemble_drum_downbeat_ms := 0.0
	ensemble_drum_last_fill_bar := -1000
	ensemble_start_ms := 0
	ensemble_onset_history := Array()
	ensemble_beat_anchor_ms := 0.0
	ensemble_beat_locked := 0
	ensemble_beat_confidence := 0.0
	ensemble_next_grid_beat_ms := 0.0
	ensemble_grid_beat_index := 0
	ensemble_harmony_due_ms := 0.0
	ensemble_harmony_role := -1
	ensemble_piano_candidate_chord := ""
	ensemble_piano_candidate_bars := 0
	ensemble_piano_bar_index := 0
	ensemble_io_analysis_last_ms := 0.0
	ensemble_io_release_queue := Array()
	ensemble_io_pending_plans := Array()
	ensemble_io_keys_down := {}
	ensemble_io_self_mask_until := {}
	ensemble_io_self_onset_until_ms := 0.0
	ensemble_io_focus_ok := 0
	ensemble_io_focus_lost_since_ms := 0.0
	ensemble_io_focus_reset_done := 0
	ensemble_io_timer_resolution_active := 0
	ensemble_io_last_packet_energy := 0.0
	ensemble_io_last_packet_peak := 0.0
	ensemble_io_last_packet_ms := 0.0
	ensemble_io_last_signal_ms := 0.0
	ensemble_io_last_audio_ms := 0.0
	ensemble_io_packet_count := 0
	ensemble_io_signal_packet_count := 0
	ensemble_io_silent_packet_count := 0
	ensemble_io_timestamp_error_count := 0
	ensemble_io_timestamp_clamp_count := 0
	ensemble_io_last_context := {}
	ensemble_io_emit_count := 0
	ensemble_io_drop_count := 0
	ensemble_io_emit_attempt_count := 0
	ensemble_io_emit_reject_count := 0
	ensemble_io_last_keydown_ms := 0.0
	ensemble_io_last_status_state := ""
	ensemble_io_evidence_ema := 0.0
	ensemble_io_lower_ema := 0.0
	ensemble_io_melody_activity_ema := 0.0
	ensemble_io_last_context_ms := 0.0
	ensemble_io_last_diag_signature := ""
	ensemble_io_last_diag_log_ms := 0.0
	ensemble_timbre_init()
	ensemble_follow_init()
	ensemble_live_init()
	ensemble_model_init()
}

ensemble_mode_name(mode := "")
{
	global ensemble_mode
	if(mode = "")
		mode := ensemble_mode
	if(mode = "piano")
		return "ML Melody Follow - " ensemble_model_instrument_label()
	if(mode = "drum4")
		return "Drum ASKL"
	return "Djem drum 8-key"
}

ensemble_set_mode(mode, followInstrument := "")
{
	global ensemble_mode, ensemble_follow_instrument, ensemble_active
	if(ensemble_active)
		return 0
	if(mode != "piano" && mode != "drum4" && mode != "djem8")
		mode := "piano"
	ensemble_mode := mode
	IniWrite, % ensemble_mode, setting.ini, ensemble, instrument
	if(mode = "piano" && followInstrument != "")
	{
		if(followInstrument != "harmonic" && followInstrument != "leaping"
		&& followInstrument != "lyre")
			followInstrument := "harmonic"
		ensemble_follow_instrument := followInstrument
		IniWrite, % ensemble_follow_instrument, setting.ini, ensemble, follow_instrument
	}
	return 1
}

ensemble_update_controls()
{
	global ensemble_active
	if(ensemble_active)
		GuiControl, main:Disable, ensemble_select
	else
		GuiControl, main:Enable, ensemble_select
}

ensemble_toggle()
{
	global ensemble_active
	if(ensemble_active)
		ensemble_stop("F4")
	else
		ensemble_start()
}

ensemble_piano_output_test()
{
	global ensemble_active, current_game, nonAdmin
	global isBtn1Playing, isBtn1Paused, isBtn2Playing, isBtn2Paused
	if(ensemble_active)
	{
		ttm("请先按 F4 停止合奏，再用 Shift+F4 测试琴键输出", 2200)
		return 0
	}
	if(isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused)
	{
		ttm("请先停止 F9/MIDI 播放，再用 Shift+F4 测试琴键", 2200)
		return 0
	}
	if(current_game != "genshin" || nonAdmin)
	{
		ttm("Shift+F4 琴键测试仅支持管理员模式的原神", 2200)
		return 0
	}
	gameHwnd := WinActive("ahk_exe GenshinImpact.exe")
	if(!gameHwnd)
		gameHwnd := WinActive("ahk_exe YuanShen.exe")
	if(!gameHwnd)
	{
		ttm("请先聚焦原神的21键乐器界面，再按 Shift+F4", 2200)
		return 0
	}
	keyName := ensemble_piano_key_for_note(7)
	if(keyName = "")
		return 0
	; Do not let the Shift modifier transform the probe key in the game.
	KeyWait, Shift, T1
	if(ErrorLevel || !WinActive("ahk_id " gameHwnd))
	{
		ttm("松开 Shift 并保持乐器界面聚焦后重试", 1800)
		return 0
	}
	SendEvent, % "{" keyName " down}"
	Sleep, 95
	SendEvent, % "{" keyName " up}"
	log_write("F4 Piano output probe | key " keyName)
	ttm("Shift+F4 已发送中央琴键；听到声音表示按键链路正常", 2400)
	return 1
}

ensemble_start()
{
	global ensemble_active, ensemble_mode, ensemble_game_hwnd
	global version
	global isBtn1Playing, isBtn1Paused, isBtn2Playing, isBtn2Paused, current_game, nonAdmin
	global sheet_mode, midi_direct_status, playback_resolving
	global ensemble_audio_last_error, ensemble_timer_callback
	global ensemble_audio_baseline, ensemble_audio_previous, ensemble_audio_warmup
	global ensemble_audio_format, ensemble_audio_channels, ensemble_audio_rate
	global ensemble_last_onset_ms, ensemble_ignore_until_ms, ensemble_pattern_step
	global ensemble_beat_ms, ensemble_last_status_ms, ensemble_start_ms
	global ensemble_io_timer_resolution_active, ensemble_io_focus_ok
	global ensemble_io_focus_lost_since_ms, ensemble_io_focus_reset_done
	global f4_cal, ensemble_model_error
	if(f4_calibration_busy())
	{
		statubar_txt("声音校准进行中，请完成或停止录制后再按 F4。")
		return 0
	}

	if(current_game != "genshin")
	{
		statubar_txt("Accompaniment is available for Genshin only.")
		return 0
	}
	if(playback_resolving || (sheet_mode="midi" && midi_direct_status="preparing"))
	{
		statubar_txt("请等待 MIDI 准备完成，再开始实时跟读。")
		return 0
	}
	if(isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused)
	{
		statubar_txt("Stop score playback/MIDI preview before accompaniment.")
		return 0
	}
	if(nonAdmin)
	{
		statubar_txt("Accompaniment cannot send keys in non-admin mode.")
		return 0
	}
	ensemble_game_hwnd := WinActive("ahk_exe GenshinImpact.exe")
	if(!ensemble_game_hwnd)
		ensemble_game_hwnd := WinActive("ahk_exe YuanShen.exe")
	if(!ensemble_game_hwnd)
	{
		statubar_txt("Focus Genshin, open the selected instrument, then press F4.")
		return 0
	}
	modelCapture := ensemble_mode = "piano" && ensemble_model_start()
	if(ensemble_mode="piano" && !modelCapture && IsObject(f4_cal))
	{
		f4_calibration_notice("F4 启动失败", ensemble_model_error)
		return 0
	}
	if(!modelCapture && !ensemble_audio_open())
	{
		statubar_txt("Audio capture failed: " ensemble_audio_last_error)
		return 0
	}

	ensemble_audio_baseline := 0.0
	ensemble_audio_previous := 0.0
	ensemble_audio_warmup := 0
	ensemble_last_onset_ms := 0
	ensemble_ignore_until_ms := ensemble_mode = "piano" ? 0 : A_TickCount + 450
	ensemble_pattern_step := 0
	ensemble_beat_ms := 0.0
	ensemble_last_status_ms := 0
	ensemble_reset_piano_state()
	ensemble_start_ms := A_TickCount
	if(ensemble_mode = "piano")
	{
		nowMs := ensemble_clock_now_ms()
		ensemble_follow_start(nowMs)
        f4_memory_start(nowMs)
		ensemble_io_focus_ok := 1
		ensemble_io_focus_lost_since_ms := 0.0
		ensemble_io_focus_reset_done := 0
	}
	ensemble_active := 1
	if(!ensemble_io_timer_resolution_active)
	{
		DllCall("winmm\timeBeginPeriod", "UInt", 1)
		ensemble_io_timer_resolution_active := 1
	}
	if(ensemble_mode != "piano")
		SetKeyDelay, 1, 25
	timerPeriod := ensemble_mode = "piano" ? 5 : 15
	SetTimer, % ensemble_timer_callback, %timerPeriod%
	ensemble_update_controls()
	if(ensemble_mode = "piano")
	{
		statubar_txt("F4 ML Melody Follow starting - " ensemble_model_instrument_label() " | F4 Stop")
		log_write("F4 ML Melody Follow start | DIRECT | loaded score ignored"
			. " | app " version
			. " | model " ensemble_model_instrument_cli()
			. (modelCapture ? " | ONNX loopback | Session reset"
				: " | legacy fallback"))
		ttm("F4 跟读已启动；现场记忆与同步设置可在设置页调整", 3600)
	}
	else
		statubar_txt("Accompaniment listening: " ensemble_mode_name() " | F4 Stop")
	return 1
}

ensemble_stop(reason := "")
{
	global ensemble_active, ensemble_timer_callback
	global ensemble_piano_pending_at_ms, ensemble_harmony_due_ms
	global ensemble_phrase_response_queue
	global ensemble_drum_fill_queue
	global ensemble_mode, ensemble_io_timer_resolution_active
	wasActive := ensemble_active
	ensemble_active := 0
	ensemble_piano_pending_at_ms := 0
	ensemble_harmony_due_ms := 0
	ensemble_phrase_response_queue := Array()
	ensemble_drum_fill_queue := Array()
	if(IsObject(ensemble_timer_callback))
		SetTimer, % ensemble_timer_callback, Off
	if(ensemble_mode = "piano")
	{
		nowMs := ensemble_clock_now_ms()
		sessionSummary := ensemble_model_session_summary()
		f4_memory_stop(nowMs)
		ensemble_follow_stop(nowMs)
		ensemble_io_clear_output(nowMs)
		ensemble_model_stop()
	}
	ensemble_audio_close()
	if(ensemble_io_timer_resolution_active)
	{
		DllCall("winmm\timeEndPeriod", "UInt", 1)
		ensemble_io_timer_resolution_active := 0
	}
	SetKeyDelay, -1, -1
	ensemble_update_controls()
	if(wasActive)
	{
		if(ensemble_mode = "piano")
			log_write("F4 Piano Follow stop | " reason " | " sessionSummary)
		statubar_txt("Accompaniment stopped" (reason != "" ? " (" reason ")" : "") ".")
	}
}

ensemble_audio_open()
{
	global ensemble_audio_enumerator, ensemble_audio_device, ensemble_audio_client
	global ensemble_audio_capture, ensemble_audio_mix_format, ensemble_audio_started
	global ensemble_audio_com_initialized, ensemble_audio_last_error
	global ensemble_audio_format, ensemble_audio_channels, ensemble_audio_rate
	global ensemble_audio_block_align, ensemble_audio_bits

	ensemble_audio_close()
	ensemble_audio_last_error := ""

	hr := DllCall("ole32\CoInitializeEx", "ptr", 0, "uint", 0, "int")
	if(hr >= 0)
		ensemble_audio_com_initialized := 1
	else if(hr != -2147417850) ; RPC_E_CHANGED_MODE is safe: COM is already initialized.
		return ensemble_audio_fail("COM " ensemble_hresult(hr))

	VarSetCapacity(clsidEnumerator, 16, 0)
	VarSetCapacity(iidEnumerator, 16, 0)
	VarSetCapacity(iidAudioClient, 16, 0)
	VarSetCapacity(iidCaptureClient, 16, 0)
	if(DllCall("ole32\CLSIDFromString", "wstr", "{BCDE0395-E52F-467C-8E3D-C4579291692E}", "ptr", &clsidEnumerator, "int") < 0
	|| DllCall("ole32\CLSIDFromString", "wstr", "{A95664D2-9614-4F35-A746-DE8DB63617E6}", "ptr", &iidEnumerator, "int") < 0
	|| DllCall("ole32\CLSIDFromString", "wstr", "{1CB9AD4C-DBFA-4C32-B178-C2F568A703B2}", "ptr", &iidAudioClient, "int") < 0
	|| DllCall("ole32\CLSIDFromString", "wstr", "{C8ADBD64-E71E-48A0-A4DE-185C395CD317}", "ptr", &iidCaptureClient, "int") < 0)
		return ensemble_audio_fail("Core Audio GUID")

	hr := DllCall("ole32\CoCreateInstance"
		, "ptr", &clsidEnumerator, "ptr", 0, "uint", 23
		, "ptr", &iidEnumerator, "ptr*", ensemble_audio_enumerator, "int")
	if(hr < 0 || !ensemble_audio_enumerator)
		return ensemble_audio_fail("device enumerator " ensemble_hresult(hr))

	; eRender = 0, eConsole = 0: games normally follow the Console default.
	; The old Multimedia role can point at a different headset on multi-device PCs.
	hr := DllCall(ensemble_vtable(ensemble_audio_enumerator, 4)
		, "ptr", ensemble_audio_enumerator, "int", 0, "int", 0
		, "ptr*", ensemble_audio_device, "int")
	if(hr < 0 || !ensemble_audio_device)
		return ensemble_audio_fail("default output " ensemble_hresult(hr))

	hr := DllCall(ensemble_vtable(ensemble_audio_device, 3)
		, "ptr", ensemble_audio_device, "ptr", &iidAudioClient, "uint", 23
		, "ptr", 0, "ptr*", ensemble_audio_client, "int")
	if(hr < 0 || !ensemble_audio_client)
		return ensemble_audio_fail("audio client " ensemble_hresult(hr))

	hr := DllCall(ensemble_vtable(ensemble_audio_client, 8)
		, "ptr", ensemble_audio_client, "ptr*", ensemble_audio_mix_format, "int")
	if(hr < 0 || !ensemble_audio_mix_format)
		return ensemble_audio_fail("mix format " ensemble_hresult(hr))

	formatTag := NumGet(ensemble_audio_mix_format + 0, 0, "UShort")
	ensemble_audio_channels := NumGet(ensemble_audio_mix_format + 0, 2, "UShort")
	ensemble_audio_rate := NumGet(ensemble_audio_mix_format + 0, 4, "UInt")
	ensemble_audio_block_align := NumGet(ensemble_audio_mix_format + 0, 12, "UShort")
	ensemble_audio_bits := NumGet(ensemble_audio_mix_format + 0, 14, "UShort")
	subFormatTag := formatTag
	if(formatTag = 0xFFFE)
		subFormatTag := NumGet(ensemble_audio_mix_format + 0, 24, "UInt")
	if(subFormatTag = 3 && ensemble_audio_bits = 32)
		ensemble_audio_format := "float"
	else if(subFormatTag = 1 && (ensemble_audio_bits = 16 || ensemble_audio_bits = 24 || ensemble_audio_bits = 32))
		ensemble_audio_format := "pcm"
	else
		return ensemble_audio_fail("unsupported " ensemble_audio_bits "-bit mix format")
	if(ensemble_audio_channels < 1 || ensemble_audio_block_align < 1)
		return ensemble_audio_fail("invalid mix format")

	; Shared-mode WASAPI loopback. Polling avoids adding an event/message subsystem.
	hr := DllCall(ensemble_vtable(ensemble_audio_client, 3)
		, "ptr", ensemble_audio_client, "int", 0, "uint", 0x20000
		, "int64", 0, "int64", 0, "ptr", ensemble_audio_mix_format, "ptr", 0, "int")
	if(hr < 0)
		return ensemble_audio_fail("loopback init " ensemble_hresult(hr))

	hr := DllCall(ensemble_vtable(ensemble_audio_client, 14)
		, "ptr", ensemble_audio_client, "ptr", &iidCaptureClient
		, "ptr*", ensemble_audio_capture, "int")
	if(hr < 0 || !ensemble_audio_capture)
		return ensemble_audio_fail("capture client " ensemble_hresult(hr))

	hr := DllCall(ensemble_vtable(ensemble_audio_client, 10)
		, "ptr", ensemble_audio_client, "int")
	if(hr < 0)
		return ensemble_audio_fail("capture start " ensemble_hresult(hr))
	ensemble_audio_started := 1
	return 1
}

ensemble_audio_fail(message)
{
	global ensemble_audio_last_error
	ensemble_audio_last_error := message
	ensemble_audio_close()
	return 0
}

ensemble_audio_close()
{
	global ensemble_audio_enumerator, ensemble_audio_device, ensemble_audio_client
	global ensemble_audio_capture, ensemble_audio_mix_format, ensemble_audio_started
	global ensemble_audio_com_initialized

	if(ensemble_audio_started && ensemble_audio_client)
		DllCall(ensemble_vtable(ensemble_audio_client, 11), "ptr", ensemble_audio_client, "int")
	ensemble_audio_started := 0
	ensemble_com_release(ensemble_audio_capture)
	ensemble_com_release(ensemble_audio_client)
	ensemble_com_release(ensemble_audio_device)
	ensemble_com_release(ensemble_audio_enumerator)
	if(ensemble_audio_mix_format)
	{
		DllCall("ole32\CoTaskMemFree", "ptr", ensemble_audio_mix_format)
		ensemble_audio_mix_format := 0
	}
	if(ensemble_audio_com_initialized)
	{
		DllCall("ole32\CoUninitialize")
		ensemble_audio_com_initialized := 0
	}
}

ensemble_audio_tick()
{
	global ensemble_active, ensemble_audio_capture, ensemble_audio_last_error
	global ensemble_mode, ensemble_audio_rate
	global ensemble_model_started
	global ensemble_io_last_packet_ms, ensemble_io_packet_count
	global ensemble_io_silent_packet_count, ensemble_io_timestamp_error_count
	global ensemble_io_timestamp_clamp_count
	Critical, 5
	if(!ensemble_active)
	{
		Critical, Off
		return
	}
	if(ensemble_mode = "piano" && ensemble_model_started)
	{
		nowMs := ensemble_clock_now_ms()
		ensemble_process_pending_piano(nowMs, "schedule")
		ensemble_model_poll(nowMs)
		if(ensemble_active)
			ensemble_process_pending_piano(ensemble_clock_now_ms(), "analysis")
		Critical, Off
		return
	}
	if(!ensemble_audio_capture)
	{
		Critical, Off
		return
	}

	if(ensemble_mode = "piano")
		ensemble_process_pending_piano(ensemble_clock_now_ms(), "schedule")

	Loop, 16
	{
		packetFrames := 0
		hr := DllCall(ensemble_vtable(ensemble_audio_capture, 5)
			, "ptr", ensemble_audio_capture, "uint*", packetFrames, "int")
		if(hr < 0)
		{
			ensemble_audio_last_error := "packet " ensemble_hresult(hr)
			ensemble_stop("audio error")
			Critical, Off
			return
		}
		if(packetFrames = 0)
			break

		dataPtr := 0
		frameCount := 0
		flags := 0
		devicePosition := 0
		qpcPosition := 0
		hr := DllCall(ensemble_vtable(ensemble_audio_capture, 3)
			, "ptr", ensemble_audio_capture, "ptr*", dataPtr, "uint*", frameCount
			, "uint*", flags, "int64*", devicePosition, "int64*", qpcPosition, "int")
		if(hr < 0)
		{
			ensemble_audio_last_error := "buffer " ensemble_hresult(hr)
			ensemble_stop("audio error")
			Critical, Off
			return
		}

		if(ensemble_mode = "piano")
		{
			captureNowMs := ensemble_clock_now_ms()
			packetTimeMs := ensemble_capture_packet_start_ms(qpcPosition, flags
				, frameCount, ensemble_audio_rate, captureNowMs)
			ensemble_io_last_packet_ms := captureNowMs
			ensemble_io_packet_count += 1
			if(flags & 0x2)
				ensemble_io_silent_packet_count += 1
			if(flags & 0x4)
				ensemble_io_timestamp_error_count += 1
			else if(qpcPosition > 0)
			{
				packetDurationMs := frameCount * 1000.0 / Max(1, ensemble_audio_rate)
				rawPacketStartMs := qpcPosition / 10000.0
				rawPacketEndMs := rawPacketStartMs + packetDurationMs
				if(rawPacketEndMs > captureNowMs + 5.0
				|| rawPacketStartMs < captureNowMs - 5000.0)
					ensemble_io_timestamp_clamp_count += 1
			}
		}
		else
			packetTimeMs := A_TickCount + 0.0
		if((flags & 0x2) && ensemble_mode = "piano" && frameCount)
			ensemble_process_silent_audio_packet(frameCount, packetTimeMs)
		else if(dataPtr && frameCount)
			ensemble_process_audio_packet(dataPtr, frameCount, packetTimeMs)

		hrRelease := DllCall(ensemble_vtable(ensemble_audio_capture, 4)
			, "ptr", ensemble_audio_capture, "uint", frameCount, "int")
		if(hrRelease < 0)
		{
			ensemble_audio_last_error := "release " ensemble_hresult(hrRelease)
			ensemble_stop("audio error")
			Critical, Off
			return
		}
	}
	if(ensemble_mode = "piano")
		ensemble_process_pending_piano(ensemble_clock_now_ms(), "analysis")
	else
		ensemble_process_pending_drums(A_TickCount)
	Critical, Off
}

ensemble_capture_packet_start_ms(qpcPosition, flags, frameCount, sampleRate, captureNowMs)
{
	; AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR (0x4) means qpcPosition is invalid.
	; Estimate the packet start from current QPC so the processing function's
	; end-of-packet timestamp stays in the same monotonic clock domain.
	packetDurationMs := frameCount * 1000.0 / Max(1, sampleRate)
	if(qpcPosition > 0 && !(flags & 0x4))
	{
		rawPacketStartMs := qpcPosition / 10000.0
		rawPacketEndMs := rawPacketStartMs + packetDurationMs
		; Some loopback drivers report the endpoint presentation clock roughly
		; 200 ms ahead of QueryPerformanceCounter.  Never let future audio move the
		; beat anchor or deadline into that future clock domain.
		if(rawPacketEndMs <= captureNowMs + 5.0
		&& rawPacketStartMs >= captureNowMs - 5000.0)
			return rawPacketStartMs
	}
	return captureNowMs - packetDurationMs
}

ensemble_audio_signal_present(energy, peak)
{
	; This is only a presence test.  Musical onset gates remain much stricter.
	return peak > 0.00001 || energy > 0.00001
}

ensemble_process_silent_audio_packet(frameCount, packetTimeMs := 0)
{
	global ensemble_audio_rate, ensemble_audio_baseline, ensemble_audio_previous
	global ensemble_audio_warmup, ensemble_pitch_buffer, ensemble_pitch_sample_rate
	global ensemble_io_last_packet_energy, ensemble_io_last_audio_ms
	global ensemble_io_evidence_ema

	if(frameCount < 1 || ensemble_audio_rate < 1)
		return
	frameStep := Max(1, Round(ensemble_audio_rate / 12000.0))
	zeroCount := Ceil(frameCount / frameStep)
	Loop, % zeroCount
		ensemble_pitch_buffer.Push(0.0)
	if(ensemble_pitch_buffer.Length() > 1152)
		ensemble_pitch_buffer.RemoveAt(1, ensemble_pitch_buffer.Length() - 1152)
	ensemble_pitch_sample_rate := ensemble_audio_rate / frameStep
	ensemble_io_last_packet_energy := 0.0
	ensemble_io_evidence_ema *= 0.94
	ensemble_audio_previous := 0.0
	ensemble_audio_baseline *= 0.985
	ensemble_audio_warmup += 1
}

ensemble_process_audio_packet(dataPtr, frameCount, packetTimeMs := 0)
{
	global ensemble_audio_format, ensemble_audio_channels, ensemble_audio_rate
	global ensemble_audio_block_align, ensemble_audio_bits
	global ensemble_audio_baseline, ensemble_audio_previous, ensemble_audio_warmup
	global ensemble_ignore_until_ms
	global ensemble_mode, ensemble_pitch_buffer, ensemble_pitch_sample_rate
	global ensemble_pitch_collect_after_ms, ensemble_io_last_packet_energy
	global ensemble_io_last_packet_peak, ensemble_io_last_signal_ms
	global ensemble_io_last_audio_ms, ensemble_io_signal_packet_count
	global ensemble_io_self_onset_until_ms

	if(frameCount < 1 || ensemble_audio_channels < 1)
		return
	bytesPerSample := ensemble_audio_block_align // ensemble_audio_channels
	if(bytesPerSample < 1)
		return

	; About 12 kHz of mono observations is sufficient for attack-energy tracking.
	frameStep := Max(1, Round(ensemble_audio_rate / 12000.0))
	sumAbs := 0.0
	peak := 0.0
	sampleCount := 0
	frame := 0
	while(frame < frameCount)
	{
		monoSample := 0.0
		channel := 0
		while(channel < ensemble_audio_channels)
		{
			offset := frame * ensemble_audio_block_align + channel * bytesPerSample
			sample := ensemble_read_audio_sample(dataPtr + offset, ensemble_audio_format, ensemble_audio_bits)
			monoSample += sample
			value := Abs(sample)
			sumAbs += value
			if(value > peak)
				peak := value
			sampleCount += 1
			channel += 1
		}
		if(ensemble_mode = "piano")
			ensemble_pitch_buffer.Push(monoSample / ensemble_audio_channels)
		frame += frameStep
	}
	if(ensemble_mode = "piano")
	{
		ensemble_pitch_sample_rate := ensemble_audio_rate / frameStep
		if(ensemble_pitch_buffer.Length() > 1152)
			ensemble_pitch_buffer.RemoveAt(1, ensemble_pitch_buffer.Length() - 1152)
	}
	if(sampleCount < 1)
		return

	energy := 0.65 * (sumAbs / sampleCount) + 0.35 * peak
	if(ensemble_mode = "piano" && packetTimeMs > 0)
		nowMs := packetTimeMs + frameCount * 1000.0 / Max(1, ensemble_audio_rate)
	else
		nowMs := A_TickCount + 0.0
	if(ensemble_mode = "piano")
	{
		ensemble_io_last_packet_peak := peak
		; Presence is deliberately much looser than the onset/analysis threshold.
		; A quiet but real stream must not be mislabeled as no audio input.
		if(ensemble_audio_signal_present(energy, peak))
		{
			ensemble_io_last_signal_ms := nowMs
			ensemble_io_signal_packet_count += 1
		}
	}
	ensemble_audio_warmup += 1
	if(ensemble_audio_warmup <= 24)
	{
		if(ensemble_audio_warmup = 1)
			ensemble_audio_baseline := energy
		else
			ensemble_audio_baseline := ensemble_audio_baseline * 0.88 + energy * 0.12
		ensemble_audio_previous := energy
		return
	}

	oldBaseline := Max(0.00035, ensemble_audio_baseline)
	rise := energy - ensemble_audio_previous
	ratio := energy / oldBaseline
	ensemble_io_last_packet_energy := energy
	minEnergy := ensemble_mode = "piano" ? 0.0008 : 0.0025
	minPeak := ensemble_mode = "piano" ? 0.0020 : 0.0060
	minRatio := ensemble_mode = "piano" ? 1.22 : 1.70
	minRise := ensemble_mode = "piano"
		? Max(0.00025, oldBaseline * 0.07)
		: Max(0.00090, oldBaseline * 0.16)
	if(ensemble_mode = "piano" && energy >= minEnergy && peak >= minPeak)
		ensemble_io_last_audio_ms := nowMs
	if(ensemble_mode = "piano")
	{
		; The follower owns piano attack hysteresis and self-echo rejection.
		; It must see every packet so a sustained tail can re-arm correctly.
		if(ensemble_follow_audio_gate(nowMs, energy, peak, oldBaseline, rise, ratio))
			ensemble_handle_onset(nowMs, ratio)
	}
	else if(nowMs >= ensemble_ignore_until_ms
	&& energy >= minEnergy
	&& peak >= minPeak
	&& ratio >= minRatio
	&& rise >= minRise)
		ensemble_handle_onset(nowMs, ratio)

	; Follow quiet material quickly, but do not let a transient immediately raise the floor.
	if(energy <= oldBaseline * 1.35)
		ensemble_audio_baseline := oldBaseline * 0.965 + energy * 0.035
	else
		ensemble_audio_baseline := oldBaseline * 0.995 + energy * 0.005
	ensemble_audio_previous := energy
}

ensemble_read_audio_sample(address, format, bits)
{
	if(format = "float")
		return NumGet(address + 0, 0, "Float")
	if(bits = 16)
		return NumGet(address + 0, 0, "Short") / 32768.0
	if(bits = 24)
	{
		value := NumGet(address + 0, 0, "UChar")
			| (NumGet(address + 0, 1, "UChar") << 8)
			| (NumGet(address + 0, 2, "UChar") << 16)
		if(value & 0x800000)
			value -= 0x1000000
		return value / 8388608.0
	}
	return NumGet(address + 0, 0, "Int") / 2147483648.0
}

ensemble_handle_onset(nowMs, strength)
{
	global ensemble_active, ensemble_mode, ensemble_game_hwnd
	global ensemble_last_onset_ms, ensemble_ignore_until_ms, ensemble_pattern_step
	global ensemble_beat_ms
	global ensemble_piano_pending_at_ms, ensemble_piano_pending_strength
	global ensemble_piano_pending_onset_ms
	global ensemble_piano_pending_attempt, ensemble_piano_pending_candidate
	global ensemble_piano_pending_candidate_confidence

	if(!ensemble_active)
		return
	gap := 0
	if(ensemble_last_onset_ms)
	{
		gap := nowMs - ensemble_last_onset_ms
		minGap := ensemble_mode = "piano" ? 45 : 220
		if(gap < minGap)
			return
	}
	ensemble_last_onset_ms := nowMs

	if(!WinActive("ahk_id " ensemble_game_hwnd))
		return

	if(ensemble_mode = "piano")
	{
		; One accepted peer attack drives one melody-shadow output.
		ensemble_follow_onset(nowMs, strength)
		return
	}

	ensemble_drum_onset_observed(nowMs, strength, gap)
	ensemble_update_runtime_status(nowMs)
}

ensemble_reset_piano_state()
{
	global ensemble_pitch_buffer, ensemble_pitch_histogram
	global ensemble_piano_pending_at_ms, ensemble_piano_pending_strength
	global ensemble_piano_pending_onset_ms, ensemble_piano_current_chord
	global ensemble_piano_last_pitch, ensemble_piano_last_note
	global ensemble_piano_pending_attempt, ensemble_piano_pending_candidate
	global ensemble_piano_pending_candidate_confidence
	global ensemble_pitch_events, ensemble_pitch_collect_after_ms
	global ensemble_last_pitch_scan_ms, ensemble_last_pitch_event_ms
	global ensemble_piano_scan_candidate, ensemble_piano_scan_candidate_count
	global ensemble_piano_last_harmony_ms
	global ensemble_piano_meter, ensemble_piano_meter_confidence
	global ensemble_piano_meter_candidate, ensemble_piano_meter_candidate_phase
	global ensemble_piano_meter_candidate_count, ensemble_piano_downbeat_phase
	global ensemble_piano_downbeat_ms, ensemble_piano_last_support_note
	global ensemble_own_pitch_classes, ensemble_own_notes, ensemble_own_pitch_until_ms
	global ensemble_phrase_onsets, ensemble_phrase_start_ms, ensemble_phrase_last_source_ms
	global ensemble_phrase_responded_source_ms, ensemble_phrase_response_queue
	global ensemble_phrase_response_chord
	global ensemble_drum_next_beat_ms, ensemble_drum_beat_index
	global ensemble_drum_last_fill_source_ms, ensemble_drum_fill_queue
	global ensemble_drum_meter, ensemble_drum_meter_confidence
	global ensemble_drum_meter_candidate, ensemble_drum_meter_candidate_phase
	global ensemble_drum_meter_candidate_count, ensemble_drum_downbeat_phase
	global ensemble_drum_downbeat_ms, ensemble_drum_last_fill_bar
	global ensemble_onset_history, ensemble_beat_anchor_ms, ensemble_beat_locked
	global ensemble_beat_confidence, ensemble_next_grid_beat_ms, ensemble_grid_beat_index
	global ensemble_harmony_due_ms, ensemble_harmony_role
	global ensemble_piano_candidate_chord, ensemble_piano_candidate_bars
	global ensemble_piano_bar_index

	ensemble_pitch_buffer := Array()
	ensemble_pitch_histogram := Array()
	Loop, 12
		ensemble_pitch_histogram.Push(0.0)
	ensemble_piano_pending_at_ms := 0
	ensemble_piano_pending_strength := 0.0
	ensemble_piano_pending_onset_ms := 0
	ensemble_piano_pending_attempt := 0
	ensemble_piano_pending_candidate := -1
	ensemble_piano_pending_candidate_confidence := 0.0
	ensemble_piano_current_chord := ""
	ensemble_piano_last_pitch := -1
	ensemble_piano_last_note := -1
	ensemble_pitch_events := Array()
	ensemble_pitch_collect_after_ms := 0
	ensemble_last_pitch_scan_ms := 0
	ensemble_last_pitch_event_ms := 0
	ensemble_piano_scan_candidate := -1
	ensemble_piano_scan_candidate_count := 0
	ensemble_piano_last_harmony_ms := 0
	ensemble_piano_meter := 0
	ensemble_piano_meter_confidence := 0.0
	ensemble_piano_meter_candidate := 0
	ensemble_piano_meter_candidate_phase := 0
	ensemble_piano_meter_candidate_count := 0
	ensemble_piano_downbeat_phase := 0
	ensemble_piano_downbeat_ms := 0.0
	ensemble_piano_last_support_note := -1
	ensemble_own_pitch_classes := Array()
	ensemble_own_notes := Array()
	ensemble_own_pitch_until_ms := 0
	ensemble_phrase_onsets := Array()
	ensemble_phrase_start_ms := 0
	ensemble_phrase_last_source_ms := 0
	ensemble_phrase_responded_source_ms := 0
	ensemble_phrase_response_queue := Array()
	ensemble_phrase_response_chord := ""
	ensemble_drum_next_beat_ms := 0.0
	ensemble_drum_beat_index := 0
	ensemble_drum_last_fill_source_ms := 0
	ensemble_drum_fill_queue := Array()
	ensemble_drum_meter := 0
	ensemble_drum_meter_confidence := 0.0
	ensemble_drum_meter_candidate := 0
	ensemble_drum_meter_candidate_phase := 0
	ensemble_drum_meter_candidate_count := 0
	ensemble_drum_downbeat_phase := 0
	ensemble_drum_downbeat_ms := 0.0
	ensemble_drum_last_fill_bar := -1000
	ensemble_onset_history := Array()
	ensemble_beat_anchor_ms := 0.0
	ensemble_beat_locked := 0
	ensemble_beat_confidence := 0.0
	ensemble_next_grid_beat_ms := 0.0
	ensemble_grid_beat_index := 0
	ensemble_harmony_due_ms := 0.0
	ensemble_harmony_role := -1
	ensemble_piano_candidate_chord := ""
	ensemble_piano_candidate_bars := 0
	ensemble_piano_bar_index := 0
	global ensemble_io_analysis_last_ms, ensemble_io_release_queue
	global ensemble_io_pending_plans, ensemble_io_keys_down
	global ensemble_io_self_mask_until, ensemble_io_self_onset_until_ms
	global ensemble_io_last_context, ensemble_io_emit_count, ensemble_io_drop_count
	global ensemble_io_emit_attempt_count, ensemble_io_emit_reject_count
	global ensemble_io_focus_lost_since_ms, ensemble_io_focus_reset_done
	global ensemble_io_last_keydown_ms, ensemble_io_last_status_state
	global ensemble_io_evidence_ema, ensemble_io_lower_ema
	global ensemble_io_melody_activity_ema, ensemble_io_last_context_ms
	global ensemble_io_last_diag_signature, ensemble_io_last_diag_log_ms
	global ensemble_io_last_packet_energy, ensemble_io_last_packet_peak
	global ensemble_io_last_packet_ms, ensemble_io_last_signal_ms, ensemble_io_last_audio_ms
	global ensemble_io_packet_count, ensemble_io_signal_packet_count
	global ensemble_io_silent_packet_count, ensemble_io_timestamp_error_count
	global ensemble_io_timestamp_clamp_count
	ensemble_io_analysis_last_ms := 0.0
	ensemble_io_release_queue := Array()
	ensemble_io_pending_plans := Array()
	ensemble_io_keys_down := {}
	ensemble_io_self_mask_until := {}
	ensemble_io_self_onset_until_ms := 0.0
	ensemble_io_last_context := {}
	ensemble_io_emit_count := 0
	ensemble_io_drop_count := 0
	ensemble_io_emit_attempt_count := 0
	ensemble_io_emit_reject_count := 0
	ensemble_io_focus_lost_since_ms := 0.0
	ensemble_io_focus_reset_done := 0
	ensemble_io_last_keydown_ms := 0.0
	ensemble_io_last_status_state := ""
	ensemble_io_evidence_ema := 0.0
	ensemble_io_lower_ema := 0.0
	ensemble_io_melody_activity_ema := 0.0
	ensemble_io_last_context_ms := 0.0
	ensemble_io_last_diag_signature := ""
	ensemble_io_last_diag_log_ms := 0.0
	ensemble_io_last_packet_ms := 0.0
	ensemble_io_last_signal_ms := 0.0
	ensemble_io_last_audio_ms := 0.0
	ensemble_io_last_packet_energy := 0.0
	ensemble_io_last_packet_peak := 0.0
	ensemble_io_packet_count := 0
	ensemble_io_signal_packet_count := 0
	ensemble_io_silent_packet_count := 0
	ensemble_io_timestamp_error_count := 0
	ensemble_io_timestamp_clamp_count := 0
	ensemble_follow_init()
}

ensemble_process_pending_piano(nowMs := 0, phase := "all")
{
	global ensemble_active, ensemble_mode
	if(!ensemble_active || ensemble_mode != "piano")
		return
	if(nowMs <= 0)
		nowMs := ensemble_clock_now_ms()
	; Releases/focus run before capture.  The onset-gated spectrum runs afterward.
	if(phase != "analysis")
		ensemble_follow_schedule(nowMs)
	if(phase != "schedule")
		ensemble_follow_analyze(nowMs)
}

ensemble_clock_now_ms()
{
	global freq
	if(!freq)
		DllCall("QueryPerformanceFrequency", "Int64P", freq)
	DllCall("QueryPerformanceCounter", "Int64P", counter)
	return counter * 1000.0 / Max(1, freq)
}

ensemble_live_observe(nowMs, strength)
{
	global ensemble_onset_history
	global ensemble_io_focus_ok
	if(!ensemble_io_focus_ok)
		return 0

	; Keep a longer, high-resolution onset trace than the old fallback tracker.
	; The timestamp comes from WASAPI QPC, not from when this AHK callback ran.
	ensemble_onset_history.Push({"time":nowMs + 0.0
		, "strength":Min(4.0, Max(0.05, strength + 0.0))})
	while(ensemble_onset_history.Length() > 48
	|| (ensemble_onset_history.Length() > 0
	&& nowMs - ensemble_onset_history[1].time > 18000))
		ensemble_onset_history.RemoveAt(1)
	beatCandidates := ensemble_live_tempo_candidates(nowMs)
	if(!IsObject(beatCandidates) || beatCandidates.Length() < 1)
		return 0
	; Let the state engine choose the tempo candidate first.  Meter phase must be
	; measured against that exact confirmed beat/anchor; using beatCandidates[1]
	; here could put the downbeat in a different coordinate system than planning.
	timingResult := ensemble_live_observe_timing(nowMs, beatCandidates)
	if(IsObject(timingResult) && IsObject(timingResult.beat)
	&& timingResult.beat.beatMs > 0)
	{
		selectedBeat := {"beatMs":timingResult.beat.beatMs
			, "anchorMs":timingResult.beat.anchorMs}
		meterCandidates := ensemble_live_meter_candidates(selectedBeat)
		ensemble_live_observe_meter_candidates(nowMs, meterCandidates)
		ensemble_live_tick(nowMs)
	}
	return 1
}

ensemble_live_tempo_candidates(nowMs)
{
	global ensemble_onset_history
	periodSeeds := Array()
	count := ensemble_onset_history.Length()
	if(count < 6)
		return Array()
	startIndex := Max(1, count - 23)
	left := startIndex
	while(left < count)
	{
		right := left + 1
		while(right <= count)
		{
			gapMs := ensemble_onset_history[right].time
				- ensemble_onset_history[left].time
			if(gapMs > 4200)
				break
			division := 1
			while(division <= 12)
			{
				periodMs := gapMs / division
				if(periodMs >= 250 && periodMs <= 900)
					ensemble_live_add_period_seed(periodSeeds, periodMs)
				division += 1
			}
			right += 1
		}
		left += 1
	}
	if(periodSeeds.Length() < 1)
		return Array()

	ranked := Array()
	For _, periodMs in periodSeeds
	{
		candidate := ensemble_live_score_period(periodMs, startIndex, count)
		if(!IsObject(candidate) || candidate.confidence < 0.45)
			continue
		ensemble_live_insert_timing_candidate(ranked, candidate)
	}
	result := Array()
	For _, candidate in ranked
	{
		duplicate := 0
		For _, chosen in result
		{
			if(Abs(candidate.beatMs - chosen.beatMs)
			/ chosen.beatMs < 0.035)
			{
				duplicate := 1
				break
			}
		}
		if(!duplicate)
			result.Push(candidate)
		if(result.Length() >= 4)
			break
	}
	return result
}

ensemble_live_add_period_seed(ByRef seeds, periodMs)
{
	For _, existing in seeds
	{
		if(Abs(existing - periodMs) / existing < 0.012)
			return
	}
	seeds.Push(periodMs + 0.0)
}

ensemble_live_score_period(periodMs, startIndex, endIndex)
{
	global ensemble_onset_history
	best := ""
	anchorStart := Max(startIndex, endIndex - 7)
	anchorIndex := anchorStart
	while(anchorIndex <= endIndex)
	{
		anchorMs := ensemble_onset_history[anchorIndex].time
		totalWeight := 0.0
		alignedWeight := 0.0
		errorWeight := 0.0
		matchedWeight := 0.0
		alignedCount := 0
		index := startIndex
		while(index <= endIndex)
		{
			event := ensemble_onset_history[index]
			weight := 0.40 + Min(4.0, event.strength) * 0.22
			cycles := (event.time - anchorMs) / periodMs
			errorBeats := Abs(cycles - Round(cycles))
			totalWeight += weight
			if(errorBeats <= 0.20)
			{
				alignment := 1.0 - errorBeats / 0.20
				alignedWeight += weight * alignment
				errorWeight += weight * errorBeats
				matchedWeight += weight
				alignedCount += 1
			}
			index += 1
		}
		coverage := totalWeight > 0 ? alignedWeight / totalWeight : 0.0
		phaseError := alignedCount > 0
			? errorWeight / Max(0.001, matchedWeight) : 1.0
		support := Min(1.0, alignedCount / 12.0)
		confidence := Min(0.98, coverage * 0.82 + support * 0.18)
		; When two grids explain the same attacks, the slightly slower pulse is a
		; safer accompaniment beat. Strong 6/8 evidence still wins at ~250 ms.
		preference := periodMs >= 360 && periodMs <= 780 ? 0.018 : 0.0
		score := confidence + preference - Min(0.20, phaseError * 0.30)
		candidate := {"beatMs":periodMs + 0.0, "anchorMs":anchorMs + 0.0
			, "confidence":confidence, "phaseErrorBeats":phaseError
			, "alignedCount":alignedCount, "score":score}
		if(!IsObject(best) || candidate.score > best.score)
			best := candidate
		anchorIndex += 1
	}
	return best
}

ensemble_live_insert_timing_candidate(ByRef ranked, candidate)
{
	if(ranked.Length() < 1)
	{
		ranked.Push(candidate)
		return
	}
	Loop, % ranked.Length()
	{
		if(candidate.score > ranked[A_Index].score)
		{
			ranked.InsertAt(A_Index, candidate)
			return
		}
	}
	ranked.Push(candidate)
}

ensemble_live_meter_candidates(beatCandidate)
{
	global ensemble_onset_history
	global ensemble_live_beat_anchor_ms
	result := Array()
	if(!IsObject(beatCandidate) || ensemble_onset_history.Length() < 8)
		return result
	beatMs := beatCandidate.beatMs
	anchorMs := beatCandidate.anchorMs
	cycles := {}
	minCycle := 2147483647
	maxCycle := -2147483647
	peakStrength := 0.0
	For _, event in ensemble_onset_history
	{
		cycleFloat := (event.time - anchorMs) / beatMs
		cycle := Round(cycleFloat)
		if(Abs(cycleFloat - cycle) > 0.20)
			continue
		strength := Min(4.0, Max(0.0, event.strength + 0.0))
		if(!cycles.HasKey(cycle) || strength > cycles[cycle])
			cycles[cycle] := strength
		peakStrength := Max(peakStrength, strength)
		minCycle := Min(minCycle, cycle)
		maxCycle := Max(maxCycle, cycle)
	}
	if(peakStrength <= 0 || maxCycle <= minCycle)
		return result
	strengthSum := 0.0
	strengthSquareSum := 0.0
	strengthCount := 0
	For _, cycleStrength in cycles
	{
		normalizedStrength := cycleStrength / peakStrength
		strengthSum += normalizedStrength
		strengthSquareSum += normalizedStrength * normalizedStrength
		strengthCount += 1
	}
	strengthMean := strengthCount > 0 ? strengthSum / strengthCount : 0.0
	strengthVariance := strengthCount > 0
		? Max(0.0, strengthSquareSum / strengthCount - strengthMean * strengthMean) : 0.0
	strengthDeviation := Sqrt(strengthVariance)
	; Genshin has no velocity and many melody-only performances have no usable
	; accent pattern.  A stable pulse must not remain silent forever just because
	; the meter template is unknowable: use a conservative provisional 4/4 grid.
	; Clear 3/4 or 6/8 accents still take the scored path below.
	if(strengthCount >= 8 && strengthDeviation < 0.105)
	{
		provisionalPhase := ensemble_live_beat_anchor_ms
			? ensemble_drum4_positive_mod(Round((anchorMs
				- ensemble_live_beat_anchor_ms) / beatMs), 4) : 0
		result.Push({"meter":4, "downbeatPhase":provisionalPhase
			, "confidence":0.54, "score":0.54, "provisional":1})
		return result
	}
	meters := [3, 4, 6]
	For _, meter in meters
	{
		if(maxCycle - minCycle < meter * 2 - 1)
			continue
		best := ""
		phase := 0
		while(phase < meter)
		{
			error := 0.0
			slots := 0
			cycle := minCycle
			while(cycle <= maxCycle)
			{
				actual := cycles.HasKey(cycle) ? cycles[cycle] / peakStrength : 0.0
				role := ensemble_drum4_positive_mod(cycle - phase, meter)
				if(role = 0)
					expected := 1.0
				else if(meter = 4 && role = 2)
					expected := 0.58
				else if(meter = 6 && role = 3)
					expected := 0.76
				else
					expected := meter = 3 ? 0.34 : 0.27
				error += (actual - expected) * (actual - expected)
				slots += 1
				cycle += 1
			}
			mse := slots > 0 ? error / slots : 1.0
			confidence := Max(0.0, Min(0.97, 1.0 - mse * 1.80))
			candidate := {"meter":meter, "downbeatPhase":phase
				, "confidence":confidence, "score":confidence}
			if(!IsObject(best) || candidate.score > best.score)
				best := candidate
			phase += 1
		}
		if(IsObject(best))
			ensemble_live_insert_timing_candidate(result, best)
	}
	return result
}

ensemble_live_io_analyze(nowMs)
{
	global ensemble_io_analysis_last_ms, ensemble_pitch_buffer
	global ensemble_io_last_context, ensemble_onset_history
	global ensemble_live_beat_ms
	global ensemble_io_evidence_ema, ensemble_io_lower_ema
	global ensemble_io_melody_activity_ema, ensemble_io_last_context_ms
	global ensemble_io_focus_ok

	if(!ensemble_io_focus_ok)
		return
	if(nowMs - ensemble_io_analysis_last_ms < 80
	|| ensemble_pitch_buffer.Length() < 600)
		return
	ensemble_io_analysis_last_ms := nowMs
	energies := ensemble_live_extract_energies(600)
	if(!IsObject(energies) || energies.Length() != 21)
		return
	ensemble_live_apply_self_mask(energies, nowMs)
	evidence := Min(1.0, Max(0.0, energies.rms / 0.0030))
	ensemble_live_observe_energies(nowMs, energies, evidence)
	timbreMatch := ensemble_timbre_match(energies.timbreFeatures, nowMs)

	total := 0.0
	lower := 0.0
	peak := 0.0
	For index, value in energies
	{
		if(index + 0 < 1 || index + 0 > 21)
			continue
		total += value
		if(index <= 7)
			lower += value
		peak := Max(peak, value)
	}
	melodyNote := -1
	if(peak > 0)
	{
		index := 21
		while(index >= 1)
		{
			if(energies[index] >= peak * 0.30)
			{
				melodyNote := index - 1
				break
			}
			index -= 1
		}
	}
	; A reliable instrument profile corrects octave/harmonic errors.  Unfamiliar
	; audio keeps the original high-band heuristic above as a safe fallback.
	if(IsObject(timbreMatch) && timbreMatch.reliable
	&& timbreMatch.note >= 0 && timbreMatch.note <= 20)
		melodyNote := timbreMatch.note
	lowerRatio := total > 0 ? lower / total : 0.0
	recentOnsets := 0
	windowMs := ensemble_live_beat_ms > 0
		? Max(350.0, ensemble_live_beat_ms * 1.25) : 800.0
	For _, onset in ensemble_onset_history
	{
		if(nowMs - onset.time >= 0 && nowMs - onset.time <= windowMs)
			recentOnsets += 1
	}
	melodyActivity := Min(1.0, recentOnsets / 4.0)
	contextDelta := ensemble_io_last_context_ms > 0
		? Min(400.0, Max(20.0, nowMs - ensemble_io_last_context_ms)) : 80.0
	contextAlpha := 1.0 - Exp(-contextDelta / 420.0)
	if(ensemble_io_last_context_ms <= 0)
	{
		ensemble_io_evidence_ema := evidence
		ensemble_io_lower_ema := lowerRatio
		ensemble_io_melody_activity_ema := melodyActivity
	}
	else
	{
		ensemble_io_evidence_ema := ensemble_io_evidence_ema * (1.0 - contextAlpha)
			+ evidence * contextAlpha
		ensemble_io_lower_ema := ensemble_io_lower_ema * (1.0 - contextAlpha)
			+ lowerRatio * contextAlpha
		ensemble_io_melody_activity_ema := ensemble_io_melody_activity_ema
			* (1.0 - contextAlpha) + melodyActivity * contextAlpha
	}
	ensemble_io_last_context_ms := nowMs
	; Silence between source notes is a useful accompaniment gap, not a reason to
	; consume the only downbeat slot.  Sustained capture loss is handled by the
	; beat/harmony timeouts; collision features use smoothed values below.
	ensemble_io_last_context := {"suppress":0
		, "lowActivity":ensemble_io_lower_ema
		, "opponentBassActive":ensemble_io_lower_ema >= 0.62 ? 1 : 0
		, "melodyActivity":ensemble_io_melody_activity_ema
		, "melodyNote":melodyNote, "evidence":ensemble_io_evidence_ema
		, "timbreInstrument":IsObject(timbreMatch) ? timbreMatch.instrument : ""
		, "timbreScore":IsObject(timbreMatch) ? timbreMatch.score : 0.0
		, "timbreMargin":IsObject(timbreMatch) ? timbreMatch.margin : 0.0
		, "timbreReliable":IsObject(timbreMatch) ? timbreMatch.reliable : 0}
}

ensemble_live_extract_energies(sampleCount := 600)
{
	global ensemble_pitch_buffer, ensemble_pitch_window_fast
	global ensemble_pitch_window_mid, ensemble_pitch_window
	global ensemble_pitch_frequencies, ensemble_pitch_sample_rate

	bufferLength := ensemble_pitch_buffer.Length()
	if(bufferLength < sampleCount || ensemble_pitch_sample_rate < 4000)
		return ""
	startIndex := bufferLength - sampleCount + 1
	window := sampleCount <= 432 ? ensemble_pitch_window_fast
		: (sampleCount <= 600 ? ensemble_pitch_window_mid : ensemble_pitch_window)
	mean := 0.0
	Loop, % sampleCount
		mean += ensemble_pitch_buffer[startIndex + A_Index - 1]
	mean /= sampleCount
	rmsSum := 0.0
	Loop, % sampleCount
	{
		centered := ensemble_pitch_buffer[startIndex + A_Index - 1] - mean
		rmsSum += centered * centered
	}
	energies := Array()
	timbreFeatures := Array()
	For _, frequency in ensemble_pitch_frequencies
	{
		fundamental := ensemble_goertzel_power(frequency, startIndex
			, sampleCount, mean, window)
		harmonic := ensemble_goertzel_power(frequency * 2.0, startIndex
			, sampleCount, mean, window)
		timbreFeatures.Push(Sqrt(Max(0.0, fundamental)))
		timbreFeatures.Push(Sqrt(Max(0.0, harmonic)))
		energies.Push(Max(0.0, fundamental + harmonic * 0.20))
	}
	energies.rms := Sqrt(rmsSum / sampleCount)
	energies.timbreFeatures := timbreFeatures
	return energies
}

ensemble_live_apply_self_mask(ByRef energies, nowMs)
{
	global ensemble_io_self_mask_until
	expired := Array()
	For noteIndex, untilMs in ensemble_io_self_mask_until
	{
		if(nowMs > untilMs)
			expired.Push(noteIndex)
	}
	For _, noteIndex in expired
		ensemble_io_self_mask_until.Delete(noteIndex)

	Loop, 21
	{
		observedIndex := A_Index - 1
		factor := 1.0
		For ownIndex, untilMs in ensemble_io_self_mask_until
		{
			if(nowMs > untilMs)
				continue
			if(observedIndex = ownIndex)
				factor := Min(factor, 0.06)
			else if(Mod(observedIndex, 7) = Mod(ownIndex, 7))
				factor := Min(factor, 0.30)
		}
		energies[A_Index] *= factor
	}
}

ensemble_live_io_reset_observations()
{
	global ensemble_onset_history, ensemble_pitch_buffer
	global ensemble_io_analysis_last_ms, ensemble_io_last_context
	global ensemble_io_evidence_ema, ensemble_io_lower_ema
	global ensemble_io_melody_activity_ema, ensemble_io_last_context_ms

	ensemble_onset_history := Array()
	ensemble_pitch_buffer := Array()
	ensemble_io_analysis_last_ms := 0.0
	ensemble_io_last_context := {}
	ensemble_io_evidence_ema := 0.0
	ensemble_io_lower_ema := 0.0
	ensemble_io_melody_activity_ema := 0.0
	ensemble_io_last_context_ms := 0.0
}

ensemble_live_io_schedule(nowMs)
{
	global ensemble_game_hwnd, ensemble_io_focus_ok
	global ensemble_io_focus_lost_since_ms, ensemble_io_focus_reset_done
	global ensemble_io_pending_plans, ensemble_io_last_context
	global ensemble_io_drop_count, ensemble_io_emit_attempt_count
	global ensemble_io_emit_reject_count

	ensemble_live_io_release_due(nowMs)
	focused := WinActive("ahk_id " ensemble_game_hwnd) ? 1 : 0
	if(!focused)
	{
		if(ensemble_io_focus_lost_since_ms <= 0)
		{
			ensemble_io_focus_lost_since_ms := nowMs
			ensemble_io_clear_output(nowMs)
		}
		if(!ensemble_io_focus_reset_done
		&& nowMs - ensemble_io_focus_lost_since_ms >= 250.0)
		{
			ensemble_live_io_reset_observations()
			ensemble_live_start(nowMs)
			ensemble_io_focus_ok := 0
			ensemble_io_focus_reset_done := 1
			log_write("F4 Piano focus loss reset | grace 250ms")
		}
		ensemble_live_update_runtime_status(nowMs, "focus lost; silent")
		return
	}
	if(ensemble_io_focus_lost_since_ms > 0)
	{
		focusWasReset := ensemble_io_focus_reset_done ? 1 : 0
		ensemble_io_focus_lost_since_ms := 0.0
		ensemble_io_focus_reset_done := 0
		ensemble_io_focus_ok := 1
		ensemble_io_clear_output(nowMs)
		if(focusWasReset)
			ensemble_live_io_reset_observations()
	}
	snapshot := ensemble_live_tick(nowMs)
	if(!snapshot.safety.canEmit)
	{
		if(ensemble_io_pending_plans.Length() > 0)
			ensemble_io_pending_plans := Array()
		ensemble_live_io_release_all()
		ensemble_live_update_runtime_status(nowMs)
		return
	}

	context := IsObject(ensemble_io_last_context)
		? ensemble_live_copy_context(ensemble_io_last_context) : {}
	context.lookAheadMs := Min(55.0, Max(20.0, snapshot.beat.beatMs * 0.085))
	plan := ensemble_live_arrangement_plan(nowMs, context)
	if(IsObject(plan) && plan.emit)
	{
		if(plan.dueMs < nowMs - 35.0)
			ensemble_io_drop_count += 1
		else
			ensemble_io_pending_plans.Push(plan)
	}

	index := 1
	while(index <= ensemble_io_pending_plans.Length())
	{
		item := ensemble_io_pending_plans[index]
		leadMs := Min(24.0, Max(10.0, snapshot.beat.beatMs * 0.035))
		if(nowMs > item.dueMs + 35.0)
		{
			ensemble_io_drop_count += 1
			ensemble_io_pending_plans.RemoveAt(index)
			continue
		}
		if(nowMs >= item.dueMs - leadMs)
		{
			ensemble_io_emit_attempt_count += 1
			if(ensemble_live_io_emit(item, nowMs))
			{
				ensemble_live_ack_plan(item)
				ensemble_io_pending_plans.RemoveAt(index)
				continue
			}
			ensemble_io_emit_reject_count += 1
		}
		index += 1
	}
	ensemble_live_update_runtime_status(nowMs)
}

ensemble_live_copy_context(source)
{
	copy := {}
	if(IsObject(source))
	{
		For key, value in source
			copy[key] := value
	}
	return copy
}

ensemble_live_io_emit(plan, nowMs)
{
	global ensemble_io_release_queue, ensemble_io_keys_down
	global ensemble_io_self_mask_until, ensemble_io_self_onset_until_ms
	global ensemble_io_emit_count, ensemble_io_last_keydown_ms

	keys := Array()
	if(!IsObject(plan.noteIndices))
		return 0
	For _, noteIndex in plan.noteIndices
	{
		keyName := ensemble_piano_key_for_note(noteIndex)
		if(keyName != "" && !ensemble_array_contains(keys, keyName))
			keys.Push(keyName)
	}
	if(keys.Length() < 1 || keys.Length() > 2)
		return 0
	sendText := ""
	replaceMelody := plan.HasKey("replaceMelody") && plan.replaceMelody
	if(replaceMelody)
	{
		; Model following is one melodic voice. Hold the previous key until this
		; onset, then release it in the same SendEvent batch as the new keydown.
		; This preserves real long holds without accumulating overlapping keys.
		oldKeys := Array()
		For oldKey, _ in ensemble_io_keys_down
		{
			if(!ensemble_array_contains(keys, oldKey))
				oldKeys.Push(oldKey)
		}
		For _, oldKey in oldKeys
		{
			sendText .= "{" oldKey " up}"
			ensemble_live_io_cancel_release_key(oldKey)
			ensemble_io_keys_down.Delete(oldKey)
		}
	}
	For _, keyName in keys
	{
		if(ensemble_io_keys_down.HasKey(keyName))
		{
			; Repeated notes must create a real up/down edge.  Remove the old
			; release token so it cannot cut the newly retriggered note short.
			sendText .= "{" keyName " up}"
			ensemble_live_io_cancel_release_key(keyName)
			ensemble_io_keys_down.Delete(keyName)
		}
		sendText .= "{" keyName " down}"
	}
	; Keep the proven Event backend used by normal Domiso playback.  One combined
	; call still makes a two-note voicing effectively simultaneous while games
	; that reject injected SendInput events continue to receive it.
	SendEvent, % sendText
	followExact := plan.HasKey("followExact") && plan.followExact
	followScore := plan.HasKey("followScore") && plan.followScore
	melodyShadow := plan.HasKey("melodyShadow") && plan.melodyShadow
	durationMs := plan.HasKey("durationMs") ? plan.durationMs : 110
	releaseAt := melodyShadow
		? nowMs + Min(650.0, Max(70.0, durationMs))
		: (followExact
		? nowMs + Min(82.0, Max(48.0, durationMs))
		: (followScore ? nowMs + Min(600.0, Max(55.0, durationMs))
			: nowMs + Min(180.0, Max(80.0, durationMs))))
	For _, keyName in keys
	{
		ensemble_io_keys_down[keyName] := 1
		noteIndex := ensemble_piano_key_note_index(keyName)
		if(noteIndex >= 0)
			ensemble_io_self_mask_until[noteIndex] := melodyShadow
				? nowMs + 420.0 : ((followExact || followScore)
					? nowMs + 220.0 : releaseAt + 280.0)
	}
	; Register attempted output for acoustic verification. Sending a key does
	; not establish that the instrument UI was open or that sound was rendered.
	modelSequence := plan.HasKey("modelSequence") ? plan.modelSequence : -1
	For _, noteIndex in plan.noteIndices
		ensemble_model_note_sent(noteIndex, durationMs, modelSequence)
	ensemble_io_self_onset_until_ms := Max(ensemble_io_self_onset_until_ms
		, nowMs + ((followExact || followScore) ? 105.0 : 72.0))
	ensemble_io_release_queue.Push({"atMs":releaseAt, "keys":keys})
	ensemble_io_emit_count += 1
	ensemble_io_last_keydown_ms := nowMs
	return 1
}

ensemble_live_io_cancel_release_key(keyName)
{
	global ensemble_io_release_queue
	keptQueue := Array()
	For _, item in ensemble_io_release_queue
	{
		keptKeys := Array()
		For _, queuedKey in item.keys
		{
			if(queuedKey != keyName)
				keptKeys.Push(queuedKey)
		}
		if(keptKeys.Length() > 0)
		{
			item.keys := keptKeys
			keptQueue.Push(item)
		}
	}
	ensemble_io_release_queue := keptQueue
}

ensemble_live_io_release_due(nowMs)
{
	global ensemble_io_release_queue, ensemble_io_keys_down
	index := 1
	while(index <= ensemble_io_release_queue.Length())
	{
		item := ensemble_io_release_queue[index]
		if(nowMs < item.atMs)
		{
			index += 1
			continue
		}
		sendText := ""
		For _, keyName in item.keys
		{
			if(ensemble_io_keys_down.HasKey(keyName))
			{
				sendText .= "{" keyName " up}"
				ensemble_io_keys_down.Delete(keyName)
			}
		}
		if(sendText != "")
			SendEvent, % sendText
		ensemble_io_release_queue.RemoveAt(index)
	}
}

ensemble_live_io_release_all()
{
	global ensemble_io_release_queue, ensemble_io_keys_down
	sendText := ""
	For keyName, _ in ensemble_io_keys_down
		sendText .= "{" keyName " up}"
	if(sendText != "")
		SendEvent, % sendText
	ensemble_io_release_queue := Array()
	ensemble_io_keys_down := {}
}

ensemble_io_clear_output(nowMs := 0)
{
	global ensemble_io_pending_plans, ensemble_io_self_mask_until
	global ensemble_io_self_onset_until_ms
	ensemble_io_pending_plans := Array()
	ensemble_live_io_release_all()
	ensemble_io_self_mask_until := {}
	ensemble_io_self_onset_until_ms := 0.0
}

ensemble_live_update_runtime_status(nowMs, detail := "")
{
	global ensemble_last_status_ms, ensemble_io_emit_count
	global ensemble_io_drop_count
	global ensemble_io_emit_attempt_count, ensemble_io_emit_reject_count
	global ensemble_io_last_status_state, ensemble_io_last_diag_signature
	global ensemble_io_last_diag_log_ms
	global ensemble_io_last_packet_energy, ensemble_io_last_packet_peak
	global ensemble_io_evidence_ema
	global ensemble_io_last_packet_ms, ensemble_io_last_signal_ms, ensemble_io_last_audio_ms
	global ensemble_io_packet_count, ensemble_io_signal_packet_count
	global ensemble_io_silent_packet_count, ensemble_io_timestamp_error_count
	global ensemble_io_timestamp_clamp_count
	global ensemble_io_pending_plans, ensemble_io_last_context
	global ensemble_onset_history
	if(nowMs - ensemble_last_status_ms < 450)
		return
	ensemble_last_status_ms := nowMs
	snapshot := ensemble_live_snapshot(nowMs)
	stateText := snapshot.state
	StringUpper, stateText, stateText
	beatText := snapshot.beat.locked ? Round(snapshot.beat.bpm) " BPM" : "BPM ?"
	if(snapshot.meter.locked)
		meterText := snapshot.meter.value = 6 ? "6/8" : snapshot.meter.value "/4"
	else
		meterText := "meter ?"
	chordText := snapshot.harmony.chordReady ? snapshot.harmony.chord : "N"
	confidence := Round(Min(snapshot.beat.confidence
		, Min(snapshot.meter.confidence, snapshot.harmony.confidence)) * 100)
	if(snapshot.safety.canEmit && snapshot.state = "beat_locked")
		reason := "ready:melody fallback"
	else
		reason := snapshot.safety.canEmit ? "ready" : "silent:" snapshot.safety.blockReason
	lastPlanAction := IsObject(snapshot.lastPlan) && snapshot.lastPlan.HasKey("action")
		? snapshot.lastPlan.action : "none"
	lastPlanReason := IsObject(snapshot.lastPlan) && snapshot.lastPlan.HasKey("reason")
		? snapshot.lastPlan.reason : ""
	pendingCount := IsObject(ensemble_io_pending_plans)
		? ensemble_io_pending_plans.Length() : 0
	contextLower := ensemble_live_context_value(ensemble_io_last_context
		, "lowActivity", 0.0)
	contextMelody := ensemble_live_context_value(ensemble_io_last_context
		, "melodyNote", -1)
	contextTimbre := ensemble_live_context_value(ensemble_io_last_context
		, "timbreInstrument", "")
	contextTimbreScore := ensemble_live_context_value(ensemble_io_last_context
		, "timbreScore", 0.0)
	contextTimbreMargin := ensemble_live_context_value(ensemble_io_last_context
		, "timbreMargin", 0.0)
	if(snapshot.state = "listening" && snapshot.startMs > 0
	&& nowMs - snapshot.startMs > 5000)
	{
		if(!ensemble_io_last_packet_ms || nowMs - ensemble_io_last_packet_ms > 5000)
			reason := "NO AUDIO INPUT: no capture packets"
		else if(!ensemble_io_last_signal_ms || nowMs - ensemble_io_last_signal_ms > 5000)
			reason := "NO AUDIO INPUT: selected endpoint is silent"
		else if(!ensemble_io_last_audio_ms || nowMs - ensemble_io_last_audio_ms > 5000)
			reason := "AUDIO TOO QUIET for piano analysis"
	}
	if(detail != "")
		reason := detail
	statusText := "F4 Piano | " stateText " | " beatText " | " meterText
		. " | " chordText " | " confidence "% | " reason
		. " | sent " ensemble_io_emit_count " drop " ensemble_io_drop_count
		. " reject " ensemble_io_emit_reject_count " | F4 Stop"
	statubar_txt(statusText)
	diagnosticSignature := snapshot.state "|" snapshot.safety.blockReason
		. "|" reason "|" lastPlanAction "|" lastPlanReason
		. "|" ensemble_io_emit_count "|" ensemble_io_drop_count
		. "|" ensemble_io_emit_attempt_count "|" ensemble_io_emit_reject_count
	diagnosticChanged := diagnosticSignature != ensemble_io_last_diag_signature
	shouldLogDiagnostic := diagnosticChanged || nowMs - ensemble_io_last_diag_log_ms >= 5000
	if(shouldLogDiagnostic)
	{
		ensemble_io_last_diag_signature := diagnosticSignature
		ensemble_io_last_diag_log_ms := nowMs
		log_write(statusText " | energy " Round(ensemble_io_last_packet_energy, 6)
			. " peak " Round(ensemble_io_last_packet_peak, 6)
			. " evidence " Round(ensemble_io_evidence_ema, 3)
			. " onsets " ensemble_onset_history.Length()
			. " beatConf " Round(snapshot.beat.confidence, 3)
			. " beatPhase " Round(snapshot.beat.phaseErrorBeats, 3)
			. " beatWins " snapshot.beat.candidateWins
			. " beatObs " snapshot.beat.observations
			. " candidateBpm " (snapshot.beat.candidateBeatMs > 0
				? Round(60000.0 / snapshot.beat.candidateBeatMs) : 0)
			. " stateAge " Round(nowMs - snapshot.stateSinceMs) "ms"
			. " stableBars " Round(snapshot.safety.stableBars, 2)
			. " joinCue " snapshot.joinCuePending
			. " meterConf " Round(snapshot.meter.confidence, 3)
			. " chordConf " Round(snapshot.harmony.confidence, 3)
			. " chordMargin " Round(snapshot.harmony.margin, 3)
			. " packetAge " (ensemble_io_last_packet_ms
				? Round(nowMs - ensemble_io_last_packet_ms) : -1) "ms"
			. " signalAge " (ensemble_io_last_signal_ms
				? Round(nowMs - ensemble_io_last_signal_ms) : -1) "ms"
			. " lastAudioAge " (ensemble_io_last_audio_ms
				? Round(nowMs - ensemble_io_last_audio_ms) : -1) "ms"
			. " packets " ensemble_io_packet_count
			. " signalPackets " ensemble_io_signal_packet_count
			. " silentPackets " ensemble_io_silent_packet_count
			. " timestampErrors " ensemble_io_timestamp_error_count
			. " timestampClamps " ensemble_io_timestamp_clamp_count
			. " plan " lastPlanAction ":" lastPlanReason
			. " emitAttempts " ensemble_io_emit_attempt_count
			. " emitRejects " ensemble_io_emit_reject_count
			. " pending " pendingCount
			. " contextLow " Round(contextLower, 3)
			. " contextMelody " contextMelody
			. " timbre " (contextTimbre != "" ? contextTimbre : "fallback")
			. " timbreScore " Round(contextTimbreScore, 3)
			. " timbreMargin " Round(contextTimbreMargin, 3))
	}
	audioDiagnostic := InStr(reason, "NO AUDIO INPUT") || InStr(reason, "AUDIO TOO QUIET")
	if(snapshot.state != ensemble_io_last_status_state
	|| (diagnosticChanged && audioDiagnostic))
	{
		ensemble_io_last_status_state := snapshot.state
		if(InStr(reason, "no capture packets"))
			ttm("F4 没有收到声卡数据包：请重新启动 F4 或检查输出设备", 2600)
		else if(InStr(reason, "selected endpoint is silent"))
			ttm("F4 未采到琴声：检查原神输出设备，并保持21键乐器界面", 2600)
		else if(InStr(reason, "AUDIO TOO QUIET"))
			ttm("F4 已收到声音，但音量太低，无法可靠分析", 2400)
		else if(snapshot.state = "joining")
			ttm("F4 已加入 | " beatText " | " meterText " | " chordText, 1800)
		else if(snapshot.state = "beat_locked" && snapshot.safety.canEmit)
			ttm("F4 节拍已稳定：和声不确定时使用单音旋律应答", 2000)
		else if(snapshot.state = "recovering")
			ttm("F4 正在重新监听，暂时静音", 1800)
		else
			ttm("F4 " stateText " | " beatText " | " meterText, 1600)
	}
}

ensemble_piano_adapter_self_test()
{
	global ensemble_pitch_buffer, ensemble_pitch_sample_rate
	global ensemble_onset_history
	global ensemble_io_release_queue, ensemble_io_keys_down
	global ensemble_audio_rate, ensemble_io_last_packet_energy
	global ensemble_io_evidence_ema
	result := {"ok":1, "passed":0, "failed":0, "failures":Array()}
	ensemble_init()

	; Exercise the actual production Goertzel path with a polyphonic waveform.
	ensemble_pitch_sample_rate := 12000.0
	ensemble_pitch_buffer := Array()
	Loop, 600
	{
		t := (A_Index - 1) / ensemble_pitch_sample_rate
		sample := 0.24 * Sin(6.283185307179586 * 261.6256 * t)
			+ 0.22 * Sin(6.283185307179586 * 329.6276 * t)
			+ 0.20 * Sin(6.283185307179586 * 391.9954 * t)
		ensemble_pitch_buffer.Push(sample)
	}
	energies := ensemble_live_extract_energies(600)
	ranking := ensemble_live_score_chords(ensemble_live_chroma_from_21(energies, 1))
	ensemble_live_self_assert(result, ranking.best = "C"
		, "production polyphonic spectral path", "best=" ranking.best)
	fastEnergies := ensemble_live_extract_energies(432)
	fastRanking := ensemble_live_score_chords(ensemble_live_chroma_from_21(fastEnergies, 1))
	ensemble_live_self_assert(result, fastRanking.best = "C"
		, "fast Hamming spectral path", "best=" fastRanking.best)
	; WASAPI AUDCLNT_BUFFERFLAGS_SILENT must replace stale analysis samples.
	ensemble_audio_rate := 48000
	ensemble_io_last_packet_energy := 0.25
	ensemble_io_evidence_ema := 0.50
	ensemble_process_silent_audio_packet(2400, 0)
	silentEnergies := ensemble_live_extract_energies(600)
	ensemble_live_self_assert(result, IsObject(silentEnergies)
		&& silentEnergies.rms <= 0.0000001
		&& ensemble_io_last_packet_energy = 0
		&& ensemble_io_evidence_ema < 0.50
		, "silent WASAPI packet invalidates stale spectrum")
	validPacketStart := ensemble_capture_packet_start_ms(12345000, 0, 480, 48000, 2000.0)
	badTimestampStart := ensemble_capture_packet_start_ms(1000, 0x4, 480, 48000, 2000.0)
	futurePacketStart := ensemble_capture_packet_start_ms(22200000, 0, 480, 48000, 2000.0)
	ensemble_live_self_assert(result, Abs(validPacketStart - 1234.5) < 0.001
		, "valid WASAPI QPC packet timestamp")
	ensemble_live_self_assert(result, Abs(badTimestampStart - 1990.0) < 0.001
		, "WASAPI timestamp-error QPC fallback")
	ensemble_live_self_assert(result, Abs(futurePacketStart - 1990.0) < 0.001
		, "future WASAPI QPC timestamp clamp")
	ensemble_live_self_assert(result
		, ensemble_audio_signal_present(0.0014512, 0.0019)
		&& !ensemble_audio_signal_present(0.0, 0.0)
		, "quiet non-silent audio presence is not no-input")

	For _, meter in [3, 4, 6]
	{
		ensemble_onset_history := Array()
		pulseMs := meter = 6 ? 250.0 : 500.0
		Loop, % meter * 6
		{
			role := Mod(A_Index - 1, meter)
			if(role = 0)
				strength := 4.0
			else if((meter = 4 && role = 2) || (meter = 6 && role = 3))
				strength := 2.4
			else
				strength := 1.1
			ensemble_onset_history.Push({"time":1000.0
				+ (A_Index - 1) * pulseMs, "strength":strength})
		}
		beats := ensemble_live_tempo_candidates(ensemble_onset_history[ensemble_onset_history.Length()].time)
		beatOk := IsObject(beats) && beats.Length() > 0
			&& Abs(beats[1].beatMs - pulseMs) <= pulseMs * 0.04
		ensemble_live_self_assert(result, beatOk
			, meter " timing candidate", beatOk ? "" : "wrong pulse")
		if(beatOk)
		{
			meters := ensemble_live_meter_candidates(beats[1])
			meterOk := IsObject(meters) && meters.Length() > 0
				&& meters[1].meter = meter && meters[1].confidence >= 0.65
			ensemble_live_self_assert(result, meterOk
				, meter " meter/downbeat", meterOk ? "" : "wrong meter")
		}
	}
	; Equal-strength Genshin notes contain no velocity accent.  They still need a
	; stable provisional pulse instead of remaining permanently meter-unlocked.
	ensemble_onset_history := Array()
	Loop, 24
		ensemble_onset_history.Push({"time":20000.0
			+ (A_Index - 1) * 500.0, "strength":1.0})
	equalBeats := ensemble_live_tempo_candidates(31500.0)
	equalMeterOk := 0
	if(IsObject(equalBeats) && equalBeats.Length() > 0)
	{
		equalMeters := ensemble_live_meter_candidates(equalBeats[1])
		equalMeterOk := IsObject(equalMeters) && equalMeters.Length() > 0
			&& equalMeters[1].meter = 4 && equalMeters[1].confidence >= 0.50
	}
	ensemble_live_self_assert(result, equalMeterOk
		, "equal-strength provisional 4/4 meter")
	firstClock := ensemble_clock_now_ms()
	secondClock := ensemble_clock_now_ms()
	ensemble_live_self_assert(result, secondClock >= firstClock
		, "monotonic QPC adapter clock")
	ensemble_io_release_queue := [{"atMs":100.0, "keys":["q", "w"]}
		, {"atMs":200.0, "keys":["q"]}]
	ensemble_io_keys_down := {"q":1, "w":1}
	ensemble_live_io_cancel_release_key("q")
	retriggerQueueOk := ensemble_io_release_queue.Length() = 1
		&& ensemble_io_release_queue[1].keys.Length() = 1
		&& ensemble_io_release_queue[1].keys[1] = "w"
	ensemble_live_self_assert(result, retriggerQueueOk
		, "same-key retrigger cancels stale releases")
	result.summary := result.ok ? "PASS " result.passed : "FAIL " result.failed
	return result
}

ensemble_record_pitch_event(onsetMs, pitchClass, confidence, strength
	, noteIndex := -1, isAttack := 1)
{
	global ensemble_pitch_events, ensemble_piano_last_pitch, ensemble_piano_last_note
	global ensemble_last_pitch_event_ms
	global ensemble_own_pitch_classes, ensemble_own_notes, ensemble_own_pitch_until_ms
	if(onsetMs <= ensemble_own_pitch_until_ms)
	{
		if(noteIndex >= 0 && ensemble_array_contains(ensemble_own_notes, noteIndex))
			return 0
		if(noteIndex < 0
		&& ensemble_array_contains(ensemble_own_pitch_classes, pitchClass))
			return 0
	}
	if(ensemble_pitch_events.Length() > 0)
	{
		lastEvent := ensemble_pitch_events[ensemble_pitch_events.Length()]
		gapMs := onsetMs - lastEvent.time
		if(lastEvent.HasKey("note") && noteIndex >= 0)
			sameNote := noteIndex = lastEvent.note
		else
			sameNote := pitchClass = lastEvent.pc
		if(gapMs < (isAttack ? 65 : 90)
		|| (!isAttack && sameNote && gapMs < 400))
			return 0
		lastEvent.duration := Min(2200.0, Max(70.0, gapMs + 0.0))
	}
	ensemble_pitch_events.Push({"time":onsetMs + 0.0, "pc":pitchClass
		, "note":noteIndex, "confidence":Min(3.0, confidence + 0.0)
		, "strength":Min(4.0, strength + 0.0), "duration":0.0
		, "attack":isAttack ? 1 : 0})
	ensemble_piano_last_pitch := pitchClass
	if(noteIndex >= 0)
		ensemble_piano_last_note := noteIndex
	ensemble_last_pitch_event_ms := onsetMs
	while(ensemble_pitch_events.Length() > 0
	&& onsetMs - ensemble_pitch_events[1].time > 8000)
		ensemble_pitch_events.RemoveAt(1)
	return 1
}

ensemble_opportunistic_pitch_scan(nowMs, strength)
{
	global ensemble_pitch_buffer, ensemble_last_pitch_scan_ms
	global ensemble_piano_last_pitch, ensemble_piano_last_note
	global ensemble_piano_pending_at_ms
	global ensemble_piano_scan_candidate, ensemble_piano_scan_candidate_count
	global ensemble_pitch_classes
	; A detected attack owns the next pitch decision. Letting the background scan
	; run first can label the new onset with the previous sustained note.
	if(ensemble_piano_pending_at_ms)
		return
	if(nowMs - ensemble_last_pitch_scan_ms < 55
	|| ensemble_pitch_buffer.Length() < 432)
		return
	ensemble_last_pitch_scan_ms := nowMs
	confidence := 0.0
	noteIndex := ensemble_detect_pitch_note(confidence, 0)
	if(noteIndex < 0 || confidence < 1.06)
	{
		ensemble_piano_scan_candidate := -1
		ensemble_piano_scan_candidate_count := 0
		return
	}
	if(noteIndex = ensemble_piano_scan_candidate)
		ensemble_piano_scan_candidate_count += 1
	else
	{
		ensemble_piano_scan_candidate := noteIndex
		ensemble_piano_scan_candidate_count := 1
	}
	if(confidence < 1.34
	&& (ensemble_piano_scan_candidate_count < 2 || confidence < 1.12))
		return

	pitchClass := ensemble_pitch_classes[noteIndex + 1]
	previousNote := ensemble_piano_last_note
	if(ensemble_record_pitch_event(nowMs, pitchClass, confidence
	, Max(1.15, strength), noteIndex, 0))
	{
		if(previousNote != noteIndex)
		{
			ensemble_score_follow_observe(nowMs, noteIndex
				, confidence, Max(1.15, strength), 0)
			ensemble_phrase_note_observed(nowMs, pitchClass)
		}
		ensemble_update_runtime_status(nowMs, "heard "
			. ensemble_note_name(noteIndex))
	}
}

ensemble_phrase_onset_observed(nowMs)
{
	global ensemble_phrase_onsets, ensemble_phrase_start_ms, ensemble_phrase_last_source_ms
	global ensemble_phrase_responded_source_ms, ensemble_phrase_response_queue
	global ensemble_own_pitch_classes, ensemble_own_notes, ensemble_own_pitch_until_ms

	previousSourceMs := ensemble_phrase_last_source_ms
	ensemble_phrase_response_queue := Array()
	; An onset that survives the short output guard is treated as the other player
	; resuming, so stale pitch-specific self filters must not hide the new phrase.
	ensemble_own_pitch_classes := Array()
	ensemble_own_notes := Array()
	ensemble_own_pitch_until_ms := 0
	if(!ensemble_phrase_start_ms
	|| ensemble_phrase_responded_source_ms = previousSourceMs
	|| (previousSourceMs && nowMs - previousSourceMs > 1800))
	{
		ensemble_phrase_start_ms := nowMs
		ensemble_phrase_onsets := Array()
	}
	ensemble_phrase_last_source_ms := nowMs
	ensemble_phrase_onsets.Push(nowMs + 0.0)
	while(ensemble_phrase_onsets.Length() > 16)
		ensemble_phrase_onsets.RemoveAt(1)
}

ensemble_phrase_note_observed(onsetMs, pitchClass)
{
	global ensemble_phrase_start_ms, ensemble_phrase_last_source_ms
	; A pitch change found without a strong energy attack is still musical activity.
	if(!ensemble_phrase_last_source_ms
	|| onsetMs - ensemble_phrase_last_source_ms > 80)
		ensemble_phrase_onset_observed(onsetMs)
	else
	{
		if(!ensemble_phrase_start_ms)
			ensemble_phrase_start_ms := onsetMs
		ensemble_phrase_last_source_ms := Max(ensemble_phrase_last_source_ms, onsetMs)
	}
}

ensemble_phrase_silence_threshold()
{
	global ensemble_phrase_onsets, ensemble_phrase_start_ms
	gaps := Array()
	index := 2
	while(index <= ensemble_phrase_onsets.Length())
	{
		if(ensemble_phrase_onsets[index - 1] >= ensemble_phrase_start_ms)
		{
			gapMs := ensemble_phrase_onsets[index] - ensemble_phrase_onsets[index - 1]
			if(gapMs >= 140 && gapMs <= 1800)
				gaps.Push(gapMs + 0.0)
		}
		index += 1
	}
	if(gaps.Length() < 1)
		return 650.0
	ensemble_numeric_sort(gaps)
	medianGap := gaps[Ceil(gaps.Length() / 2.0)]
	return Max(380.0, Min(1800.0, medianGap * 1.45))
}

ensemble_infer_phrase_chord(startMs, endMs, ByRef margin, ByRef eventCount, ByRef lastPitch)
{
	global ensemble_pitch_events, ensemble_piano_current_chord
	margin := 0.0
	eventCount := 0
	lastPitch := -1
	counts := Array()
	Loop, 12
		counts.Push(0)
	For _, event in ensemble_pitch_events
	{
		if(event.time < startMs || event.time > endMs)
			continue
		counts[event.pc + 1] += 1
		eventCount += 1
		lastPitch := event.pc
	}
	if(eventCount < 2)
		return ""

	bestName := ""
	bestScore := -999.0
	secondScore := -999.0
	candidates := ensemble_chord_candidates()
	For _, candidate in candidates
	{
		score := 0.0
		Loop, 12
		{
			count := counts[A_Index]
			if(count < 1)
				continue
			pitchClass := A_Index - 1
			weight := Min(2.2, 0.75 + count * 0.55)
			if(ensemble_array_contains(candidate.pcs, pitchClass))
				score += weight
			else
				score -= weight * 0.20
		}
		if(ensemble_array_contains(candidate.pcs, lastPitch))
			score += 0.45
		if(candidate.pcs[1] = lastPitch)
			score += 0.35
		if(candidate.name = ensemble_piano_current_chord)
			score += 0.14
		if(score > bestScore)
		{
			secondScore := bestScore
			bestScore := score
			bestName := candidate.name
		}
		else if(score > secondScore)
			secondScore := score
	}
	margin := bestScore - secondScore
	if(bestScore < 0.75 || margin < 0.10)
		return ""
	return bestName
}

ensemble_process_phrase_response(nowMs)
{
	global ensemble_active, ensemble_mode, ensemble_game_hwnd
	global ensemble_phrase_start_ms, ensemble_phrase_last_source_ms
	global ensemble_phrase_responded_source_ms, ensemble_phrase_response_queue
	global ensemble_phrase_response_chord, ensemble_piano_current_chord
	global ensemble_ignore_until_ms, ensemble_pitch_collect_after_ms, ensemble_pitch_buffer
	global ensemble_beat_locked, ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_piano_last_harmony_ms, ensemble_piano_downbeat_ms
	global ensemble_harmony_due_ms, ensemble_harmony_role

	if(ensemble_score_follow_disable_phrase_response())
	{
		ensemble_phrase_response_queue := Array()
		return
	}

	if(ensemble_phrase_response_queue.Length() > 0)
	{
		item := ensemble_phrase_response_queue[1]
		if(nowMs < item.due)
			return
		ensemble_phrase_response_queue.RemoveAt(1)
		if(!ensemble_active || ensemble_mode != "piano"
		|| !WinActive("ahk_id " ensemble_game_hwnd))
		{
			ensemble_phrase_response_queue := Array()
			return
		}
		ensemble_mark_own_piano_keys([item.key], nowMs, 240)
		game_note_send(item.key, "tap")
		ensemble_ignore_until_ms := Max(ensemble_ignore_until_ms, nowMs + 90)
		ensemble_pitch_collect_after_ms := Max(ensemble_pitch_collect_after_ms, nowMs + 95)
		ensemble_pitch_buffer := Array()
		ensemble_update_runtime_status(nowMs, "reply " ensemble_phrase_response_chord)
		return
	}

	if(!ensemble_phrase_last_source_ms
	|| ensemble_phrase_responded_source_ms = ensemble_phrase_last_source_ms)
		return
	silenceMs := ensemble_phrase_silence_threshold()
	if(nowMs - ensemble_phrase_last_source_ms < silenceMs)
		return
	; A stable beat grid already leaves deliberate gaps around the melody. Do not
	; stack a three-note phrase reply immediately after the grid accompaniment.
	; Phrase replies remain available before lock or after a genuinely long rest.
	if(ensemble_beat_locked && ensemble_piano_last_harmony_ms
	&& nowMs - ensemble_piano_last_harmony_ms
		< Max(700.0, ensemble_beat_ms * 1.75))
	{
		ensemble_phrase_responded_source_ms := ensemble_phrase_last_source_ms
		return
	}

	margin := 0.0
	eventCount := 0
	lastPitch := -1
	chordName := ensemble_infer_phrase_chord(ensemble_phrase_start_ms
		, ensemble_phrase_last_source_ms + 100, margin, eventCount, lastPitch)
	if(chordName = "")
		chordName := ensemble_preferred_chord_for_pitch(lastPitch)
	ensemble_phrase_responded_source_ms := ensemble_phrase_last_source_ms
	if(chordName = "" || eventCount < 2)
	{
		ensemble_update_runtime_status(nowMs, "phrase unclear; no reply")
		return
	}

	keys := ensemble_piano_chord_keys(chordName, 1)
	if(!IsObject(keys) || keys.Length() < 6)
		return
	targetSpacingMs := silenceMs / 1.45
	if(ensemble_beat_ms > 0)
	{
		quarterBeatMs := ensemble_beat_ms / 4.0
		halfBeatMs := ensemble_beat_ms / 2.0
		spacingMs := Abs(targetSpacingMs - quarterBeatMs)
			<= Abs(targetSpacingMs - halfBeatMs)
			? quarterBeatMs : halfBeatMs
	}
	else
		spacingMs := targetSpacingMs
	spacingMs := Max(100.0, Min(280.0, spacingMs))
	replyStartMs := nowMs + 15
	if(ensemble_beat_locked && ensemble_beat_ms > 0)
	{
		gridAnchorMs := ensemble_piano_downbeat_ms
			? ensemble_piano_downbeat_ms : ensemble_beat_anchor_ms
		if(gridAnchorMs)
		{
			cycles := Floor((nowMs + 25 - gridAnchorMs) / ensemble_beat_ms) + 1
			replyStartMs := gridAnchorMs + cycles * ensemble_beat_ms - 18
		}
	}
	contour := ensemble_piano_phrase_contour(ensemble_phrase_start_ms
		, ensemble_phrase_last_source_ms + 100)
	if(contour > 0)
		replyKeys := [keys[6], keys[5], keys[4]]
	else if(contour < 0)
		replyKeys := [keys[4], keys[5], keys[6]]
	else
		replyKeys := [keys[5], keys[4], keys[6]]
	ensemble_phrase_response_queue := Array()
	ensemble_harmony_due_ms := 0.0
	ensemble_harmony_role := -1
	ensemble_phrase_response_queue.Push({"due":replyStartMs, "key":replyKeys[1]})
	ensemble_phrase_response_queue.Push({"due":replyStartMs + spacingMs
		, "key":replyKeys[2]})
	ensemble_phrase_response_queue.Push({"due":replyStartMs + spacingMs * 2
		, "key":replyKeys[3]})
	ensemble_phrase_response_chord := chordName
	ensemble_piano_current_chord := chordName
	ensemble_update_runtime_status(nowMs, "phrase " chordName " ready")
}

ensemble_piano_phrase_contour(startMs, endMs)
{
	global ensemble_pitch_events
	notes := Array()
	For _, event in ensemble_pitch_events
	{
		if(event.time < startMs || event.time > endMs
		|| !event.HasKey("note") || event.note < 0)
			continue
		notes.Push(event.note)
		while(notes.Length() > 4)
			notes.RemoveAt(1)
	}
	if(notes.Length() < 2)
		return 0
	delta := notes[notes.Length()] - notes[1]
	if(delta >= 2)
		return 1
	if(delta <= -2)
		return -1
	return 0
}

ensemble_piano_score_meter(meter, nowMs, ByRef bestPhase)
{
	global ensemble_onset_history, ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_phrase_start_ms

	bestPhase := 0
	if(meter < 3 || ensemble_beat_ms <= 0 || !ensemble_beat_anchor_ms)
		return -1.0
	events := Array()
	minCycle := 2147483647
	maxCycle := -2147483647
	totalEnergy := 0.0
	For _, onset in ensemble_onset_history
	{
		cycleFloat := (onset.time - ensemble_beat_anchor_ms) / ensemble_beat_ms
		cycle := Round(cycleFloat)
		phaseError := Abs(cycleFloat - cycle)
		if(phaseError > 0.30)
			continue
		recency := Max(0.68, 1.0 - Max(0.0, nowMs - onset.time) / 18000.0)
		energy := Max(0.55, onset.strength) * recency
			* (1.0 - phaseError / 0.42)
		if(ensemble_phrase_start_ms
		&& Abs(onset.time - ensemble_phrase_start_ms) <= 90)
			energy *= 1.18
		events.Push({"cycle":cycle, "energy":energy})
		totalEnergy += energy
		minCycle := Min(minCycle, cycle)
		maxCycle := Max(maxCycle, cycle)
	}
	; Two possible downbeats are the minimum honest evidence for a bar length.
	if(events.Length() < 5 || maxCycle - minCycle < meter)
		return -1.0

	totalSlots := maxCycle - minCycle + 1
	bestScore := -1.0
	Loop, % meter
	{
		phase := A_Index - 1
		downEnergy := 0.0
		downHits := 0
		For _, event in events
		{
			if(ensemble_drum4_positive_mod(event.cycle, meter) = phase)
			{
				downEnergy += event.energy
				downHits += 1
			}
		}
		expectedDown := 0
		cycle := minCycle
		while(cycle <= maxCycle)
		{
			if(ensemble_drum4_positive_mod(cycle, meter) = phase)
				expectedDown += 1
			cycle += 1
		}
		if(expectedDown < 2 || downHits < 2)
			continue
		otherSlots := Max(1, totalSlots - expectedDown)
		downAverage := downEnergy / expectedDown
		otherAverage := Max(0.0, totalEnergy - downEnergy) / otherSlots
		contrast := (downAverage - otherAverage * 0.76)
			/ (downAverage + otherAverage + 0.001)
		coverage := Min(1.0, downHits / Min(3.0, expectedDown + 0.0))
		score := contrast * coverage
		; In compound meter the secondary pulse at position 3 also carries energy.
		; A slight compensation keeps 6/8 from collapsing into two 3/4 bars.
		if(meter = 6)
			score *= 1.02
		if(score > bestScore)
		{
			bestScore := score
			bestPhase := phase
		}
	}
	return bestScore
}

ensemble_piano_update_meter(nowMs)
{
	global ensemble_mode, ensemble_start_ms, ensemble_onset_history
	global ensemble_beat_locked, ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_beat_confidence, ensemble_next_grid_beat_ms
	global ensemble_harmony_due_ms, ensemble_harmony_role
	global ensemble_piano_meter, ensemble_piano_meter_confidence
	global ensemble_piano_meter_candidate, ensemble_piano_meter_candidate_phase
	global ensemble_piano_meter_candidate_count, ensemble_piano_downbeat_phase
	global ensemble_piano_downbeat_ms

	if(ensemble_mode != "piano" || !ensemble_beat_locked
	|| ensemble_beat_ms <= 0 || !ensemble_beat_anchor_ms)
		return 0
	if(nowMs - ensemble_start_ms < 2400 || ensemble_onset_history.Length() < 5
	|| ensemble_beat_confidence < 0.28)
		return 0

	bestMeter := 0
	bestPhase := 0
	bestScore := -1.0
	secondScore := -1.0
	meters := [3, 4, 6]
	For _, meter in meters
	{
		phase := 0
		score := ensemble_piano_score_meter(meter, nowMs, phase)
		if(score > bestScore)
		{
			secondScore := bestScore
			bestScore := score
			bestMeter := meter
			bestPhase := phase
		}
		else if(score > secondScore)
			secondScore := score
	}
	if(bestMeter = 0 || bestScore < 0.12)
		return 0
	if(secondScore < 0)
		secondScore := 0.0
	confidence := Min(0.95, bestScore * 0.72
		+ Max(0.0, bestScore - secondScore) * 0.58)

	if(bestMeter = ensemble_piano_meter_candidate
	&& bestPhase = ensemble_piano_meter_candidate_phase)
		ensemble_piano_meter_candidate_count += 1
	else
	{
		ensemble_piano_meter_candidate := bestMeter
		ensemble_piano_meter_candidate_phase := bestPhase
		ensemble_piano_meter_candidate_count := 1
	}
	stableNeeded := bestMeter = 6 ? 3 : 2
	if(ensemble_piano_meter_candidate_count < stableNeeded || confidence < 0.15)
		return 0

	changed := ensemble_piano_meter != bestMeter
		|| ensemble_piano_downbeat_phase != bestPhase
	if(ensemble_piano_meter && changed
	&& (ensemble_piano_meter_candidate_count < stableNeeded + 1
	|| confidence < Max(0.20, ensemble_piano_meter_confidence + 0.02)))
		return 0

	ensemble_piano_meter := bestMeter
	ensemble_piano_downbeat_phase := bestPhase
	ensemble_piano_downbeat_ms := ensemble_beat_anchor_ms
		+ bestPhase * ensemble_beat_ms
	if(changed)
	{
		ensemble_piano_meter_confidence := confidence
		ensemble_next_grid_beat_ms := 0.0
		ensemble_harmony_due_ms := 0.0
		ensemble_harmony_role := -1
		ensemble_update_runtime_status(nowMs, "meter "
			. (bestMeter = 6 ? "6/8" : bestMeter "/4"))
	}
	else
		ensemble_piano_meter_confidence := ensemble_piano_meter_confidence * 0.74
			+ confidence * 0.26
	return 1
}

ensemble_piano_secondary_role(meter)
{
	if(meter = 4)
		return 2
	if(meter = 6)
		return 3
	if(meter = 3)
		return 2
	return -1
}

ensemble_piano_grid_tick(nowMs)
{
	global ensemble_start_ms, ensemble_pitch_events
	global ensemble_beat_locked, ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_next_grid_beat_ms, ensemble_grid_beat_index
	global ensemble_harmony_due_ms, ensemble_harmony_role, ensemble_piano_bar_index
	global ensemble_piano_meter, ensemble_piano_meter_confidence
	global ensemble_piano_downbeat_ms
	global ensemble_phrase_response_queue

	ensemble_piano_force_lock(nowMs)
	if(!ensemble_beat_locked || ensemble_beat_ms <= 0)
		return
	if(nowMs - ensemble_start_ms < 2200 || ensemble_pitch_events.Length() < 2)
		return
	if(ensemble_piano_meter < 3 || ensemble_piano_meter_confidence < 0.15
	|| !ensemble_piano_downbeat_ms)
		return
	if(ensemble_phrase_response_queue.Length() > 0)
		return
	; Once a loaded score is locked, schedule from its predicted next beat. The
	; original live grid remains untouched and resumes automatically on fallback.
	if(ensemble_score_follow_grid_tick(nowMs))
		return

	if(ensemble_next_grid_beat_ms <= 0)
	{
		cycles := Floor((nowMs - ensemble_piano_downbeat_ms) / ensemble_beat_ms) + 1
		ensemble_next_grid_beat_ms := ensemble_piano_downbeat_ms
			+ cycles * ensemble_beat_ms
		ensemble_grid_beat_index := cycles
	}

	; Do not replay missed beats after a pause or a long scheduler stall.
	if(nowMs - ensemble_next_grid_beat_ms > ensemble_beat_ms * 1.2)
	{
		cycles := Floor((nowMs - ensemble_piano_downbeat_ms) / ensemble_beat_ms) + 1
		ensemble_next_grid_beat_ms := ensemble_piano_downbeat_ms
			+ cycles * ensemble_beat_ms
		ensemble_grid_beat_index := cycles
		return
	}

	lookAheadMs := Max(65.0, Min(105.0, ensemble_beat_ms * 0.18))
	outputLeadMs := 18.0
	secondaryRole := ensemble_piano_secondary_role(ensemble_piano_meter)
	Loop, 3
	{
		if(nowMs < ensemble_next_grid_beat_ms - lookAheadMs)
			break
		role := ensemble_drum4_positive_mod(ensemble_grid_beat_index
			, ensemble_piano_meter)
		if(role = 0)
			ensemble_piano_bar_index += 1
		if((role = 0 || role = secondaryRole) && !ensemble_harmony_due_ms)
		{
			; Decide shortly before the next strong pulse. Clear melody notes can
			; be recognized in the current beat, while the key is sent slightly
			; early to compensate for game input/audio latency.
			ensemble_harmony_due_ms := Max(nowMs + 1
				, ensemble_next_grid_beat_ms - outputLeadMs)
			ensemble_harmony_role := role
		}
		ensemble_grid_beat_index += 1
		ensemble_next_grid_beat_ms += ensemble_beat_ms
	}
}

ensemble_piano_force_lock(nowMs)
{
	global ensemble_start_ms, ensemble_pitch_events
	global ensemble_onset_history
	global ensemble_beat_locked, ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_beat_confidence, ensemble_next_grid_beat_ms

	if(ensemble_beat_locked || nowMs - ensemble_start_ms < 3000
	|| ensemble_pitch_events.Length() < 2)
		return

	candidates := Array()
	; Prefer actual attacks. Continuous pitch scans deliberately do not count as
	; rhythm, because repeated samples of one held note create a fake tempo.
	index := 2
	while(index <= ensemble_onset_history.Length())
	{
		gapMs := ensemble_onset_history[index].time - ensemble_onset_history[index - 1].time
		if(gapMs >= 180 && gapMs <= 1800)
		{
			candidate := gapMs + 0.0
			while(candidate < 400)
				candidate *= 2
			while(candidate > 800)
				candidate /= 2
			if(candidate >= 360 && candidate <= 860)
				candidates.Push(candidate)
		}
		index += 1
	}
	; If attacks are weak, fall back only to actual pitch changes, not repeated
	; scans of the same sustained note.
	if(candidates.Length() < 2 && ensemble_pitch_events.Length() > 1)
	{
		lastPitch := ensemble_pitch_events[1].pc
		lastNote := ensemble_pitch_events[1].HasKey("note")
			? ensemble_pitch_events[1].note : -1
		lastChangeMs := ensemble_pitch_events[1].time
		index := 2
		while(index <= ensemble_pitch_events.Length())
		{
			event := ensemble_pitch_events[index]
			noteChanged := event.HasKey("note") && event.note >= 0
				&& lastNote >= 0 ? event.note != lastNote : event.pc != lastPitch
			if(noteChanged)
			{
				gapMs := event.time - lastChangeMs
				if(gapMs >= 180 && gapMs <= 1800)
				{
					candidate := gapMs + 0.0
					while(candidate < 400)
						candidate *= 2
					while(candidate > 800)
						candidate /= 2
					if(candidate >= 360 && candidate <= 860)
						candidates.Push(candidate)
				}
				lastPitch := event.pc
				lastNote := event.HasKey("note") ? event.note : -1
				lastChangeMs := event.time
			}
			index += 1
		}
	}
	if(candidates.Length() > 0)
	{
		ensemble_numeric_sort(candidates)
		ensemble_beat_ms := candidates[Ceil(candidates.Length() / 2.0)]
	}
	else
	{
		; With no rhythmic evidence there is no honest way to know the beat. Wait a
		; little longer before using a neutral 100 BPM safety pulse.
		if(nowMs - ensemble_start_ms < 5000)
			return
		ensemble_beat_ms := 600.0
	}
	if(ensemble_onset_history.Length() > 0)
		ensemble_beat_anchor_ms := ensemble_onset_history[ensemble_onset_history.Length()].time
	else
		ensemble_beat_anchor_ms := ensemble_pitch_events[ensemble_pitch_events.Length()].time
	ensemble_beat_confidence := Max(ensemble_beat_confidence, 0.30)
	ensemble_beat_locked := 1
	ensemble_next_grid_beat_ms := 0.0
	ensemble_update_runtime_status(nowMs, "safe beat fallback")
}

ensemble_emit_piano_harmony(nowMs, role)
{
	global ensemble_game_hwnd, ensemble_piano_current_chord
	global ensemble_piano_candidate_chord, ensemble_piano_candidate_bars
	global ensemble_piano_bar_index, ensemble_pitch_buffer, ensemble_pitch_collect_after_ms
	global ensemble_ignore_until_ms
	global ensemble_pitch_events, ensemble_beat_ms
	global ensemble_piano_last_note, ensemble_piano_last_harmony_ms
	global ensemble_piano_meter, ensemble_piano_last_support_note
	global ensemble_phrase_response_queue

	if(!WinActive("ahk_id " ensemble_game_hwnd))
		return
	if(ensemble_phrase_response_queue.Length() > 0)
		return
	if(ensemble_score_follow_suppress_output(nowMs))
		return
	if(ensemble_pitch_events.Length() < 1)
		return
	if(role = 100)
	{
		ensemble_emit_score_guided_harmony(nowMs)
		return
	}
	secondaryRole := ensemble_piano_secondary_role(ensemble_piano_meter)
	if(role != 0 && role != secondaryRole)
		return

	; Both structural points evaluate harmony. A candidate heard at the middle
	; pulse can therefore be confirmed on the next downbeat instead of two bars late.
	margin := 0.0
	liveChord := ensemble_piano_choose_chord(nowMs, role, margin)
	guideConfidence := 0.0
	predictedMelody := -1
	followText := ""
	chordName := ensemble_score_follow_choose_chord(nowMs, liveChord, margin
		, guideConfidence, predictedMelody, followText)
	if(chordName = "")
		return
	if(guideConfidence > 0)
	{
		ensemble_piano_current_chord := chordName
		margin := Max(margin, guideConfidence * 0.62)
	}
	lastEvent := ensemble_pitch_events[ensemble_pitch_events.Length()]
	melodyAgeMs := nowMs - lastEvent.time
	if(melodyAgeMs < 0)
		return
	effectiveMelodyNote := predictedMelody >= 0
		? predictedMelody : lastEvent.note
	activityRate := ensemble_piano_recent_activity_rate(nowMs)

	if(role = 0)
	{
		maxMelodyAgeMs := ensemble_beat_ms > 0
			? Min(1200.0, Max(430.0, ensemble_beat_ms * 1.20)) : 720.0
		if(melodyAgeMs > maxMelodyAgeMs)
			return
		keys := ensemble_piano_choose_bass_keys(chordName, effectiveMelodyNote
			, activityRate, margin)
		if(!IsObject(keys) || keys.Length() < 1)
			return
		if(ensemble_score_follow_is_degraded() && keys.Length() > 1)
			keys := [keys[1]]
		textureName := chordName (keys.Length() > 1 ? " open fifth" : " bass")
	}
	else
	{
		if(ensemble_score_follow_is_degraded())
			return
		; A support voice is allowed to react only to a genuinely recent melody
		; note. Busy passages retain the bass pulse and leave the melody unobstructed.
		maxSupportAgeMs := ensemble_beat_ms > 0
			? Min(460.0, Max(220.0, ensemble_beat_ms * 0.62)) : 340.0
		if(melodyAgeMs > maxSupportAgeMs || activityRate > 1.85
		|| lastEvent.note < 0 || lastEvent.confidence < 1.08)
			return
		supportNote := ensemble_piano_choose_support_note(effectiveMelodyNote, chordName)
		if(supportNote < 0)
			return
		supportKey := ensemble_piano_key_for_note(supportNote)
		if(supportKey = "")
			return
		keys := [supportKey]
		ensemble_piano_last_support_note := supportNote
		textureName := chordName " support under "
			. ensemble_note_name(effectiveMelodyNote)
	}

	ensemble_mark_own_piano_keys(keys, nowMs, 240)
	For _, keyName in keys
		game_note_send(keyName, "tap")

	; Do not feed our own piano attack back into either onset or pitch history.
	feedbackGuardMs := keys.Length() > 1 ? 135 : 85
	ensemble_ignore_until_ms := nowMs + feedbackGuardMs
	ensemble_pitch_collect_after_ms := nowMs + feedbackGuardMs
	ensemble_pitch_buffer := Array()
	ensemble_piano_last_harmony_ms := nowMs
	ensemble_update_runtime_status(nowMs, textureName
		. (role = 0 ? " | margin " Round(margin, 2) : ""))
}

ensemble_emit_score_guided_harmony(nowMs)
{
	global ensemble_follow_due_plan, ensemble_game_hwnd
	global ensemble_pitch_events, ensemble_beat_ms
	global ensemble_piano_current_chord, ensemble_piano_last_support_note
	global ensemble_piano_last_harmony_ms
	global ensemble_ignore_until_ms, ensemble_pitch_collect_after_ms
	global ensemble_pitch_buffer

	if(!WinActive("ahk_id " ensemble_game_hwnd)
	|| !IsObject(ensemble_follow_due_plan))
		return
	plan := ensemble_follow_due_plan
	ensemble_follow_due_plan := ""
	if(plan.action = "rest" || plan.chord = "")
		return
	lastEvent := ensemble_pitch_events[ensemble_pitch_events.Length()]
	melodyAgeMs := nowMs - lastEvent.time
	maxCoastMs := ensemble_beat_ms > 0
		? Max(1500.0, ensemble_beat_ms * 2.6) : 1800.0
	if(melodyAgeMs < 0 || melodyAgeMs > maxCoastMs)
		return

	chordName := plan.chord
	melodyNote := plan.melodyNote >= 0
		? plan.melodyNote : lastEvent.note
	margin := Max(0.20, plan.confidence * 0.72)
	activityRate := ensemble_piano_recent_activity_rate(nowMs)
	keys := Array()
	if(plan.action = "support")
	{
		if(melodyNote >= 7)
			supportNote := ensemble_piano_choose_support_note(melodyNote, chordName)
		else
			supportNote := ensemble_piano_choose_score_rest_note(chordName)
		if(supportNote < 0 || supportNote = melodyNote)
			return
		supportKey := ensemble_piano_key_for_note(supportNote)
		if(supportKey = "")
			return
		keys := [supportKey]
		ensemble_piano_last_support_note := supportNote
		textureName := "score gap " chordName " "
			. ensemble_note_name(supportNote)
	}
	else
	{
		keys := ensemble_piano_choose_bass_keys(chordName, melodyNote
			, activityRate, margin)
		if(!IsObject(keys) || keys.Length() < 1)
			return
		if(plan.action = "bass" && keys.Length() > 1)
			keys := [keys[1]]
		textureName := plan.action = "open"
			? "score open " chordName : "score bass " chordName
	}

	ensemble_piano_current_chord := chordName
	ensemble_mark_own_piano_keys(keys, nowMs, 240)
	For _, keyName in keys
		game_note_send(keyName, "tap")
	feedbackGuardMs := keys.Length() > 1 ? 135 : 85
	ensemble_ignore_until_ms := nowMs + feedbackGuardMs
	ensemble_pitch_collect_after_ms := nowMs + feedbackGuardMs
	ensemble_pitch_buffer := Array()
	ensemble_piano_last_harmony_ms := nowMs
	ensemble_update_runtime_status(nowMs, textureName
		. " @b" Round(plan.beat, 1))
}

ensemble_piano_choose_score_rest_note(chordName)
{
	global ensemble_pitch_classes, ensemble_piano_last_support_note
	chordPcs := ensemble_piano_chord_pitch_classes(chordName)
	if(!IsObject(chordPcs) || chordPcs.Length() < 1)
		return -1
	bestNote := -1
	bestScore := -999.0
	noteIndex := 7
	while(noteIndex <= 13)
	{
		pitchClass := ensemble_pitch_classes[noteIndex + 1]
		if(ensemble_array_contains(chordPcs, pitchClass))
		{
			score := 1.8 - Abs(noteIndex - 9.5) * 0.16
			if(ensemble_piano_last_support_note >= 0)
			{
				score -= Abs(noteIndex - ensemble_piano_last_support_note) * 0.10
				if(noteIndex = ensemble_piano_last_support_note)
					score -= 0.28
			}
			if(score > bestScore)
			{
				bestScore := score
				bestNote := noteIndex
			}
		}
		noteIndex += 1
	}
	return bestNote
}

ensemble_piano_choose_chord(nowMs, role, ByRef margin)
{
	global ensemble_piano_current_chord
	global ensemble_piano_candidate_chord, ensemble_piano_candidate_bars
	global ensemble_piano_meter

	margin := 0.0
	secondaryRole := ensemble_piano_secondary_role(ensemble_piano_meter)
	; Harmony is measured twice per bar but still requires two compatible
	; decisions, so it can follow a progression without chasing passing notes.
	if(role != 0 && role != secondaryRole)
		return ensemble_piano_current_chord

	eventCount := 0
	suggestedChord := ensemble_infer_window_chord(nowMs, margin, eventCount)
	if(suggestedChord = "")
	{
		ensemble_piano_candidate_chord := ""
		ensemble_piano_candidate_bars := 0
		if(ensemble_piano_current_chord = "")
			ensemble_update_runtime_status(nowMs, "quiet (harmony uncertain)")
		return ensemble_piano_current_chord
	}
	if(ensemble_piano_current_chord = "")
	{
		ensemble_piano_current_chord := suggestedChord
		ensemble_piano_candidate_chord := ""
		ensemble_piano_candidate_bars := 0
		return ensemble_piano_current_chord
	}
	if(suggestedChord = ensemble_piano_current_chord)
	{
		ensemble_piano_candidate_chord := ""
		ensemble_piano_candidate_bars := 0
		return ensemble_piano_current_chord
	}

	if(suggestedChord = ensemble_piano_candidate_chord)
		ensemble_piano_candidate_bars += 1
	else
	{
		ensemble_piano_candidate_chord := suggestedChord
		ensemble_piano_candidate_bars := 1
	}
	; Require the new harmony on two consecutive half-bar decisions and keep the
	; existing stable texture until the new chord is confirmed.
	if(ensemble_piano_candidate_bars < 2)
	{
		ensemble_update_runtime_status(nowMs, "checking " suggestedChord)
		return ensemble_piano_current_chord
	}
	ensemble_piano_current_chord := suggestedChord
	ensemble_piano_candidate_chord := ""
	ensemble_piano_candidate_bars := 0
	return ensemble_piano_current_chord
}

ensemble_goertzel_power(frequency, startIndex, sampleCount, mean, window)
{
	global ensemble_pitch_buffer, ensemble_pitch_sample_rate
	coefficient := 2.0 * Cos(6.283185307179586 * frequency
		/ ensemble_pitch_sample_rate)
	s1 := 0.0
	s2 := 0.0
	Loop, % sampleCount
	{
		sampleValue := (ensemble_pitch_buffer[startIndex + A_Index - 1] - mean)
			* window[A_Index]
		s0 := sampleValue + coefficient * s1 - s2
		s2 := s1
		s1 := s0
	}
	return Max(0.0, s1 * s1 + s2 * s2 - coefficient * s1 * s2)
}

ensemble_detect_pitch_note(ByRef confidence, quality := 1)
{
	global ensemble_pitch_buffer, ensemble_pitch_window, ensemble_pitch_window_fast
	global ensemble_pitch_window_mid, ensemble_pitch_frequencies
	global ensemble_pitch_sample_rate, ensemble_piano_last_note
	global ensemble_last_pitch_event_ms

	confidence := 0.0
	bufferLength := ensemble_pitch_buffer.Length()
	if(quality <= 0)
	{
		sampleCount := 432
		window := ensemble_pitch_window_fast
	}
	else if(quality = 1)
	{
		sampleCount := 600
		window := ensemble_pitch_window_mid
	}
	else
	{
		sampleCount := 768
		window := ensemble_pitch_window
	}
	if(bufferLength < sampleCount || ensemble_pitch_sample_rate < 4000)
		return -1
	startIndex := bufferLength - sampleCount + 1

	mean := 0.0
	Loop, % sampleCount
		mean += ensemble_pitch_buffer[startIndex + A_Index - 1]
	mean /= sampleCount

	notePower := Array()
	useContinuity := ensemble_piano_last_note >= 0
		&& A_TickCount - ensemble_last_pitch_event_ms <= 900
	Loop, % ensemble_pitch_frequencies.Length()
	{
		noteIndex := A_Index - 1
		frequency := ensemble_pitch_frequencies[A_Index]
		fundamentalPower := ensemble_goertzel_power(frequency, startIndex
			, sampleCount, mean, window)
		harmonicPower := ensemble_goertzel_power(frequency * 2.0, startIndex
			, sampleCount, mean, window)
		score := fundamentalPower + harmonicPower * 0.28

		if(useContinuity)
		{
			distance := Abs(noteIndex - ensemble_piano_last_note)
			if(distance = 0)
				score *= 1.18
			else if(distance = 1)
				score *= 1.15
			else if(distance = 2)
				score *= 1.08
			else if(distance = 3)
				score *= 1.02
			else if(distance = 4)
				score *= 0.96
			else
				score *= 0.86
		}
		; A tiny upper-voice preference breaks close polyphonic ties without
		; overriding a clearly stronger or continuous lower melody note.
		score *= 1.0 + noteIndex * 0.0015
		notePower.Push(score)
	}

	bestNote := -1
	bestPower := 0.0
	secondPower := 0.0
	For index, power in notePower
	{
		if(power > bestPower)
		{
			secondPower := bestPower
			bestPower := power
			bestNote := index - 1
		}
		else if(power > secondPower)
			secondPower := power
	}
	if(bestPower <= 0.000001)
		return -1
	confidence := bestPower / Max(0.000001, secondPower)
	return bestNote
}

ensemble_detect_pitch_class(ByRef confidence)
{
	global ensemble_pitch_classes
	noteIndex := ensemble_detect_pitch_note(confidence, 1)
	if(noteIndex < 0 || confidence < 1.12)
		return -1
	return ensemble_pitch_classes[noteIndex + 1]
}

ensemble_chord_candidates()
{
	candidates := Array()
	candidates.Push({"name":"C", "pcs":[0,4,7]})
	candidates.Push({"name":"Dm", "pcs":[2,5,9]})
	candidates.Push({"name":"Em", "pcs":[4,7,11]})
	candidates.Push({"name":"F", "pcs":[5,9,0]})
	candidates.Push({"name":"G", "pcs":[7,11,2]})
	candidates.Push({"name":"Am", "pcs":[9,0,4]})
	return candidates
}

ensemble_infer_window_chord(nowMs, ByRef margin, ByRef eventCount)
{
	global ensemble_pitch_events, ensemble_beat_ms, ensemble_piano_current_chord
	global ensemble_piano_meter, ensemble_piano_downbeat_ms
	margin := 0.0
	eventCount := 0
	if(ensemble_beat_ms > 0 && ensemble_piano_meter >= 3)
		windowMs := Min(2900.0, Max(900.0, ensemble_beat_ms
			* Max(2.2, ensemble_piano_meter * 0.72)))
	else
		windowMs := 1500.0
	candidates := ensemble_chord_candidates()
	bestName := ""
	bestScore := -999.0
	secondScore := -999.0
	secondaryRole := ensemble_piano_secondary_role(ensemble_piano_meter)
	For _, candidate in candidates
	{
		score := 0.0
		localCount := 0
		For _, event in ensemble_pitch_events
		{
			ageMs := nowMs - event.time
			if(ageMs < 0 || ageMs > windowMs)
				continue
			localCount += 1
			recency := 0.48 + 0.52 * (1.0 - ageMs / windowMs)
			beatWeight := 0.82
			isStrongBeat := 0
			if(ensemble_beat_ms > 0 && ensemble_piano_meter >= 3
			&& ensemble_piano_downbeat_ms)
			{
				cycleFloat := (event.time - ensemble_piano_downbeat_ms)
					/ ensemble_beat_ms
				cycle := Round(cycleFloat)
				phaseError := Abs(cycleFloat - cycle)
				if(phaseError <= 0.30)
				{
					eventRole := ensemble_drum4_positive_mod(cycle
						, ensemble_piano_meter)
					if(eventRole = 0)
					{
						beatWeight := 1.55
						isStrongBeat := 1
					}
					else if(eventRole = secondaryRole)
						beatWeight := 1.16
					else
						beatWeight := 0.92
				}
				else
					beatWeight := 0.72
			}
			if(event.HasKey("duration") && event.duration > 0)
				durationMs := event.duration
			else
				durationMs := ensemble_beat_ms > 0
					? Min(ensemble_beat_ms, Max(80.0, ageMs)) : Max(80.0, ageMs)
			durationWeight := ensemble_beat_ms > 0
				? 1.0 + Min(0.55, durationMs / ensemble_beat_ms * 0.36)
				: 1.0
			attackWeight := event.HasKey("attack") && event.attack ? 1.05 : 0.90
			weight := recency * Min(2.6, Max(1.0, event.confidence))
				* Min(3.5, Max(1.0, event.strength)) / 2.6
				* beatWeight * durationWeight * attackWeight
			if(ensemble_array_contains(candidate.pcs, event.pc))
			{
				score += weight
				+ (event.pc = candidate.pcs[1]
					? weight * (isStrongBeat ? 0.24 : 0.12) : 0)
			}
			else
				score -= weight * 0.30
		}
		eventCount := Max(eventCount, localCount)
		transitionBonus := ensemble_piano_chord_transition_bonus(ensemble_piano_current_chord, candidate.name)
		score += transitionBonus
		if(score > bestScore)
		{
			secondScore := bestScore
			bestScore := score
			bestName := candidate.name
		}
		else if(score > secondScore)
			secondScore := score
	}
	margin := bestScore - secondScore
	if(eventCount < 2 || bestScore < 0.90 || margin < 0.16)
		return ""
	return bestName
}

ensemble_piano_chord_transition_bonus(fromChord, toChord)
{
	if(fromChord = "")
		return 0.0
	if(fromChord = toChord)
		return 0.30
	if(fromChord = "C"
	&& (toChord = "F" || toChord = "G" || toChord = "Am"))
		return 0.16
	if(fromChord = "Dm"
	&& (toChord = "G" || toChord = "Am" || toChord = "F"))
		return 0.16
	if(fromChord = "Em"
	&& (toChord = "Am" || toChord = "F" || toChord = "C"))
		return 0.14
	if(fromChord = "F"
	&& (toChord = "G" || toChord = "C" || toChord = "Am"))
		return 0.16
	if(fromChord = "G" && (toChord = "C" || toChord = "Am"))
		return 0.20
	if(fromChord = "Am"
	&& (toChord = "Dm" || toChord = "F" || toChord = "G"
		|| toChord = "C"))
		return 0.16
	return -0.03
}

ensemble_preferred_chord_for_pitch(pitchClass)
{
	if(pitchClass = 0)
		return "C"
	if(pitchClass = 2)
		return "Dm"
	if(pitchClass = 4)
		return "Em"
	if(pitchClass = 5)
		return "F"
	if(pitchClass = 7)
		return "G"
	if(pitchClass = 9)
		return "Am"
	if(pitchClass = 11)
		return "G"
	return ""
}

ensemble_piano_chord_keys(chordName, fullChord := 0)
{
	if(chordName = "C")
		keys := ["z", "c", "b"]
	else if(chordName = "Dm")
		keys := ["x", "v", "n"]
	else if(chordName = "Em")
		keys := ["c", "b", "m"]
	else if(chordName = "F")
		keys := ["v", "n", "a"]
	else if(chordName = "G")
		keys := ["b", "m", "s"]
	else if(chordName = "Am")
		keys := ["n", "a", "d"]
	else
		return Array()
	if(fullChord)
		return [keys[1], keys[2], keys[3]
			, ensemble_piano_key_one_octave_up(keys[1])
			, ensemble_piano_key_one_octave_up(keys[2])
			, ensemble_piano_key_one_octave_up(keys[3])]
	return [keys[1], keys[3]]
}

ensemble_piano_key_one_octave_up(keyName)
{
	if(keyName = "z")
		return "a"
	if(keyName = "x")
		return "s"
	if(keyName = "c")
		return "d"
	if(keyName = "v")
		return "f"
	if(keyName = "b")
		return "g"
	if(keyName = "n")
		return "h"
	if(keyName = "m")
		return "j"
	if(keyName = "a")
		return "q"
	if(keyName = "s")
		return "w"
	if(keyName = "d")
		return "e"
	return keyName
}

ensemble_piano_texture_keys(allKeys, role, barIndex)
{
	if(!IsObject(allKeys) || allKeys.Length() < 6)
		return Array()
	if(role = 0)
		return [allKeys[1], allKeys[3]]
	if(role = 2)
		return [allKeys[3]]
	return Array()
}

ensemble_piano_recent_activity_rate(nowMs)
{
	global ensemble_onset_history, ensemble_beat_ms
	if(ensemble_beat_ms <= 0)
		return 0.0
	windowBeats := 2.4
	windowMs := ensemble_beat_ms * windowBeats
	count := 0
	For _, onset in ensemble_onset_history
	{
		ageMs := nowMs - onset.time
		if(ageMs >= 0 && ageMs <= windowMs)
			count += 1
	}
	return count / windowBeats
}

ensemble_piano_key_for_note(noteIndex)
{
	keys := ["z", "x", "c", "v", "b", "n", "m"
		, "a", "s", "d", "f", "g", "h", "j"
		, "q", "w", "e", "r", "t", "y", "u"]
	if(noteIndex < 0 || noteIndex >= keys.Length())
		return ""
	return keys[noteIndex + 1]
}

ensemble_piano_key_note_index(keyName)
{
	keys := ["z", "x", "c", "v", "b", "n", "m"
		, "a", "s", "d", "f", "g", "h", "j"
		, "q", "w", "e", "r", "t", "y", "u"]
	For index, item in keys
	{
		if(item = keyName)
			return index - 1
	}
	return -1
}

ensemble_piano_note_semitone(noteIndex)
{
	global ensemble_pitch_classes
	if(noteIndex < 0 || noteIndex >= ensemble_pitch_classes.Length())
		return -1000
	return Floor(noteIndex / 7) * 12 + ensemble_pitch_classes[noteIndex + 1]
}

ensemble_piano_chord_pitch_classes(chordName)
{
	candidates := ensemble_chord_candidates()
	For _, candidate in candidates
	{
		if(candidate.name = chordName)
			return candidate.pcs
	}
	return Array()
}

ensemble_piano_choose_bass_keys(chordName, melodyNote, activityRate, margin)
{
	global ensemble_beat_ms
	allKeys := ensemble_piano_chord_keys(chordName, 1)
	if(!IsObject(allKeys) || allKeys.Length() < 3)
		return Array()
	rootKey := allKeys[1]
	fifthKey := allKeys[3]
	rootNote := ensemble_piano_key_note_index(rootKey)
	fifthNote := ensemble_piano_key_note_index(fifthKey)
	if(melodyNote >= 0)
	{
		rootDistance := ensemble_piano_note_semitone(melodyNote)
			- ensemble_piano_note_semitone(rootNote)
		; A bass that touches or crosses a low melody is worse than a rest.
		if(rootDistance < 5)
			return Array()
	}
	keys := [rootKey]
	if(melodyNote < 9 || activityRate > 1.45 || margin < 0.18
	|| (ensemble_beat_ms > 0 && ensemble_beat_ms < 420))
		return keys
	fifthDistance := ensemble_piano_note_semitone(melodyNote)
		- ensemble_piano_note_semitone(fifthNote)
	if(fifthDistance >= 5)
		keys.Push(fifthKey)
	return keys
}

ensemble_piano_choose_support_note(melodyNote, chordName)
{
	global ensemble_pitch_classes, ensemble_piano_last_support_note
	if(melodyNote < 7 || melodyNote >= ensemble_pitch_classes.Length())
		return -1
	chordPcs := ensemble_piano_chord_pitch_classes(chordName)
	if(!IsObject(chordPcs) || chordPcs.Length() < 1)
		return -1

	bestNote := -1
	bestScore := -999.0
	candidateCount := Min(14, melodyNote)
	Loop, % candidateCount
	{
		candidateNote := A_Index - 1
		candidatePc := ensemble_pitch_classes[candidateNote + 1]
		if(!ensemble_array_contains(chordPcs, candidatePc))
			continue
		interval := ensemble_piano_note_semitone(melodyNote)
			- ensemble_piano_note_semitone(candidateNote)
		if(interval <= 0)
			continue
		intervalClass := Mod(interval, 12)
		if(intervalClass = 3 || intervalClass = 4)
			score := 3.20
		else if(intervalClass = 8 || intervalClass = 9)
			score := 2.90
		else if(intervalClass = 7)
			score := 2.60
		else if(intervalClass = 5)
			score := 1.65
		else if(intervalClass = 0)
			score := 1.30
		else
			continue
		if(interval > 12)
			score -= (interval - 12) * 0.08
		if(candidateNote >= 7)
			score += 0.42
		else if(candidateNote < 3)
			score -= 0.35
		if(candidatePc = chordPcs[1])
			score += 0.16
		if(ensemble_piano_last_support_note >= 0)
		{
			voiceDistance := Abs(ensemble_piano_note_semitone(candidateNote)
				- ensemble_piano_note_semitone(ensemble_piano_last_support_note))
			if(voiceDistance = 0)
				score += 0.52
			else if(voiceDistance <= 2)
				score += 1.00
			else if(voiceDistance <= 4)
				score += 0.72
			else if(voiceDistance <= 7)
				score += 0.24
			else
				score -= Min(0.80, (voiceDistance - 7) * 0.10)
		}
		; Prefer the upper safe candidate in a tie; it remains audible without
		; turning the lower register into a cluster.
		score += candidateNote * 0.008
		if(score > bestScore)
		{
			bestScore := score
			bestNote := candidateNote
		}
	}
	return bestScore >= 1.45 ? bestNote : -1
}

ensemble_piano_support_key(melodyPitch, upperOctave := 0)
{
	; Diatonic third below in C major / A minor:
	; C-A, D-B, E-C, F-D, G-E, A-F, B-G.
	if(melodyPitch = 0)
		supportPitch := 9
	else if(melodyPitch = 2)
		supportPitch := 11
	else if(melodyPitch = 4)
		supportPitch := 0
	else if(melodyPitch = 5)
		supportPitch := 2
	else if(melodyPitch = 7)
		supportPitch := 4
	else if(melodyPitch = 9)
		supportPitch := 5
	else if(melodyPitch = 11)
		supportPitch := 7
	else
		return ""
	return ensemble_piano_key_for_pitch(supportPitch, upperOctave)
}

ensemble_piano_support_key_for_note(noteIndex)
{
	global ensemble_pitch_classes
	; Never answer above a low melody. C4-B4 receive support in octave 3, while
	; C5-B5 receive support in octave 4. C3-B3 are deliberately left exposed.
	if(noteIndex < 7 || noteIndex >= ensemble_pitch_classes.Length())
		return ""
	pitchClass := ensemble_pitch_classes[noteIndex + 1]
	upperOctave := noteIndex >= 14 ? 1 : 0
	return ensemble_piano_support_key(pitchClass, upperOctave)
}

ensemble_piano_key_for_pitch(pitchClass, upperOctave := 0)
{
	if(upperOctave)
		keys := ["a", "s", "d", "f", "g", "h", "j"]
	else
		keys := ["z", "x", "c", "v", "b", "n", "m"]
	pitches := [0, 2, 4, 5, 7, 9, 11]
	For index, item in pitches
	{
		if(item = pitchClass)
			return keys[index]
	}
	return ""
}

ensemble_mark_own_piano_keys(keys, nowMs, guardMs := 360)
{
	global ensemble_own_pitch_classes, ensemble_own_notes, ensemble_own_pitch_until_ms
	if(nowMs > ensemble_own_pitch_until_ms)
	{
		ensemble_own_pitch_classes := Array()
		ensemble_own_notes := Array()
	}
	For _, keyName in keys
	{
		pitchClass := ensemble_piano_key_pitch_class(keyName)
		if(pitchClass >= 0 && !ensemble_array_contains(ensemble_own_pitch_classes, pitchClass))
			ensemble_own_pitch_classes.Push(pitchClass)
		noteIndex := ensemble_piano_key_note_index(keyName)
		if(noteIndex >= 0 && !ensemble_array_contains(ensemble_own_notes, noteIndex))
			ensemble_own_notes.Push(noteIndex)
	}
	ensemble_own_pitch_until_ms := Max(ensemble_own_pitch_until_ms, nowMs + guardMs)
}

ensemble_piano_key_pitch_class(keyName)
{
	if(keyName = "z" || keyName = "a" || keyName = "q")
		return 0
	if(keyName = "x" || keyName = "s" || keyName = "w")
		return 2
	if(keyName = "c" || keyName = "d" || keyName = "e")
		return 4
	if(keyName = "v" || keyName = "f" || keyName = "r")
		return 5
	if(keyName = "b" || keyName = "g" || keyName = "t")
		return 7
	if(keyName = "n" || keyName = "h" || keyName = "y")
		return 9
	if(keyName = "m" || keyName = "j" || keyName = "u")
		return 11
	return -1
}

ensemble_array_contains(array, value)
{
	For _, item in array
	{
		if(item = value)
			return 1
	}
	return 0
}

ensemble_pitch_name(pitchClass)
{
	if(pitchClass = 0)
		return "C"
	if(pitchClass = 2)
		return "D"
	if(pitchClass = 4)
		return "E"
	if(pitchClass = 5)
		return "F"
	if(pitchClass = 7)
		return "G"
	if(pitchClass = 9)
		return "A"
	if(pitchClass = 11)
		return "B"
	return "?"
}

ensemble_note_name(noteIndex)
{
	global ensemble_pitch_classes
	if(noteIndex < 0 || noteIndex >= ensemble_pitch_classes.Length())
		return "?"
	pitchClass := ensemble_pitch_classes[noteIndex + 1]
	octave := 3 + Floor(noteIndex / 7)
	return ensemble_pitch_name(pitchClass) octave
}

ensemble_drum4_positive_mod(value, divisor)
{
	result := Mod(value, divisor)
	if(result < 0)
		result += divisor
	return result
}

ensemble_drum4_reset_meter_state()
{
	global ensemble_drum_meter, ensemble_drum_meter_confidence
	global ensemble_drum_meter_candidate, ensemble_drum_meter_candidate_phase
	global ensemble_drum_meter_candidate_count, ensemble_drum_downbeat_phase
	global ensemble_drum_downbeat_ms, ensemble_drum_next_beat_ms
	global ensemble_drum_beat_index, ensemble_drum_last_fill_bar

	ensemble_drum_meter := 0
	ensemble_drum_meter_confidence := 0.0
	ensemble_drum_meter_candidate := 0
	ensemble_drum_meter_candidate_phase := 0
	ensemble_drum_meter_candidate_count := 0
	ensemble_drum_downbeat_phase := 0
	ensemble_drum_downbeat_ms := 0.0
	ensemble_drum_next_beat_ms := 0.0
	ensemble_drum_beat_index := 0
	ensemble_drum_last_fill_bar := -1000
}

ensemble_drum4_score_meter(meter, nowMs, ByRef bestPhase)
{
	global ensemble_onset_history, ensemble_beat_ms, ensemble_beat_anchor_ms

	bestPhase := 0
	if(meter < 2 || ensemble_beat_ms <= 0 || !ensemble_beat_anchor_ms)
		return -1.0

	events := Array()
	minCycle := 2147483647
	maxCycle := -2147483647
	totalEnergy := 0.0
	For _, onset in ensemble_onset_history
	{
		cycleFloat := (onset.time - ensemble_beat_anchor_ms) / ensemble_beat_ms
		cycle := Round(cycleFloat)
		phaseError := Abs(cycleFloat - cycle)
		; Off-grid melody notes are subdivisions or syncopations. They should not
		; vote for a downbeat merely because they were detected as attacks.
		if(phaseError > 0.28)
			continue
		recency := Max(0.72, 1.0 - Max(0.0, nowMs - onset.time) / 24000.0)
		energy := onset.strength * recency * (1.0 - phaseError / 0.38)
		events.Push({"cycle":cycle, "energy":energy})
		totalEnergy += energy
		minCycle := Min(minCycle, cycle)
		maxCycle := Max(maxCycle, cycle)
	}
	if(events.Length() < 6 || maxCycle - minCycle < meter * 2 - 1)
		return -1.0

	totalSlots := maxCycle - minCycle + 1
	bestScore := -1.0
	Loop, % meter
	{
		phase := A_Index - 1
		downEnergy := 0.0
		downHits := 0
		For _, event in events
		{
			if(ensemble_drum4_positive_mod(event.cycle, meter) = phase)
			{
				downEnergy += event.energy
				downHits += 1
			}
		}

		expectedDown := 0
		cycle := minCycle
		while(cycle <= maxCycle)
		{
			if(ensemble_drum4_positive_mod(cycle, meter) = phase)
				expectedDown += 1
			cycle += 1
		}
		if(expectedDown < 2 || downHits < 2)
			continue

		expectedOther := Max(1, totalSlots - expectedDown)
		downAverage := downEnergy / expectedDown
		otherAverage := Max(0.0, totalEnergy - downEnergy) / expectedOther
		contrast := (downAverage - otherAverage * 0.72)
			/ (downAverage + otherAverage + 0.001)
		hitCoverage := Min(1.0, downHits / Min(3.0, expectedDown + 0.0))
		score := contrast * hitCoverage
		; Six-pulse meters need slightly stronger evidence because they can
		; otherwise overfit every second bar of a three-pulse melody.
		if(meter = 6)
			score *= 0.94
		if(score > bestScore)
		{
			bestScore := score
			bestPhase := phase
		}
	}
	return bestScore
}

ensemble_drum4_update_meter(nowMs)
{
	global ensemble_mode, ensemble_start_ms, ensemble_onset_history
	global ensemble_beat_ms, ensemble_beat_anchor_ms, ensemble_beat_locked
	global ensemble_beat_confidence
	global ensemble_drum_meter, ensemble_drum_meter_confidence
	global ensemble_drum_meter_candidate, ensemble_drum_meter_candidate_phase
	global ensemble_drum_meter_candidate_count, ensemble_drum_downbeat_phase
	global ensemble_drum_downbeat_ms, ensemble_drum_next_beat_ms

	if(ensemble_mode != "drum4" || !ensemble_beat_locked
	|| ensemble_beat_ms <= 0 || !ensemble_beat_anchor_ms)
		return 0
	if(nowMs - ensemble_start_ms < 3000 || ensemble_onset_history.Length() < 6
	|| ensemble_beat_confidence < 0.38)
		return 0

	bestMeter := 0
	bestPhase := 0
	bestScore := -1.0
	secondScore := -1.0
	meters := [3, 4, 6]
	For _, meter in meters
	{
		phase := 0
		score := ensemble_drum4_score_meter(meter, nowMs, phase)
		if(score > bestScore)
		{
			secondScore := bestScore
			bestScore := score
			bestMeter := meter
			bestPhase := phase
		}
		else if(score > secondScore)
			secondScore := score
	}
	if(bestMeter = 0 || bestScore < 0.16)
		return 0
	if(secondScore < 0)
		secondScore := 0.0
	confidence := Min(0.95, bestScore * 0.72
		+ Max(0.0, bestScore - secondScore) * 0.55)

	if(bestMeter = ensemble_drum_meter_candidate
	&& bestPhase = ensemble_drum_meter_candidate_phase)
		ensemble_drum_meter_candidate_count += 1
	else
	{
		ensemble_drum_meter_candidate := bestMeter
		ensemble_drum_meter_candidate_phase := bestPhase
		ensemble_drum_meter_candidate_count := 1
	}

	stableNeeded := bestMeter = 6 ? 4 : 3
	if(ensemble_drum_meter_candidate_count < stableNeeded || confidence < 0.18)
		return 0

	changed := ensemble_drum_meter != bestMeter
		|| ensemble_drum_downbeat_phase != bestPhase
	if(ensemble_drum_meter
	&& changed
	&& (ensemble_drum_meter_candidate_count < stableNeeded + 2
	|| confidence < Max(0.24, ensemble_drum_meter_confidence + 0.04)))
		return 0

	ensemble_drum_meter := bestMeter
	ensemble_drum_downbeat_phase := bestPhase
	ensemble_drum_downbeat_ms := ensemble_beat_anchor_ms
		+ bestPhase * ensemble_beat_ms
	if(changed)
	{
		ensemble_drum_meter_confidence := confidence
		ensemble_drum_next_beat_ms := 0.0
	}
	else
	{
		ensemble_drum_meter_confidence := ensemble_drum_meter_confidence * 0.72
			+ confidence * 0.28
		if(ensemble_drum_next_beat_ms > 0)
		{
			cycles := Floor((nowMs - ensemble_drum_downbeat_ms)
				/ ensemble_beat_ms) + 1
			targetNextMs := ensemble_drum_downbeat_ms + cycles * ensemble_beat_ms
			if(Abs(targetNextMs - ensemble_drum_next_beat_ms)
			<= ensemble_beat_ms * 0.38)
				ensemble_drum_next_beat_ms := ensemble_drum_next_beat_ms * 0.78
					+ targetNextMs * 0.22
		}
	}
	return 1
}

ensemble_drum_onset_observed(nowMs, strength, gapMs := 0)
{
	global ensemble_mode
	global ensemble_onset_history, ensemble_beat_ms, ensemble_beat_locked
	global ensemble_beat_confidence, ensemble_beat_anchor_ms
	global ensemble_drum_next_beat_ms, ensemble_drum_beat_index
	global ensemble_drum_fill_queue

	resetThresholdMs := ensemble_mode = "drum4"
		? Max(4200.0, ensemble_beat_ms * 7.5)
		: Max(1800.0, ensemble_beat_ms * 3.2)
	if(gapMs > resetThresholdMs)
	{
		ensemble_onset_history := Array()
		ensemble_beat_ms := 0.0
		ensemble_beat_locked := 0
		ensemble_beat_confidence := 0.0
		ensemble_beat_anchor_ms := 0.0
		ensemble_drum_next_beat_ms := 0.0
		ensemble_drum_beat_index := 0
		if(ensemble_mode = "drum4")
			ensemble_drum4_reset_meter_state()
	}
	ensemble_drum_fill_queue := Array()
	previousBeatMs := ensemble_beat_ms
	ensemble_update_beat_tracker(nowMs, strength)
	ensemble_drum_refine_dynamic_tempo(nowMs, previousBeatMs)
	; The four-key drum waits longer because a wrong downbeat is more damaging
	; than entering one phrase late. The eight-key drum keeps its earlier entry.
	requiredOnsets := ensemble_mode = "drum4" ? 6 : 4
	requiredConfidence := ensemble_mode = "drum4" ? 0.38 : 0.28
	if(!ensemble_beat_locked
	&& ensemble_onset_history.Length() >= requiredOnsets
	&& ensemble_beat_ms > 0
	&& ensemble_beat_confidence >= requiredConfidence)
	{
		ensemble_beat_locked := 1
		ensemble_beat_anchor_ms := nowMs
		ensemble_drum_next_beat_ms := 0.0
		ensemble_drum_beat_index := 0
	}
	if(ensemble_mode = "drum4")
		ensemble_drum4_update_meter(nowMs)
}

ensemble_drum_refine_dynamic_tempo(nowMs, referenceBeatMs := 0)
{
	global ensemble_mode
	global ensemble_onset_history, ensemble_beat_ms, ensemble_beat_locked
	global ensemble_beat_confidence, ensemble_beat_anchor_ms
	global ensemble_drum_next_beat_ms

	if(ensemble_onset_history.Length() < 4)
		return 0
	gaps := Array()
	startIndex := Max(2, ensemble_onset_history.Length() - 4)
	index := startIndex
	while(index <= ensemble_onset_history.Length())
	{
		gapMs := ensemble_onset_history[index].time
			- ensemble_onset_history[index - 1].time
		if(gapMs >= 140 && gapMs <= 2000)
		{
			candidate := gapMs + 0.0
			if(referenceBeatMs > 0)
			{
				; Treat likely subdivisions as the existing beat instead of suddenly
				; doubling BPM when the melody becomes busier.
				while(candidate < referenceBeatMs * 0.60)
					candidate *= 2
				while(candidate > referenceBeatMs * 1.67)
					candidate /= 2
			}
			else
			{
				while(candidate < 320)
					candidate *= 2
				while(candidate > 900)
					candidate /= 2
			}
			if(candidate >= 250 && candidate <= 1100)
				gaps.Push(candidate)
		}
		index += 1
	}
	if(gaps.Length() < 3)
		return 0
	ensemble_numeric_sort(gaps)
	targetBeatMs := gaps[Ceil(gaps.Length() / 2.0)]
	consistent := 0
	For _, candidate in gaps
	{
		if(Abs(candidate - targetBeatMs) <= targetBeatMs * 0.13)
			consistent += 1
	}
	if(consistent < 3)
		return 0

	oldBeatMs := referenceBeatMs > 0 ? referenceBeatMs : ensemble_beat_ms
	if(oldBeatMs <= 0)
		oldBeatMs := targetBeatMs
	changeRatio := Abs(targetBeatMs - oldBeatMs) / oldBeatMs
	if(changeRatio >= 0.10)
		alpha := 0.48
	else if(changeRatio >= 0.04)
		alpha := 0.28
	else
		alpha := 0.14
	ensemble_beat_ms := oldBeatMs * (1.0 - alpha) + targetBeatMs * alpha
	ensemble_beat_confidence := Max(ensemble_beat_confidence
		, (consistent / gaps.Length()) * 0.75)

	if(ensemble_beat_locked)
	{
		if(changeRatio >= 0.12)
		{
			; A real tempo change needs a fresh phase origin; otherwise the old next
			; beat remains numerically valid but sounds progressively displaced.
			ensemble_beat_anchor_ms := nowMs
			ensemble_drum_next_beat_ms := 0.0
			if(ensemble_mode = "drum4")
				ensemble_drum4_reset_meter_state()
		}
		else if(ensemble_drum_next_beat_ms > 0 && ensemble_beat_anchor_ms)
		{
			cycles := Floor((nowMs - ensemble_beat_anchor_ms) / ensemble_beat_ms) + 1
			targetNextMs := ensemble_beat_anchor_ms + cycles * ensemble_beat_ms
			if(Abs(targetNextMs - ensemble_drum_next_beat_ms) <= ensemble_beat_ms * 0.55)
				ensemble_drum_next_beat_ms := ensemble_drum_next_beat_ms * 0.70
					+ targetNextMs * 0.30
		}
	}
	return 1
}

ensemble_drum_recent_activity(nowMs)
{
	global ensemble_onset_history, ensemble_beat_ms
	windowMs := ensemble_beat_ms > 0 ? ensemble_beat_ms * 2.2 : 1200.0
	count := 0
	For _, onset in ensemble_onset_history
	{
		if(nowMs - onset.time >= 0 && nowMs - onset.time <= windowMs)
			count += 1
	}
	return count
}

ensemble_drum_should_hit(role, activityCount)
{
	if(activityCount >= 7)
		return role = 0
	if(activityCount >= 5)
		return role = 0 || role = 2
	return 1
}

ensemble_drum_fill_keys(mode)
{
	if(mode = "djem8")
		return ["i", "o"]
	return Array()
}

ensemble_drum4_current_bar_index(nowMs)
{
	global ensemble_beat_ms, ensemble_drum_meter, ensemble_drum_downbeat_ms
	if(ensemble_beat_ms <= 0 || ensemble_drum_meter < 2
	|| !ensemble_drum_downbeat_ms)
		return -1000
	return Floor((nowMs - ensemble_drum_downbeat_ms)
		/ (ensemble_beat_ms * ensemble_drum_meter))
}

ensemble_drum4_pattern_key(step, activityCount)
{
	global ensemble_drum_meter, ensemble_drum_meter_confidence
	if(ensemble_drum_meter < 2 || ensemble_drum_meter_confidence < 0.18)
		return ""

	role := ensemble_drum4_positive_mod(step, ensemble_drum_meter)
	barIndex := Floor(step / ensemble_drum_meter)
	barParity := ensemble_drum4_positive_mod(barIndex, 2)

	; With unknown songs, Don is the structural voice. Ka is reserved for a
	; confirmed, tempo-quantized phrase response instead of becoming a second
	; melody that can fight the player.
	if(role = 0)
	{
		; Extremely busy melody: leave every second downbeat open.
		if(activityCount >= 8 && barParity)
			return ""
		return barParity ? "k" : "s"
	}
	if(ensemble_drum_meter = 4 && role = 2 && activityCount <= 4)
		return barParity ? "s" : "k"
	if(ensemble_drum_meter = 6 && role = 3 && activityCount <= 4)
		return barParity ? "s" : "k"
	return ""
}

ensemble_drum4_prepare_fill(nowMs)
{
	global ensemble_beat_ms, ensemble_drum_meter, ensemble_drum_meter_confidence
	global ensemble_drum_downbeat_ms, ensemble_drum_fill_queue
	global ensemble_drum_last_fill_source_ms, ensemble_last_onset_ms
	global ensemble_drum_last_fill_bar

	if(ensemble_beat_ms <= 0 || ensemble_drum_meter < 2
	|| ensemble_drum_meter_confidence < 0.24 || !ensemble_drum_downbeat_ms)
		return 0

	barMs := ensemble_beat_ms * ensemble_drum_meter
	targetBar := Floor((nowMs - ensemble_drum_downbeat_ms) / barMs) + 1
	targetDownbeatMs := ensemble_drum_downbeat_ms + targetBar * barMs
	spacingMs := Max(75.0, Min(220.0, ensemble_beat_ms / 4.0))
	startMs := targetDownbeatMs - spacingMs * 2.0
	if(startMs < nowMs + 25)
	{
		targetBar += 1
		targetDownbeatMs += barMs
		startMs := targetDownbeatMs - spacingMs * 2.0
	}
	; A response that has to wait most of a bar no longer answers the phrase.
	if(startMs - nowMs > ensemble_beat_ms * 1.60)
		return 0
	if(targetBar - ensemble_drum_last_fill_bar < 4)
		return 0

	barParity := ensemble_drum4_positive_mod(targetBar, 2)
	firstKa := barParity ? "l" : "a"
	secondKa := barParity ? "a" : "l"
	closingDon := barParity ? "k" : "s"
	ensemble_drum_fill_queue := Array()
	ensemble_drum_fill_queue.Push({"due":startMs, "key":firstKa})
	ensemble_drum_fill_queue.Push({"due":startMs + spacingMs, "key":secondKa})
	ensemble_drum_fill_queue.Push({"due":targetDownbeatMs, "key":closingDon})
	ensemble_drum_last_fill_source_ms := ensemble_last_onset_ms
	ensemble_drum_last_fill_bar := targetBar
	return 1
}

ensemble_drum_prepare_fill(nowMs)
{
	global ensemble_mode, ensemble_last_onset_ms
	global ensemble_drum_fill_queue, ensemble_drum_last_fill_source_ms

	if(ensemble_mode = "drum4")
		return ensemble_drum4_prepare_fill(nowMs)
	keys := ensemble_drum_fill_keys(ensemble_mode)
	if(!IsObject(keys) || keys.Length() < 2)
		return 0
	ensemble_drum_fill_queue := Array()
	For index, keyName in keys
		ensemble_drum_fill_queue.Push({"due":nowMs + 15 + (index - 1) * 110
			, "key":keyName})
	ensemble_drum_last_fill_source_ms := ensemble_last_onset_ms
	return 1
}

ensemble_drum_align_grid(nowMs)
{
	global ensemble_mode
	global ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_drum_next_beat_ms, ensemble_drum_beat_index
	global ensemble_drum_meter, ensemble_drum_meter_confidence
	global ensemble_drum_downbeat_phase, ensemble_drum_downbeat_ms
	if(ensemble_beat_ms <= 0 || !ensemble_beat_anchor_ms)
		return -1
	if(ensemble_mode = "drum4")
	{
		if(ensemble_drum_meter < 2 || ensemble_drum_meter_confidence < 0.18)
			return -1
		ensemble_drum_downbeat_ms := ensemble_beat_anchor_ms
			+ ensemble_drum_downbeat_phase * ensemble_beat_ms
		gridAnchorMs := ensemble_drum_downbeat_ms
	}
	else
		gridAnchorMs := ensemble_beat_anchor_ms
	cycles := Floor((nowMs - gridAnchorMs) / ensemble_beat_ms) + 1
	ensemble_drum_next_beat_ms := gridAnchorMs + cycles * ensemble_beat_ms
	; For ASKL, cycle zero is now an inferred downbeat rather than whichever
	; melody attack happened to lock the tempo tracker.
	ensemble_drum_beat_index := cycles
	return cycles
}

ensemble_process_pending_drums(nowMs)
{
	global ensemble_active, ensemble_mode, ensemble_game_hwnd
	global ensemble_last_onset_ms, ensemble_ignore_until_ms
	global ensemble_beat_locked, ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_drum_next_beat_ms, ensemble_drum_beat_index
	global ensemble_drum_last_fill_source_ms, ensemble_drum_fill_queue
	global ensemble_onset_history
	global ensemble_drum_meter, ensemble_drum_meter_confidence

	if(!ensemble_active || ensemble_mode = "piano")
		return

	if(ensemble_drum_fill_queue.Length() > 0)
	{
		item := ensemble_drum_fill_queue[1]
		if(nowMs < item.due)
			return
		ensemble_drum_fill_queue.RemoveAt(1)
		if(!WinActive("ahk_id " ensemble_game_hwnd))
		{
			ensemble_drum_fill_queue := Array()
			return
		}
		game_note_send(item.key, "tap")
		ensemble_ignore_until_ms := Max(ensemble_ignore_until_ms, nowMs + 145)
		ensemble_update_runtime_status(nowMs)
		return
	}

	if(!ensemble_last_onset_ms || !ensemble_beat_locked || ensemble_beat_ms <= 0)
		return
	if(ensemble_mode = "drum4"
	&& (ensemble_drum_meter < 2 || ensemble_drum_meter_confidence < 0.18))
	{
		ensemble_update_runtime_status(nowMs, "learning meter")
		return
	}
	silenceMs := nowMs - ensemble_last_onset_ms
	fillThresholdMs := ensemble_mode = "drum4"
		? Max(720.0, ensemble_beat_ms * 1.75)
		: Max(560.0, ensemble_beat_ms * 1.35)
	if(silenceMs >= fillThresholdMs)
	{
		if(ensemble_drum_last_fill_source_ms != ensemble_last_onset_ms
		&& ensemble_onset_history.Length() >= (ensemble_mode = "drum4" ? 6 : 3))
			ensemble_drum_prepare_fill(nowMs)
		return
	}
	if(!WinActive("ahk_id " ensemble_game_hwnd))
		return

	if(ensemble_drum_next_beat_ms <= 0)
		ensemble_drum_align_grid(nowMs)
	if(nowMs - ensemble_drum_next_beat_ms > ensemble_beat_ms * 1.2)
	{
		ensemble_drum_align_grid(nowMs)
		return
	}

	Loop, 2
	{
		if(nowMs < ensemble_drum_next_beat_ms)
			break
		role := Mod(ensemble_drum_beat_index, 4)
		activityCount := ensemble_drum_recent_activity(nowMs)
		if(ensemble_mode = "drum4")
			keyName := ensemble_drum4_pattern_key(ensemble_drum_beat_index
				, activityCount)
		else if(ensemble_drum_should_hit(role, activityCount))
			keyName := ensemble_pattern_key(ensemble_mode, ensemble_drum_beat_index)
		else
			keyName := ""
		if(keyName != "")
		{
			game_note_send(keyName, "tap")
			ensemble_ignore_until_ms := Max(ensemble_ignore_until_ms, nowMs + 145)
		}
		ensemble_drum_beat_index += 1
		ensemble_drum_next_beat_ms += ensemble_beat_ms
	}
	ensemble_update_runtime_status(nowMs)
}

ensemble_pattern_key(mode, step)
{
	index := Mod(step, 8) + 1
	if(mode = "djem8")
	{
		; Conservative two-bar pattern. O/L rolls stay disabled until echo handling
		; has been validated in real co-op audio.
		pattern := ["a", "k", "q", "k", "a", "i", "w", "k"]
		return pattern[index]
	}
	if(mode = "drum4")
	{
		; The four-key drum is handled by ensemble_drum4_pattern_key(), which
		; requires a stable meter and inferred downbeat.
		return ""
	}
	return ""
}

ensemble_update_beat_tracker(nowMs, strength)
{
	global ensemble_onset_history, ensemble_beat_ms, ensemble_beat_anchor_ms
	global ensemble_beat_locked, ensemble_beat_confidence, ensemble_next_grid_beat_ms

	ensemble_onset_history.Push({"time":nowMs + 0.0, "strength":Min(4.0, strength + 0.0)})
	while(ensemble_onset_history.Length() > 16
	|| (ensemble_onset_history.Length() > 0
	&& nowMs - ensemble_onset_history[1].time > 7000))
		ensemble_onset_history.RemoveAt(1)
	if(ensemble_onset_history.Length() < 3)
		return

	candidates := Array()
	index := 2
	while(index <= ensemble_onset_history.Length())
	{
		gapMs := ensemble_onset_history[index].time - ensemble_onset_history[index - 1].time
		if(gapMs >= 180 && gapMs <= 1800)
		{
			candidate := gapMs + 0.0
			while(candidate < 400)
				candidate *= 2
			while(candidate > 800)
				candidate /= 2
			if(candidate >= 360 && candidate <= 860)
				candidates.Push(candidate)
		}
		index += 1
	}
	if(candidates.Length() < 2)
		return
	ensemble_numeric_sort(candidates)
	middle := Ceil(candidates.Length() / 2.0)
	targetBeat := candidates[middle]

	consistent := 0
	For _, candidate in candidates
	{
		if(Abs(candidate - targetBeat) <= targetBeat * 0.16)
			consistent += 1
	}
	ensemble_beat_confidence := (consistent / candidates.Length())
		* Min(1.0, candidates.Length() / 6.0)

	if(ensemble_beat_ms <= 0)
		ensemble_beat_ms := targetBeat
	else
	{
		normalized := targetBeat
		while(normalized < ensemble_beat_ms * 0.64)
			normalized *= 2
		while(normalized > ensemble_beat_ms * 1.56)
			normalized /= 2
		if(normalized >= ensemble_beat_ms * 0.58 && normalized <= ensemble_beat_ms * 1.72)
			ensemble_beat_ms := ensemble_beat_ms * 0.80 + normalized * 0.20
	}

	if(!ensemble_beat_locked && candidates.Length() >= 4 && ensemble_beat_confidence >= 0.48)
	{
		ensemble_beat_locked := 1
		strongest := ensemble_onset_history[1]
		startIndex := Max(1, ensemble_onset_history.Length() - 7)
		index := startIndex
		while(index <= ensemble_onset_history.Length())
		{
			if(ensemble_onset_history[index].strength > strongest.strength)
				strongest := ensemble_onset_history[index]
			index += 1
		}
		ensemble_beat_anchor_ms := strongest.time
	}

	if(ensemble_beat_locked && ensemble_beat_anchor_ms)
	{
		cycles := Round((nowMs - ensemble_beat_anchor_ms) / ensemble_beat_ms)
		predicted := ensemble_beat_anchor_ms + cycles * ensemble_beat_ms
		errorMs := nowMs - predicted
		if(Abs(errorMs) <= ensemble_beat_ms * 0.22)
			ensemble_beat_anchor_ms += errorMs * Min(0.18, 0.05 + strength * 0.03)

		if(ensemble_next_grid_beat_ms > 0)
		{
			nextCycles := Floor((nowMs - ensemble_beat_anchor_ms) / ensemble_beat_ms) + 1
			calculatedNext := ensemble_beat_anchor_ms + nextCycles * ensemble_beat_ms
			if(Abs(calculatedNext - ensemble_next_grid_beat_ms) <= ensemble_beat_ms * 0.35)
				ensemble_next_grid_beat_ms := ensemble_next_grid_beat_ms * 0.82 + calculatedNext * 0.18
		}
	}
}

ensemble_numeric_sort(ByRef values)
{
	count := values.Length()
	if(count < 2)
		return
	index := 2
	while(index <= count)
	{
		value := values[index]
		position := index - 1
		while(position >= 1 && values[position] > value)
		{
			values[position + 1] := values[position]
			position -= 1
		}
		values[position + 1] := value
		index += 1
	}
}

ensemble_update_beat_estimate(gapMs)
{
	global ensemble_beat_ms
	if(gapMs < 280 || gapMs > 1400)
		return
	candidate := gapMs + 0.0
	if(ensemble_beat_ms <= 0)
	{
		while(candidate < 360)
			candidate *= 2
		while(candidate > 900)
			candidate /= 2
		ensemble_beat_ms := candidate
		return
	}
	while(candidate < ensemble_beat_ms * 0.62)
		candidate *= 2
	while(candidate > ensemble_beat_ms * 1.62)
		candidate /= 2
	if(candidate >= ensemble_beat_ms * 0.55 && candidate <= ensemble_beat_ms * 1.75)
		ensemble_beat_ms := ensemble_beat_ms * 0.82 + candidate * 0.18
}

ensemble_update_runtime_status(nowMs, detail := "")
{
	global ensemble_last_status_ms, ensemble_beat_ms, ensemble_mode
	global ensemble_beat_locked, ensemble_beat_confidence
	global ensemble_pitch_events
	global ensemble_drum_meter, ensemble_drum_meter_confidence
	global ensemble_piano_meter, ensemble_piano_meter_confidence
	if(ensemble_mode = "piano")
	{
		ensemble_follow_update_runtime_status(nowMs, detail)
		return
	}
	if(nowMs - ensemble_last_status_ms < 800)
		return
	ensemble_last_status_ms := nowMs
	if(ensemble_mode = "drum4" && ensemble_beat_ms > 0)
	{
		if(ensemble_drum_meter >= 2 && ensemble_drum_meter_confidence >= 0.18)
			meterText := (ensemble_drum_meter = 6 ? "6/8" : ensemble_drum_meter "/4")
				. " " Round(ensemble_drum_meter_confidence * 100) "%"
		else
			meterText := detail != "" ? detail : "learning meter"
		statubar_txt("Accompaniment: Drum ASKL | ~"
			. Round(60000 / ensemble_beat_ms) " BPM | " meterText " | F4 Stop")
	}
	else if(ensemble_beat_ms > 0)
		statubar_txt("Accompaniment: " ensemble_mode_name() " | ~"
			. Round(60000 / ensemble_beat_ms) " BPM | F4 Stop")
	else
		statubar_txt("Accompaniment listening: " ensemble_mode_name() " | F4 Stop")
}

ensemble_vtable(interfacePtr, index)
{
	return NumGet(NumGet(interfacePtr + 0, 0, "UPtr") + index * A_PtrSize, 0, "UPtr")
}

ensemble_com_release(ByRef interfacePtr)
{
	if(interfacePtr)
	{
		DllCall(ensemble_vtable(interfacePtr, 2), "ptr", interfacePtr, "uint")
		interfacePtr := 0
	}
}

ensemble_hresult(value)
{
	return Format("0x{:08X}", value & 0xFFFFFFFF)
}
