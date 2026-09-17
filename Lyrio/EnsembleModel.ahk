; Local bridge for the causal ONNX melody follower.  The helper is deliberately
; isolated from normal playback: it exists only while F4 piano following runs.

ensemble_model_init()
{
	global ensemble_model_started, ensemble_model_ready, ensemble_model_pid
	global ensemble_model_socket, ensemble_model_wsa_started
	global ensemble_model_port, ensemble_model_token, ensemble_model_start_ms
	global ensemble_model_last_packet_ms, ensemble_model_last_inference_us
	global ensemble_model_packet_count, ensemble_model_event_count
	global ensemble_model_last_event_sequence
	global ensemble_model_error, ensemble_model_host_path, ensemble_model_temp_dir
	global ensemble_model_last_command
	global ensemble_model_job_handle
	global ensemble_model_remote_addr, ensemble_model_remote_valid
	global ensemble_model_fallback_active
	global ensemble_model_session_bpm, ensemble_model_session_bpm_confidence
	global ensemble_model_session_predicted_note
	global ensemble_model_session_prediction_confidence
	global ensemble_model_session_prediction_order
	global ensemble_model_session_learned_events
	global ensemble_model_session_rejected_events
	global ensemble_model_session_repeat_hits
	global ensemble_model_session_cluster_drops
	global ensemble_model_session_rapid_drops
	global ensemble_model_session_separated_events
	global ensemble_model_session_hold_ms, ensemble_model_session_prior_applied
	global ensemble_model_candidate_text, ensemble_model_decision_margin
	global ensemble_model_decision_source, ensemble_model_gate_drop_count
	global ensemble_model_score_prior_count
	global ensemble_model_last_guide_ms, ensemble_model_last_guide_note
	global ensemble_model_last_guide_confidence

	ensemble_model_started := 0
	ensemble_model_ready := 0
	ensemble_model_pid := 0
	ensemble_model_socket := 0
	ensemble_model_wsa_started := 0
	ensemble_model_port := 0
	ensemble_model_token := ""
	ensemble_model_start_ms := 0.0
	ensemble_model_last_packet_ms := 0.0
	ensemble_model_last_inference_us := 0.0
	ensemble_model_packet_count := 0
	ensemble_model_event_count := 0
	ensemble_model_last_event_sequence := 0
	ensemble_model_error := ""
	ensemble_model_host_path := ""
	ensemble_model_temp_dir := ""
	ensemble_model_last_command := ""
	ensemble_model_job_handle := 0
	VarSetCapacity(ensemble_model_remote_addr, 16, 0)
	ensemble_model_remote_valid := 0
	ensemble_model_fallback_active := 0
	ensemble_model_candidate_text := "-"
	ensemble_model_decision_margin := 0.0
	ensemble_model_decision_source := 0
	ensemble_model_gate_drop_count := 0
	ensemble_model_score_prior_count := 0
	ensemble_model_last_guide_ms := 0.0
	ensemble_model_last_guide_note := -2
	ensemble_model_last_guide_confidence := 0.0
	ensemble_model_reset_session_metrics()
}

ensemble_model_reset_session_metrics()
{
	global ensemble_model_session_bpm, ensemble_model_session_bpm_confidence
	global ensemble_model_session_predicted_note
	global ensemble_model_session_prediction_confidence
	global ensemble_model_session_prediction_order
	global ensemble_model_session_learned_events
	global ensemble_model_session_rejected_events
	global ensemble_model_session_repeat_hits
	global ensemble_model_session_cluster_drops
	global ensemble_model_session_rapid_drops
	global ensemble_model_session_separated_events
	global ensemble_model_session_hold_ms, ensemble_model_session_prior_applied
	global ensemble_model_event_count, ensemble_model_last_event_sequence
	global ensemble_model_candidate_text, ensemble_model_decision_margin
	global ensemble_model_decision_source, ensemble_model_gate_drop_count
	global ensemble_model_score_prior_count
	global ensemble_model_last_guide_ms, ensemble_model_last_guide_note
	global ensemble_model_last_guide_confidence

	ensemble_model_session_bpm := 0.0
	ensemble_model_session_bpm_confidence := 0.0
	ensemble_model_session_predicted_note := -1
	ensemble_model_session_prediction_confidence := 0.0
	ensemble_model_session_prediction_order := 0
	ensemble_model_session_learned_events := 0
	ensemble_model_session_rejected_events := 0
	ensemble_model_session_repeat_hits := 0
	ensemble_model_session_cluster_drops := 0
	ensemble_model_session_rapid_drops := 0
	ensemble_model_session_separated_events := 0
	ensemble_model_session_hold_ms := 210.0
	ensemble_model_session_prior_applied := 0
	ensemble_model_candidate_text := "-"
	ensemble_model_decision_margin := 0.0
	ensemble_model_decision_source := 0
	ensemble_model_gate_drop_count := 0
	ensemble_model_score_prior_count := 0
	ensemble_model_last_guide_ms := 0.0
	ensemble_model_last_guide_note := -2
	ensemble_model_last_guide_confidence := 0.0
	ensemble_model_event_count := 0
	ensemble_model_last_event_sequence := 0
	ensemble_model_reset_audio_metrics()
}

ensemble_model_reset_audio_metrics()
{
	global ensemble_model_audio_status_ms, ensemble_model_audio_progress_ms
	global ensemble_model_audio_signal_ms, ensemble_model_audio_rms_known
	global ensemble_model_audio_rms, ensemble_model_capture_packets
	global ensemble_model_audio_frames, ensemble_model_event_packet_count
	global ensemble_model_echo_probe_known, ensemble_model_echo_probe_deferred
	global ensemble_model_echo_probe_dropped

	ensemble_model_audio_status_ms := 0.0
	ensemble_model_audio_progress_ms := 0.0
	ensemble_model_audio_signal_ms := 0.0
	ensemble_model_audio_rms_known := 0
	ensemble_model_audio_rms := 0.0
	ensemble_model_capture_packets := 0
	ensemble_model_audio_frames := 0
	ensemble_model_event_packet_count := 0
	ensemble_model_echo_probe_known := 0
	ensemble_model_echo_probe_deferred := 0
	ensemble_model_echo_probe_dropped := 0
}

ensemble_model_receive_status(fields, nowMs)
{
	global ensemble_model_audio_status_ms, ensemble_model_audio_progress_ms
	global ensemble_model_audio_signal_ms, ensemble_model_audio_rms_known
	global ensemble_model_audio_rms, ensemble_model_capture_packets
	global ensemble_model_audio_frames, ensemble_model_last_inference_us
	global ensemble_io_packet_count
	global ensemble_model_echo_probe_known, ensemble_model_echo_probe_deferred
	global ensemble_model_echo_probe_dropped

	if(fields.Length() < 6 || !RegExMatch(fields[4], "^\d+$")
	|| !RegExMatch(fields[5], "^\d+$") || !RegExMatch(fields[6], "^\d+$"))
		return 0
	packets := fields[4] + 0
	frames := fields[5] + 0
	if(packets > ensemble_model_capture_packets || frames > ensemble_model_audio_frames)
		ensemble_model_audio_progress_ms := nowMs
	ensemble_model_capture_packets := packets
	ensemble_model_audio_frames := frames
	ensemble_io_packet_count := packets
	ensemble_model_last_inference_us := fields[6] + 0
	ensemble_model_audio_status_ms := nowMs
	; These optional counters describe decisions supported by an actual acoustic
	; probe, distinct from a fully matched waveform or merely attempted keys.
	ensemble_model_echo_probe_known := fields.Length() >= 13
		&& RegExMatch(fields[12], "^\d+$") && RegExMatch(fields[13], "^\d+$")
	probeDetails := ""
	if(ensemble_model_echo_probe_known)
	{
		ensemble_model_echo_probe_deferred := fields[12] + 0
		ensemble_model_echo_probe_dropped := fields[13] + 0
		probeDetails := " probeDeferred " ensemble_model_echo_probe_deferred
			. " probeDropped " ensemble_model_echo_probe_dropped
	}
	; Legacy STATUS messages have no level measurement. Missing RMS is unknown,
	; never evidence that the endpoint is silent. RMS is the interval peak,
	; so it must not be reported as a count of individual signal packets.
	ensemble_model_audio_rms_known := fields.Length() >= 11
		&& RegExMatch(fields[7], "^\d+$")
	if(ensemble_model_audio_rms_known)
	{
		ensemble_model_audio_rms := (fields[7] + 0.0) / 1000000.0
		if(ensemble_model_audio_rms > 0.00001)
			ensemble_model_audio_signal_ms := nowMs
		log_write("F4 reference | rms " Round(ensemble_model_audio_rms, 5)
			. " frames " frames " timing " fields[8] " dropped " fields[9]
			. " matched " fields[10] " unmatched " fields[11] . probeDetails)
	}
	return 1
}

ensemble_model_audio_diagnostic(nowMs)
{
	global ensemble_model_ready, ensemble_model_audio_status_ms
	global ensemble_model_audio_progress_ms, ensemble_model_audio_signal_ms
	global ensemble_model_audio_rms_known, ensemble_model_event_count

	if(!ensemble_model_ready)
		return ""
	if(!ensemble_model_audio_status_ms || nowMs - ensemble_model_audio_status_ms > 5000.0)
		return "AUDIO STATUS UNAVAILABLE: waiting for runtime telemetry"
	if(!ensemble_model_audio_progress_ms || nowMs - ensemble_model_audio_progress_ms > 5000.0)
		return "NO AUDIO INPUT: no capture packets"
	if(!ensemble_model_audio_rms_known)
		return ""
	if(!ensemble_model_audio_signal_ms || nowMs - ensemble_model_audio_signal_ms > 5000.0)
		return "NO AUDIO INPUT: selected endpoint is silent"
	if(!ensemble_model_event_count)
		return "AUDIO RECEIVED: waiting for a recognizable melody"
	return ""
}

ensemble_model_audio_summary(nowMs)
{
	global ensemble_model_audio_status_ms, ensemble_model_audio_progress_ms
	global ensemble_model_audio_signal_ms, ensemble_model_audio_rms_known
	global ensemble_model_audio_rms, ensemble_model_capture_packets
	global ensemble_model_audio_frames, ensemble_model_event_packet_count
	global ensemble_model_echo_probe_known, ensemble_model_echo_probe_deferred
	global ensemble_model_echo_probe_dropped

	return " audioRms " (ensemble_model_audio_rms_known ? Round(ensemble_model_audio_rms, 6) : "unknown")
		. " audioStatusAge " (ensemble_model_audio_status_ms ? Round(nowMs - ensemble_model_audio_status_ms) : -1) "ms"
		. " captureAge " (ensemble_model_audio_progress_ms ? Round(nowMs - ensemble_model_audio_progress_ms) : -1) "ms"
		. " signalAge " (ensemble_model_audio_signal_ms ? Round(nowMs - ensemble_model_audio_signal_ms) : -1) "ms"
		. " capturePackets " ensemble_model_capture_packets
		. " modelFrames " ensemble_model_audio_frames
		. " eventPackets " ensemble_model_event_packet_count
		. " probeDeferred " (ensemble_model_echo_probe_known ? ensemble_model_echo_probe_deferred : "unknown")
		. " probeDropped " (ensemble_model_echo_probe_known ? ensemble_model_echo_probe_dropped : "unknown")
}

ensemble_model_session_summary()
{
	global ensemble_model_session_bpm, ensemble_model_session_bpm_confidence
	global ensemble_model_session_learned_events
	global ensemble_model_session_rejected_events
	global ensemble_model_session_repeat_hits
	global ensemble_model_session_cluster_drops
	global ensemble_model_session_rapid_drops
	global ensemble_model_session_separated_events
	global ensemble_model_score_prior_count
	return "Session BPM " Round(ensemble_model_session_bpm)
		. " (" Round(ensemble_model_session_bpm_confidence * 100) "%)"
		. " | learned " ensemble_model_session_learned_events
		. " rejected " ensemble_model_session_rejected_events
		. " repeats " ensemble_model_session_repeat_hits
		. " clustered " ensemble_model_session_cluster_drops
		. " rapidDrop " ensemble_model_session_rapid_drops
		. " fastBypass " ensemble_model_session_separated_events
		. " scorePrior " ensemble_model_score_prior_count
}

ensemble_model_instrument_cli()
{
	global ensemble_follow_instrument
	if(ensemble_follow_instrument = "leaping")
		return "LeapingSpiritPiano"
	if(ensemble_follow_instrument = "lyre")
		return "Lyre"
	return "HarmonicKey"
}

ensemble_model_process_id()
{
	return DllCall("GetCurrentProcessId", "UInt")
}

ensemble_model_instrument_label()
{
	global ensemble_follow_instrument
	if(ensemble_follow_instrument = "leaping")
		return "Leaping Spirit Piano"
	if(ensemble_follow_instrument = "lyre")
		return "Windsong Lyre"
	return "Harmonic Key"
}

ensemble_model_expected_index()
{
	global ensemble_follow_instrument
	return ensemble_follow_instrument = "leaping" ? 1
		: (ensemble_follow_instrument = "lyre" ? 2 : 0)
}

ensemble_model_prepare_host()
{
	global ensemble_model_host_path, ensemble_model_temp_dir, ensemble_model_error
	global ensemble_model_launch_prefix, ensemble_model_working_dir
	ensemble_model_launch_prefix := ""
	ensemble_model_working_dir := ""
	; Explicit source arguments remain supported; ordinary launches use the
	; same packaged reference engine and saved calibration in source/release.
	if(!A_IsCompiled)
	{
		reference := ensemble_model_reference_options(A_Args)
		if(reference.error != "")
		{
			ensemble_model_error := reference.error
			return 0
		}
		if(reference.enabled)
		{
			manifest := A_ScriptDir "\follower_runtime\models\manifest.json"
			if(!FileExist(reference.python) || !FileExist(reference.bank) || !FileExist(manifest))
			{
				ensemble_model_error := "experimental follower input is missing"
				return 0
			}
			if(reference.calibration != "" && !FileExist(reference.calibration))
			{
				ensemble_model_error := "own calibration profile is missing"
				return 0
			}
			ensemble_model_host_path := reference.python
			ensemble_model_temp_dir := ""
			ensemble_model_working_dir := A_ScriptDir "\.."
			ensemble_model_launch_prefix := " -m tools.follower_ml.runtime --manifest """ manifest """"
				. " --template-bank """ reference.bank """"
			if(reference.own != "")
				ensemble_model_launch_prefix .= " --self-instrument " reference.own
			if(reference.calibration != "")
				ensemble_model_launch_prefix .= " --self-calibration """ reference.calibration """"
			if(reference.joint)
				ensemble_model_launch_prefix .= " --joint-calibrated-echo"
			return 1
		}
	}
	ensemble_model_temp_dir := ""
	ensemble_model_host_path := f4_packaged_host()
	if(ensemble_model_host_path="")
	{
		ensemble_model_error := "F4 runtime component is missing"
		return 0
	}
	ensemble_model_launch_prefix := f4_calibration_launch_flags()
	ensemble_model_working_dir := A_ScriptDir
	return 1
}

ensemble_model_reference_options(parameters)
{
	options := {enabled:0, python:"", bank:"", own:"", calibration:"", joint:0, error:""}
	for _, parameter in parameters
	{
		if(InStr(parameter, "--f4-reference-python=") = 1)
		{
			options.python := SubStr(parameter, StrLen("--f4-reference-python=") + 1)
			options.enabled := 1
		}
		else if(InStr(parameter, "--f4-reference-bank=") = 1)
		{
			options.bank := SubStr(parameter, StrLen("--f4-reference-bank=") + 1)
			options.enabled := 1
		}
		else if(InStr(parameter, "--f4-self-instrument=") = 1)
		{
			options.own := SubStr(parameter, StrLen("--f4-self-instrument=") + 1)
			options.enabled := 1
		}
		else if(InStr(parameter, "--f4-self-calibration=") = 1)
		{
			options.calibration := SubStr(parameter, StrLen("--f4-self-calibration=") + 1)
			options.enabled := 1
		}
		else if(parameter = "--f4-joint-calibrated-echo")
		{
			options.joint := 1
			options.enabled := 1
		}
	}
	if(!options.enabled)
		return options
	if(options.python = "" || options.bank = "")
		options.error := "experimental follower requires Python and template bank"
	else if(options.own = "HarmonicKey")
		options.own := "HarmonicKey"
	else if(options.own = "LeapingSpiritPiano")
		options.own := "LeapingSpiritPiano"
	else if(options.own = "Lyre")
		options.own := "Lyre"
	else if(options.own != "")
		options.error := "unknown own instrument for experimental follower"
	if(options.joint && options.calibration = "" && options.error = "")
		options.error := "joint timing requires an own calibration profile"
	return options
}

ensemble_model_reference_options_self_test()
{
	base := ["--f4-reference-python=C:\Program Files\Python\python.exe"
		, "--f4-reference-bank=D:\test bank\samples.npz"]
	normal := ensemble_model_reference_options(["--unrelated"])
	same := ensemble_model_reference_options(base)
	if(normal.enabled || normal.error != "" || !same.enabled || same.error != ""
	|| same.python != "C:\Program Files\Python\python.exe"
	|| same.bank != "D:\test bank\samples.npz" || same.own != "")
		return 0
	for _, instrument in ["HarmonicKey", "LeapingSpiritPiano", "Lyre"]
	{
		parameters := base.Clone()
		parameters.Push("--f4-self-instrument=" instrument)
		choice := ensemble_model_reference_options(parameters)
		if(choice.error != "" || choice.own != instrument)
			return 0
	}
	if(ensemble_model_reference_options([base[1]]).error = ""
	|| ensemble_model_reference_options(["--f4-reference-python="]).error = "")
		return 0
	invalid := base.Clone()
	invalid.Push("--f4-self-instrument=unknown")
	profileArgs := base.Clone()
	profileArgs.Push("--f4-self-calibration=D:\own sound\profile.json")
	profile := ensemble_model_reference_options(profileArgs)
	jointArgs := profileArgs.Clone()
	jointArgs.Push("--f4-joint-calibrated-echo")
	joint := ensemble_model_reference_options(jointArgs)
	missingProfile := base.Clone()
	missingProfile.Push("--f4-joint-calibrated-echo")
	return ensemble_model_reference_options(invalid).error != ""
		&& profile.error = "" && profile.calibration = "D:\own sound\profile.json"
		&& !profile.joint && joint.joint && joint.error = ""
		&& ensemble_model_reference_options(missingProfile).error != ""
}

ensemble_model_open_socket()
{
	global ensemble_model_socket, ensemble_model_wsa_started
	global ensemble_model_error
	VarSetCapacity(wsaData, 512, 0)
	if(DllCall("Ws2_32\WSAStartup", "UShort", 0x0202, "Ptr", &wsaData, "Int") != 0)
	{
		ensemble_model_error := "WSAStartup failed"
		return 0
	}
	ensemble_model_wsa_started := 1
	ensemble_model_socket := DllCall("Ws2_32\socket"
		, "Int", 2, "Int", 2, "Int", 17, "Ptr")
	if(ensemble_model_socket = -1 || !ensemble_model_socket)
	{
		ensemble_model_error := "UDP socket failed"
		return 0
	}
	nonBlocking := 1
	if(DllCall("Ws2_32\ioctlsocket", "Ptr", ensemble_model_socket
		, "UInt", 0x8004667E, "UIntP", nonBlocking, "Int") != 0)
	{
		ensemble_model_error := "UDP nonblocking mode failed"
		return 0
	}
	basePort := 47000 + Mod(ensemble_model_process_id() * 17 + A_TickCount, 12000)
	bound := 0
	Loop, 32
	{
		port := basePort + A_Index - 1
		if(port > 65530)
			port := 47000 + A_Index - 1
		VarSetCapacity(localAddress, 16, 0)
		NumPut(2, localAddress, 0, "UShort")
		NumPut(DllCall("Ws2_32\htons", "UShort", port, "UShort")
			, localAddress, 2, "UShort")
		NumPut(DllCall("Ws2_32\inet_addr", "AStr", "127.0.0.1", "UInt")
			, localAddress, 4, "UInt")
		if(DllCall("Ws2_32\bind", "Ptr", ensemble_model_socket
			, "Ptr", &localAddress, "Int", 16, "Int") = 0)
		{
			bound := 1
			break
		}
	}
	if(!bound)
	{
		ensemble_model_error := "UDP bind failed"
		return 0
	}
	return port
}

ensemble_model_start()
{
	global ensemble_model_started, ensemble_model_ready, ensemble_model_pid
	global ensemble_model_port, ensemble_model_token, ensemble_model_start_ms
	global ensemble_model_error, ensemble_model_host_path
	global ensemble_model_remote_valid, ensemble_model_fallback_active
	global ensemble_model_last_command
	global ensemble_model_launch_prefix, ensemble_model_working_dir
	global ensemble_model_job_handle

	ensemble_model_stop()
	ensemble_model_reset_session_metrics()
	ensemble_model_error := ""
	ensemble_model_fallback_active := 0
	if(!ensemble_model_prepare_host())
	{
		ensemble_model_stop()
		return 0
	}
	boundPort := ensemble_model_open_socket()
	if(boundPort <= 0)
	{
		ensemble_model_stop()
		return 0
	}
	ensemble_model_port := boundPort
	Random, nonce, 100000, 999999
	ensemble_model_token := ensemble_model_process_id() "-" A_TickCount "-" nonce
	instrument := ensemble_model_instrument_cli()
	command := """" ensemble_model_host_path """" ensemble_model_launch_prefix " --instrument " instrument
		. " --port " ensemble_model_port " --token " ensemble_model_token
        . f4_memory_cli_flags()
	ensemble_model_last_command := command
	if(ensemble_model_launch_prefix != "")
		log_write("F4 reference engine | peer " instrument " | " ensemble_model_launch_prefix)
	Run, % command, % ensemble_model_working_dir, Hide UseErrorLevel, helperPid
	if(ErrorLevel || !helperPid)
	{
		ensemble_model_error := "model runtime did not launch"
		ensemble_model_stop()
		return 0
	}
	ensemble_model_job_handle := f4_own_process_tree(helperPid)
	if(!ensemble_model_job_handle)
	{
		Process, Close, %helperPid%
		ensemble_model_error := "cannot manage F4 process lifetime"
		ensemble_model_stop()
		return 0
	}
	ensemble_model_pid := helperPid
	ensemble_model_started := 1
	ensemble_model_ready := 0
	ensemble_model_remote_valid := 0
	ensemble_model_start_ms := ensemble_clock_now_ms()
	return 1
}

ensemble_model_stop()
{
	global ensemble_model_started, ensemble_model_ready, ensemble_model_pid
	global ensemble_model_socket, ensemble_model_wsa_started
	global ensemble_model_remote_valid, ensemble_model_host_path
	global ensemble_model_temp_dir
	global ensemble_model_job_handle
	if(ensemble_model_job_handle)
	{
		f4_close_process_tree(ensemble_model_job_handle)
		ensemble_model_job_handle := 0
	}

	if(ensemble_model_pid)
	{
		Process, Exist, % ensemble_model_pid
		if(ErrorLevel = ensemble_model_pid)
		{
			Process, Close, % ensemble_model_pid
			Process, WaitClose, % ensemble_model_pid, 1
		}
	}
	ensemble_model_pid := 0
	if(ensemble_model_socket && ensemble_model_socket != -1)
		DllCall("Ws2_32\closesocket", "Ptr", ensemble_model_socket, "Int")
	ensemble_model_socket := 0
	if(ensemble_model_wsa_started)
		DllCall("Ws2_32\WSACleanup", "Int")
	ensemble_model_wsa_started := 0
	ensemble_model_started := 0
	ensemble_model_ready := 0
	ensemble_model_remote_valid := 0
	if(A_IsCompiled && ensemble_model_host_path != "" && ensemble_model_temp_dir != "")
	{
		FileDelete, % ensemble_model_host_path
		if(ensemble_model_temp_dir != "")
			FileRemoveDir, % ensemble_model_temp_dir
	}
	ensemble_model_host_path := ""
	ensemble_model_temp_dir := ""
}

ensemble_model_copy_remote(ByRef sourceAddress)
{
	global ensemble_model_remote_addr, ensemble_model_remote_valid
	VarSetCapacity(ensemble_model_remote_addr, 16, 0)
	DllCall("RtlMoveMemory", "Ptr", &ensemble_model_remote_addr
		, "Ptr", &sourceAddress, "UPtr", 16)
	ensemble_model_remote_valid := 1
}

ensemble_model_poll(nowMs := 0)
{
	global ensemble_model_started, ensemble_model_ready, ensemble_model_socket
	global ensemble_model_token, ensemble_model_start_ms, ensemble_model_error
	global ensemble_model_last_packet_ms, ensemble_model_packet_count
	global ensemble_model_last_inference_us
	global ensemble_io_last_packet_ms, ensemble_io_packet_count
	if(!ensemble_model_started || !ensemble_model_socket)
		return 0
	if(nowMs <= 0)
		nowMs := ensemble_clock_now_ms()
	Loop, 48
	{
		VarSetCapacity(buffer, 4096, 0)
		VarSetCapacity(sourceAddress, 16, 0)
		sourceLength := 16
		received := DllCall("Ws2_32\recvfrom", "Ptr", ensemble_model_socket
			, "Ptr", &buffer, "Int", 4095, "Int", 0
			, "Ptr", &sourceAddress, "IntP", sourceLength, "Int")
		if(received = -1)
		{
			errorCode := DllCall("Ws2_32\WSAGetLastError", "Int")
			if(errorCode = 10035)
				break
			ensemble_model_error := "UDP receive " errorCode
			break
		}
		if(received <= 0)
			break
		payload := StrGet(&buffer, received, "UTF-8")
		fields := StrSplit(payload, "|")
		if(fields.Length() < 3 || fields[1] != "DML1"
		|| fields[2] != ensemble_model_token)
			continue
		ensemble_model_copy_remote(sourceAddress)
		ensemble_model_last_packet_ms := nowMs
		ensemble_model_packet_count += 1
		ensemble_io_last_packet_ms := nowMs
		ensemble_io_packet_count += 1
		kind := fields[3]
		if(kind = "READY" && fields.Length() >= 6)
		{
			if((fields[4] + 0) != ensemble_model_expected_index())
				ensemble_model_error := "model instrument mismatch"
			else
				ensemble_model_ready := 1
		}
		else if(kind = "EVENT" && fields.Length() >= 11 && ensemble_model_ready)
			ensemble_model_receive_event(fields, nowMs)
		else if(kind = "MEMORY" || kind = "FORECAST" || kind = "RENDER" || kind = "CANCEL")
            f4_memory_receive(fields,nowMs)
		else if(kind = "DROP" && fields.Length() >= 8 && ensemble_model_ready)
		{
			dropNote := fields[5] + 0
			dropKey := ensemble_piano_key_for_note(dropNote)
			StringUpper, dropKey, dropKey
			log_write("F4 TRACE decoderDrop | reason " fields[4]
				. " note " dropNote " key " dropKey
				. " score " Round((fields[6] + 0.0) / 1000.0, 3)
				. " attack " Round((fields[7] + 0.0) / 1000.0, 3)
				. " frame " (fields[8] + 0))
		}
		else if(kind = "STATUS" && fields.Length() >= 6)
			ensemble_model_receive_status(fields, nowMs)
		else if(kind = "ERROR")
			ensemble_model_error := "model runtime reported an error"
	}
	if(ensemble_model_error != "")
	{
		ensemble_model_fallback(ensemble_model_error)
		return 0
	}
	if(!ensemble_model_ready && nowMs - ensemble_model_start_ms > 12000.0)
	{
		ensemble_model_fallback("model startup timeout")
		return 0
	}
	if(ensemble_model_ready)
    {
        f4_memory_send_control(nowMs)
		ensemble_model_send_guide(nowMs)
    }
	return ensemble_model_ready
}

ensemble_model_receive_event(fields, nowMs)
{
	global ensemble_model_event_count, ensemble_model_last_inference_us
	global ensemble_model_event_packet_count
	global ensemble_model_last_event_sequence
	global ensemble_io_last_signal_ms, ensemble_io_last_audio_ms
	global ensemble_io_signal_packet_count
	global ensemble_model_session_bpm, ensemble_model_session_bpm_confidence
	global ensemble_model_session_predicted_note
	global ensemble_model_session_prediction_confidence
	global ensemble_model_session_prediction_order
	global ensemble_model_session_learned_events
	global ensemble_model_session_rejected_events
	global ensemble_model_session_repeat_hits
	global ensemble_model_session_cluster_drops
	global ensemble_model_session_rapid_drops
	global ensemble_model_session_separated_events
	global ensemble_model_session_hold_ms, ensemble_model_session_prior_applied
	global ensemble_model_candidate_text, ensemble_model_decision_margin
	global ensemble_model_decision_source, ensemble_model_gate_drop_count
	global ensemble_model_score_prior_count
	ensemble_model_event_packet_count += 1
	sequence := fields[4] + 0
	if(sequence <= ensemble_model_last_event_sequence)
		return 0
	ensemble_model_last_event_sequence := sequence
	captureMs := fields[5] + 0.0
	noteMask := fields[7] + 0
	melodyNote := fields[8] + 0
	confidence := Min(1.0, Max(0.0, (fields[9] + 0.0) / 1000.0))
	attack := Min(1.0, Max(0.0, (fields[10] + 0.0) / 1000.0))
	ensemble_model_last_inference_us := fields[11] + 0
	if(fields.Length() >= 22)
	{
		ensemble_model_session_bpm := Max(0.0, (fields[12] + 0.0) / 10.0)
		ensemble_model_session_bpm_confidence := Min(1.0
			, Max(0.0, (fields[13] + 0.0) / 1000.0))
		ensemble_model_session_predicted_note := fields[14] + 0
		ensemble_model_session_prediction_confidence := Min(1.0
			, Max(0.0, (fields[15] + 0.0) / 1000.0))
		ensemble_model_session_prediction_order := Max(0, fields[16] + 0)
		ensemble_model_session_learned_events := Max(0, fields[17] + 0)
		ensemble_model_session_rejected_events := Max(0, fields[18] + 0)
		ensemble_model_session_repeat_hits := Max(0, fields[19] + 0)
		ensemble_model_session_cluster_drops := Max(0, fields[20] + 0)
		ensemble_model_session_hold_ms := Min(520.0
			, Max(75.0, fields[21] + 0.0))
		ensemble_model_session_prior_applied := fields[22] + 0 ? 1 : 0
	}
	candidateMask := noteMask
	candidateNotes := Array()
	candidateScores := Array()
	decisionMargin := 1.0
	decisionSource := 0
	if(fields.Length() >= 27)
	{
		candidateMask := fields[23] + 0
		if(fields[24] != "")
		{
			For _, value in StrSplit(fields[24], ",")
			{
				noteValue := value + 0
				if(noteValue >= 0 && noteValue <= 20)
					candidateNotes.Push(noteValue)
			}
		}
		if(fields[25] != "")
		{
			For _, value in StrSplit(fields[25], ",")
				candidateScores.Push(Min(1.0, Max(0.0, (value + 0.0) / 1000.0)))
		}
		decisionMargin := Min(1.0, Max(0.0, (fields[26] + 0.0) / 1000.0))
		decisionSource := Min(3, Max(0, fields[27] + 0))
	}
	if(fields.Length() >= 29)
	{
		ensemble_model_session_rapid_drops := Max(0, fields[28] + 0)
		ensemble_model_session_separated_events := Max(0, fields[29] + 0)
	}
	if(noteMask <= 0 || melodyNote < 0 || melodyNote > 20)
		return 0
	if(captureMs <= 0 || Abs(nowMs - captureMs) > 2000.0)
		captureMs := nowMs
	; The training target deliberately waits for 20 ms of causal attack evidence.
	; Preserve the acoustic onset time for TXT tempo alignment and latency reports.
	onsetMs := captureMs - 20.0
	selected := Array()
	Loop, 21
	{
		noteIndex := A_Index - 1
		if(noteMask & (1 << noteIndex))
			selected.Push(noteIndex)
	}
	if(selected.Length() < 1)
		return 0
	if(candidateNotes.Length() < 1)
	{
		For _, noteIndex in selected
		{
			candidateNotes.Push(noteIndex)
			candidateScores.Push(confidence)
		}
	}
	candidateText := ""
	For index, noteIndex in candidateNotes
	{
		keyText := ensemble_piano_key_for_note(noteIndex)
		StringUpper, keyText, keyText
		candidateScore := index <= candidateScores.Length()
			? Round(candidateScores[index] * 100) : 0
		candidateText .= (candidateText = "" ? "" : ",") keyText candidateScore
	}
	ensemble_model_candidate_text := candidateText != "" ? candidateText : "-"
	ensemble_model_decision_margin := decisionMargin
	ensemble_model_decision_source := decisionSource
	sessionGuided := decisionSource = 2
		&& ensemble_model_session_prediction_confidence >= 0.40
		&& ensemble_model_session_prediction_order >= 2
	scoreGuided := decisionSource = 3
	if(scoreGuided)
		ensemble_model_score_prior_count += 1
	; The decoder already requires attack*pitch >= the model's 0.50 onset
	; threshold. Requiring attack >= 0.56 again discarded legitimate soft notes;
	; retain the pitch floor and let an untrusted event use the bounded 8 ms
	; confirmation path instead of silently losing it here.
	modelAcceptable := attack >= 0.50
		&& (confidence >= 0.44 || (sessionGuided && confidence >= 0.34)
			|| (scoreGuided && attack >= 0.72 && confidence >= 0.34))
	if(!modelAcceptable)
	{
		ensemble_model_gate_drop_count += 1
		traceKey := ensemble_piano_key_for_note(melodyNote)
		StringUpper, traceKey, traceKey
		log_write("F4 TRACE gateDrop | seq " sequence
			. " note " melodyNote " key " traceKey
			. " score " Round(confidence, 3)
			. " attack " Round(attack, 3)
			. " margin " Round(decisionMargin, 3)
			. " source " decisionSource
			. " cand " ensemble_model_candidate_text)
		return 0
	}
	modelTrusted := attack >= 0.64
		&& ((confidence >= 0.57
			&& (candidateNotes.Length() = 1 || decisionMargin >= 0.045))
			|| (sessionGuided && confidence >= 0.40 && decisionMargin >= 0.040))
	; Keep the model score calibrated. Previous releases clamped every event to
	; at least 86%, which made uncertain guesses indistinguishable from evidence.
	modelScore := confidence
	match := {"reliable":1, "note":melodyNote, "bestNote":melodyNote
		, "score":modelScore, "margin":decisionMargin
		, "singleLike":selected.Length() = 1
		, "polyphonicEvidence":selected.Length() > 1
		, "selected":selected, "instrument":ensemble_model_instrument_cli()
		, "candidateMask":candidateMask, "candidateNotes":candidateNotes
		, "candidateScores":candidateScores
		, "modelTrusted":modelTrusted, "modelAcceptable":modelAcceptable
		, "modelDecisionMargin":decisionMargin
		, "modelDecisionSource":decisionSource, "modelSequence":sequence
		, "modelConfidence":confidence, "modelAttack":attack
		, "sessionBpm":ensemble_model_session_bpm
		, "sessionBpmConfidence":ensemble_model_session_bpm_confidence
		, "sessionPredictedNote":ensemble_model_session_predicted_note
		, "sessionPredictionConfidence":ensemble_model_session_prediction_confidence
		, "sessionPredictionOrder":ensemble_model_session_prediction_order
		, "sessionLearnedEvents":ensemble_model_session_learned_events
		, "sessionRepeatHits":ensemble_model_session_repeat_hits
		, "sessionClusterDrops":ensemble_model_session_cluster_drops
		, "sessionRapidDrops":ensemble_model_session_rapid_drops
		, "sessionSeparatedEvents":ensemble_model_session_separated_events
		, "sessionHoldMs":ensemble_model_session_hold_ms
		, "sessionPriorApplied":ensemble_model_session_prior_applied
		, "scorePriorApplied":scoreGuided}
	accepted := ensemble_follow_model_event(onsetMs, match, Max(0.2, attack))
	if(accepted)
	{
        f4_memory_accept_event(sequence,onsetMs,melodyNote,nowMs)
		ensemble_model_event_count += 1
		ensemble_io_last_signal_ms := nowMs
		ensemble_io_last_audio_ms := nowMs
		ensemble_io_signal_packet_count += 1
	}
	return accepted
}

ensemble_model_send_guide(nowMs := 0)
{
	global ensemble_model_started, ensemble_model_ready, ensemble_model_socket
	global ensemble_model_remote_addr, ensemble_model_remote_valid
	global ensemble_model_token
	global ensemble_score_ready, ensemble_follow_state
	global ensemble_follow_confidence, ensemble_follow_last_observation_score
	global ensemble_follow_anchor_live_ms
	global ensemble_model_last_guide_ms, ensemble_model_last_guide_note
	global ensemble_model_last_guide_confidence
	if(!ensemble_model_started || !ensemble_model_ready
	|| !ensemble_model_socket || !ensemble_model_remote_valid)
		return 0
	if(nowMs <= 0)
		nowMs := ensemble_clock_now_ms()
	guideNote := -1
	guideConfidence := 0.0
	guideGroupTime := -1.0
	guideUsable := ensemble_follow_uses_loaded_score() && ensemble_score_ready
		&& (ensemble_follow_state = "locked"
			|| ensemble_follow_state = "degraded")
		&& ensemble_follow_confidence >= 0.64
		&& ensemble_follow_last_observation_score >= 0.60
		&& ensemble_follow_anchor_live_ms > 0
		&& nowMs - ensemble_follow_anchor_live_ms <= 1200.0
	if(guideUsable)
	{
		expectedNote := -1
		expectedGroupTime := -1.0
		if(ensemble_follow_voice_a_due(nowMs, expectedNote, expectedGroupTime))
		{
			guideNote := expectedNote
			guideConfidence := ensemble_follow_confidence
			guideGroupTime := expectedGroupTime
		}
	}
	confidenceMilli := Round(Min(1.0, Max(0.0, guideConfidence)) * 1000)
	changed := guideNote != ensemble_model_last_guide_note
		|| Abs(guideConfidence - ensemble_model_last_guide_confidence) >= 0.04
	if(!changed && nowMs - ensemble_model_last_guide_ms < 24.0)
		return 0
	payload := "DML1|" ensemble_model_token "|GUIDE|" guideNote
		. "|" confidenceMilli "|80|" Round(guideGroupTime)
	VarSetCapacity(data, (StrLen(payload) + 1) * 4, 0)
	byteCount := StrPut(payload, &data, "UTF-8") - 1
	sent := DllCall("Ws2_32\sendto", "Ptr", ensemble_model_socket
		, "Ptr", &data, "Int", byteCount, "Int", 0
		, "Ptr", &ensemble_model_remote_addr, "Int", 16, "Int")
	if(sent = byteCount)
	{
		ensemble_model_last_guide_ms := nowMs
		ensemble_model_last_guide_note := guideNote
		ensemble_model_last_guide_confidence := guideConfidence
		return 1
	}
	return 0
}

ensemble_model_note_sent(noteIndex, durationMs, modelSequence := -1)
{
	global ensemble_model_started, ensemble_model_ready, ensemble_model_socket
	global ensemble_model_remote_addr, ensemble_model_remote_valid
	global ensemble_model_token
	if(!ensemble_model_started || !ensemble_model_ready
	|| !ensemble_model_socket || !ensemble_model_remote_valid
	|| noteIndex < 0 || noteIndex > 20)
		return 0
    sentMs := ensemble_clock_now_ms()
    f4_memory_output_sent(modelSequence,noteIndex,sentMs)
	payload := "DML1|" ensemble_model_token "|PLAY|" Round(noteIndex)
		. "|" Round(Min(650.0, Max(40.0, durationMs)))
		. "|" Round(modelSequence)
		. "|" Round(sentMs, 3)
	VarSetCapacity(data, (StrLen(payload) + 1) * 4, 0)
	byteCount := StrPut(payload, &data, "UTF-8") - 1
	sent := DllCall("Ws2_32\sendto", "Ptr", ensemble_model_socket
		, "Ptr", &data, "Int", byteCount, "Int", 0
		, "Ptr", &ensemble_model_remote_addr, "Int", 16, "Int")
	return sent = byteCount
}

ensemble_model_fallback(reason)
{
	global ensemble_active, ensemble_mode, ensemble_audio_last_error
	global ensemble_model_fallback_active
	global f4_cal
	if(ensemble_model_fallback_active)
		return 0
	ensemble_model_fallback_active := 1
	log_write("F4 model fallback | " reason)
	ensemble_model_stop()
	if(IsObject(f4_cal))
	{
		if(ensemble_active)
			ensemble_stop("F4 reference engine failed")
		f4_calibration_notice("F4 已停止，请检查校准或诊断记录", reason)
		return 0
	}
	if(ensemble_active && ensemble_mode = "piano" && ensemble_audio_open())
	{
		statubar_txt("Model unavailable; using legacy live follower | F4 Stop")
		return 1
	}
	if(ensemble_active)
		ensemble_stop("audio model failed")
	return 0
}

ensemble_model_bridge_self_test(timeoutMs := 8000)
{
	global ensemble_follow_instrument, ensemble_model_ready
	global ensemble_model_remote_valid, ensemble_model_last_packet_ms
	global ensemble_model_error, ensemble_model_started, ensemble_model_pid
	global ensemble_model_last_command
	result := {"ok":0, "detail":""}
	ensemble_follow_instrument := "harmonic"
	ensemble_model_init()
	if(!ensemble_model_start())
	{
		result.detail := "start failed"
		return result
	}
	deadline := ensemble_clock_now_ms() + timeoutMs
	while(ensemble_clock_now_ms() < deadline && !ensemble_model_ready)
	{
		ensemble_model_poll(ensemble_clock_now_ms())
		Sleep, 10
	}
	if(ensemble_model_ready && ensemble_model_remote_valid
	&& ensemble_model_last_packet_ms > 0)
	{
		result.ok := ensemble_model_note_sent(7, 78)
		result.detail := result.ok ? "ready and echo command sent" : "echo command failed"
	}
	else
		result.detail := "READY timeout"
			. (ensemble_model_error != "" ? "; " ensemble_model_error : "")
			. "; started=" ensemble_model_started " pid=" ensemble_model_pid
			. "; command=" ensemble_model_last_command
	ensemble_model_stop()
	return result
}
