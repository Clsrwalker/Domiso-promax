; Live melody shadow for the F4 Piano mode. Session/TXT prediction is a bounded
; candidate prior only: a real peer acoustic event is always required to emit.

ensemble_follow_init()
{
	global ensemble_follow_active, ensemble_follow_pending
	global ensemble_follow_score_guided
	global ensemble_follow_start_ms, ensemble_follow_last_scan_ms
	global ensemble_follow_last_detect_ms, ensemble_follow_last_note
	global ensemble_follow_last_instrument, ensemble_follow_last_score
	global ensemble_follow_last_margin, ensemble_follow_last_latency_ms
	global ensemble_follow_last_polyphony
	global ensemble_follow_last_emit_note, ensemble_follow_last_emit_ms
	global ensemble_follow_onset_count, ensemble_follow_match_count
	global ensemble_follow_miss_count, ensemble_follow_echo_drop_count
	global ensemble_follow_octave_echo_drop_count
	global ensemble_follow_gate_armed, ensemble_follow_gate_attack_ms
	global ensemble_follow_gate_peak_energy, ensemble_follow_gate_quiet_since_ms
	global ensemble_follow_gate_rearm_count, ensemble_follow_gate_valley_energy
	global ensemble_follow_gate_probe_ms, ensemble_follow_gate_probe_count
	global ensemble_follow_gate_last_onset_probe
	global ensemble_follow_directional_scan_ms, ensemble_follow_directional_note
	global ensemble_follow_directional_count, ensemble_follow_directional_probe_count
	global ensemble_follow_voice_a_note, ensemble_follow_reference_duration_ms
	global ensemble_follow_guide_corrected
	global ensemble_follow_last_voice_a_group_time
	global ensemble_follow_duplicate_drop_count, ensemble_follow_align_silent_count
	global ensemble_follow_predict_pending, ensemble_follow_predict_chain_count
	global ensemble_follow_predict_max_chain, ensemble_follow_predict_emit_count
	global ensemble_follow_predict_confirm_count, ensemble_follow_predict_miss_count
	global ensemble_follow_predict_cancel_count, ensemble_follow_predict_last_lead_ms
	global ensemble_follow_predict_error_ema, ensemble_follow_predict_error_samples

	ensemble_follow_active := 0
	; Opening a song does not opt the user into score following. The ordinary
	; F4 entry point always starts as live listening, including after a restart.
	ensemble_follow_score_guided := 0
	ensemble_follow_pending := Array()
	ensemble_follow_start_ms := 0.0
	ensemble_follow_last_scan_ms := 0.0
	ensemble_follow_last_detect_ms := 0.0
	ensemble_follow_last_note := -1
	ensemble_follow_last_instrument := ""
	ensemble_follow_last_score := 0.0
	ensemble_follow_last_margin := 0.0
	ensemble_follow_last_polyphony := 0
	ensemble_follow_last_latency_ms := 0.0
	ensemble_follow_last_emit_note := -1
	ensemble_follow_last_emit_ms := 0.0
	ensemble_follow_onset_count := 0
	ensemble_follow_match_count := 0
	ensemble_follow_miss_count := 0
	ensemble_follow_echo_drop_count := 0
	ensemble_follow_octave_echo_drop_count := 0
	ensemble_follow_gate_armed := 1
	ensemble_follow_gate_attack_ms := 0.0
	ensemble_follow_gate_peak_energy := 0.0
	ensemble_follow_gate_quiet_since_ms := 0.0
	ensemble_follow_gate_rearm_count := 0
	ensemble_follow_gate_valley_energy := 0.0
	ensemble_follow_gate_probe_ms := 0.0
	ensemble_follow_gate_probe_count := 0
	ensemble_follow_gate_last_onset_probe := 0
	ensemble_follow_directional_scan_ms := 0.0
	ensemble_follow_directional_note := -1
	ensemble_follow_directional_count := 0
	ensemble_follow_directional_probe_count := 0
	ensemble_follow_voice_a_note := -1
	ensemble_follow_reference_duration_ms := 0.0
	ensemble_follow_guide_corrected := 0
	ensemble_follow_last_voice_a_group_time := -1.0
	ensemble_follow_duplicate_drop_count := 0
	ensemble_follow_align_silent_count := 0
	ensemble_follow_predict_pending := ""
	ensemble_follow_predict_chain_count := 0
	ensemble_follow_predict_max_chain := 2
	ensemble_follow_predict_emit_count := 0
	ensemble_follow_predict_confirm_count := 0
	ensemble_follow_predict_miss_count := 0
	ensemble_follow_predict_cancel_count := 0
	ensemble_follow_predict_last_lead_ms := 0.0
	ensemble_follow_predict_error_ema := 0.0
	ensemble_follow_predict_error_samples := 0
}

ensemble_follow_uses_loaded_score()
{
	global ensemble_follow_score_guided
	; Reserved for explicitly selected guided operation; no ordinary F4 or
	; file-loading path enables it. Score utilities remain independently testable.
	return ensemble_follow_score_guided = 1
}

ensemble_follow_start(nowMs)
{
	global ensemble_follow_active, ensemble_follow_start_ms
	ensemble_follow_init()
	ensemble_follow_active := 1
	ensemble_follow_start_ms := nowMs
	ensemble_score_follow_reset(nowMs)
}

ensemble_follow_stop(nowMs := 0)
{
	global ensemble_follow_active, ensemble_follow_pending
	global ensemble_follow_predict_pending
	ensemble_follow_active := 0
	ensemble_follow_pending := Array()
	ensemble_follow_predict_pending := ""
}

ensemble_follow_reset_observations()
{
	global ensemble_follow_pending, ensemble_follow_last_scan_ms
	global ensemble_pitch_buffer, ensemble_io_analysis_last_ms
	global ensemble_follow_last_detect_ms, ensemble_follow_last_note
	global ensemble_follow_last_instrument, ensemble_follow_last_score
	global ensemble_follow_last_margin, ensemble_follow_last_polyphony
	global ensemble_follow_last_emit_note, ensemble_follow_last_emit_ms
	global ensemble_follow_gate_armed, ensemble_follow_gate_attack_ms
	global ensemble_follow_gate_peak_energy, ensemble_follow_gate_quiet_since_ms
	global ensemble_follow_gate_valley_energy, ensemble_follow_gate_probe_ms
	global ensemble_follow_gate_probe_count, ensemble_follow_gate_last_onset_probe
	global ensemble_follow_directional_scan_ms, ensemble_follow_directional_note
	global ensemble_follow_directional_count, ensemble_follow_directional_probe_count
	global ensemble_follow_voice_a_note, ensemble_follow_reference_duration_ms
	global ensemble_follow_guide_corrected
	global ensemble_follow_last_voice_a_group_time
	global ensemble_follow_duplicate_drop_count, ensemble_follow_align_silent_count
	global ensemble_follow_octave_echo_drop_count
	global ensemble_follow_predict_pending, ensemble_follow_predict_chain_count

	ensemble_follow_pending := Array()
	ensemble_follow_last_scan_ms := 0.0
	ensemble_pitch_buffer := Array()
	ensemble_io_analysis_last_ms := 0.0
	ensemble_follow_last_detect_ms := 0.0
	ensemble_follow_last_note := -1
	ensemble_follow_last_instrument := ""
	ensemble_follow_last_score := 0.0
	ensemble_follow_last_margin := 0.0
	ensemble_follow_last_polyphony := 0
	ensemble_follow_last_emit_note := -1
	ensemble_follow_last_emit_ms := 0.0
	ensemble_follow_gate_armed := 1
	ensemble_follow_gate_attack_ms := 0.0
	ensemble_follow_gate_peak_energy := 0.0
	ensemble_follow_gate_quiet_since_ms := 0.0
	ensemble_follow_gate_valley_energy := 0.0
	ensemble_follow_gate_probe_ms := 0.0
	ensemble_follow_gate_probe_count := 0
	ensemble_follow_gate_last_onset_probe := 0
	ensemble_follow_directional_scan_ms := 0.0
	ensemble_follow_directional_note := -1
	ensemble_follow_directional_count := 0
	ensemble_follow_directional_probe_count := 0
	ensemble_follow_voice_a_note := -1
	ensemble_follow_reference_duration_ms := 0.0
	ensemble_follow_guide_corrected := 0
	ensemble_follow_last_voice_a_group_time := -1.0
	ensemble_follow_duplicate_drop_count := 0
	ensemble_follow_align_silent_count := 0
	ensemble_follow_octave_echo_drop_count := 0
	ensemble_follow_predict_pending := ""
	ensemble_follow_predict_chain_count := 0
	ensemble_score_follow_reset(ensemble_clock_now_ms())
}

ensemble_follow_audio_gate(nowMs, energy, peak, oldBaseline, rise, ratio)
{
	global ensemble_follow_active
	global ensemble_follow_gate_armed, ensemble_follow_gate_attack_ms
	global ensemble_follow_gate_peak_energy, ensemble_follow_gate_quiet_since_ms
	global ensemble_follow_gate_rearm_count, ensemble_follow_gate_valley_energy
	global ensemble_follow_gate_probe_ms, ensemble_follow_gate_probe_count
	global ensemble_follow_gate_last_onset_probe
	global ensemble_follow_last_emit_note

	if(!ensemble_follow_active)
		return 0
	ensemble_follow_gate_last_onset_probe := 0
	attack := energy >= 0.0008 && peak >= 0.0020 && ratio >= 1.26
		&& rise >= Max(0.00030, oldBaseline * 0.09)
	if(ensemble_follow_gate_armed)
	{
		if(!attack)
			return 0
		ensemble_follow_gate_armed := 0
		ensemble_follow_gate_attack_ms := nowMs
		ensemble_follow_gate_peak_energy := energy
		ensemble_follow_gate_quiet_since_ms := 0.0
		ensemble_follow_gate_valley_energy := energy
		ensemble_follow_gate_last_onset_probe := 0
		return 1
	}

	ensemble_follow_gate_peak_energy := Max(ensemble_follow_gate_peak_energy, energy)
	if(ensemble_follow_gate_valley_energy <= 0)
		ensemble_follow_gate_valley_energy := energy
	else
		ensemble_follow_gate_valley_energy := Min(ensemble_follow_gate_valley_energy, energy)
	attackAge := nowMs - ensemble_follow_gate_attack_ms
	probeGap := ensemble_follow_gate_probe_ms > 0
		? nowMs - ensemble_follow_gate_probe_ms : 9999.0
	if(attackAge >= 78.0 && probeGap >= 78.0
	&& ensemble_follow_renewed_attack_shape(energy, peak, oldBaseline
		, rise, ratio, ensemble_follow_gate_valley_energy))
	{
		expectedNote := -1
		expectedGroupTime := -1.0
		predictiveConfirm := ensemble_follow_predict_accepts_onset(nowMs)
		if(ensemble_follow_voice_a_due(nowMs, expectedNote, expectedGroupTime)
		&& (predictiveConfirm || (ensemble_follow_last_emit_note >= 0
			&& Mod(expectedNote, 7) != Mod(ensemble_follow_last_emit_note, 7))))
		{
			; This only opens an analysis candidate. It never emits a key here;
			; the timbre matcher must still confirm the expected live pitch.
			ensemble_follow_gate_probe_ms := nowMs
			ensemble_follow_gate_probe_count += 1
			ensemble_follow_gate_last_onset_probe := 1
			return 1
		}
	}
	; A note is not over merely because its attack peak fell once. Require a much
	; deeper, sustained decay before another onset can be armed.
	releaseLevel := Max(0.00045, oldBaseline * 1.12
		, ensemble_follow_gate_peak_energy * 0.24)
	if(energy <= releaseLevel)
	{
		if(ensemble_follow_gate_quiet_since_ms <= 0)
			ensemble_follow_gate_quiet_since_ms := nowMs
		if(nowMs - ensemble_follow_gate_quiet_since_ms >= 32.0
		&& nowMs - ensemble_follow_gate_attack_ms >= 95.0)
		{
			ensemble_follow_gate_armed := 1
			ensemble_follow_gate_peak_energy := 0.0
			ensemble_follow_gate_quiet_since_ms := 0.0
			ensemble_follow_gate_valley_energy := 0.0
			ensemble_follow_gate_rearm_count += 1
		}
	}
	else
		ensemble_follow_gate_quiet_since_ms := 0.0

	; A stronger fluctuation inside the same envelope is still the same note.
	; Only the armed branch above may create a new pending onset.
	return 0
}

ensemble_follow_renewed_attack_shape(energy, peak, oldBaseline, rise, ratio, valley)
{
	return energy >= 0.0009 && peak >= 0.0020 && ratio >= 1.18
		&& rise >= Max(0.00045, oldBaseline * 0.10)
		&& valley > 0 && energy >= valley * 1.38
}

ensemble_follow_new_pending(onsetMs, strength := 1.0)
{
	; Scan as soon as one short post-attack window is available. Exceptionally
	; clean non-echo evidence may pass once; ordinary evidence still needs two.
	return {"onsetMs":onsetMs, "dueMs":onsetMs + 8.0
		, "expiresMs":onsetMs + 220.0, "strength":strength
		, "attempts":0, "candidate":-1, "candidateScore":0.0
		, "candidateInstrument":"", "candidateCount":0
		, "echoRisk":0, "hardEchoRisk":0
		, "echoNote":-1, "echoAge":9999.0, "scoreProbe":0
		, "octaveEchoRisk":0, "octaveEchoNote":-1
		, "octaveEchoAge":9999.0
		, "predictiveConfirm":0}
}

ensemble_follow_onset(nowMs, strength := 1.0)
{
	global ensemble_follow_active, ensemble_follow_pending
	global ensemble_io_focus_ok, ensemble_follow_onset_count
	global ensemble_follow_miss_count, ensemble_follow_echo_drop_count
	global ensemble_follow_last_emit_ms, ensemble_follow_last_emit_note
	global ensemble_follow_gate_last_onset_probe
	if(!ensemble_follow_active || !ensemble_io_focus_ok)
		return 0
	echoAge := ensemble_follow_last_emit_ms > 0
		? nowMs - ensemble_follow_last_emit_ms : 9999.0
	predictiveConfirm := ensemble_follow_predict_accepts_onset(nowMs)
	; A local keydown cannot produce a legitimate captured peer attack this
	; quickly.  Reject it before it can recursively create another keydown.
	if(echoAge >= 0 && echoAge < 45.0 && !predictiveConfirm)
	{
		ensemble_follow_echo_drop_count += 1
		return 0
	}
	if(ensemble_follow_pending.Length() >= 4)
	{
		ensemble_follow_pending.RemoveAt(1)
		ensemble_follow_miss_count += 1
	}
	item := ensemble_follow_new_pending(nowMs, strength)
	item.predictiveConfirm := predictiveConfirm ? 1 : 0
	item.scoreProbe := predictiveConfirm || ensemble_follow_gate_last_onset_probe ? 1 : 0
	if(!predictiveConfirm && echoAge >= 45.0 && echoAge < 420.0)
	{
		item.echoRisk := 1
		item.hardEchoRisk := echoAge < 78.0 ? 1 : 0
		item.echoNote := ensemble_follow_last_emit_note
		item.echoAge := echoAge
	}
	ensemble_follow_pending.Push(item)
	ensemble_follow_onset_count += 1
	return 1
}

ensemble_follow_model_event(onsetMs, match, strength := 1.0)
{
	global ensemble_follow_active, ensemble_follow_pending
	global ensemble_io_focus_ok, ensemble_follow_onset_count
	global ensemble_follow_miss_count
	global ensemble_follow_last_emit_ms, ensemble_follow_last_emit_note
	if(!ensemble_follow_active || !ensemble_io_focus_ok || !IsObject(match))
		return 0
	while(ensemble_follow_pending.Length() >= 8)
	{
		ensemble_follow_pending.RemoveAt(1)
		ensemble_follow_miss_count += 1
	}
	item := ensemble_follow_new_pending(onsetMs, strength)
	item.dueMs := ensemble_clock_now_ms() - 1.0
	item.expiresMs := ensemble_clock_now_ms() + 140.0
	item.modelEvent := 1
	item.modelTrusted := match.HasKey("modelTrusted") && match.modelTrusted ? 1 : 0
	item.modelMatch := match
	item.scoreProbe := 0
	item.predictiveConfirm := 0
	; A key attempt is not proof that the game rendered a note. The reference
	; runtime owns acoustic echo validation; key history must not mask octaves.
	ensemble_follow_pending.Push(item)
	ensemble_follow_onset_count += 1
	return 1
}

ensemble_follow_match_is_polyphonic(match)
{
	return IsObject(match) && ((match.HasKey("polyphonicEvidence")
		&& match.polyphonicEvidence)
		|| (match.HasKey("selected") && IsObject(match.selected)
			&& match.selected.Length() > 1))
}

ensemble_follow_model_candidate(match, noteIndex, minimumScore := 0.0)
{
	if(!IsObject(match) || noteIndex < 0 || noteIndex > 20
	|| !match.HasKey("candidateNotes") || !IsObject(match.candidateNotes))
		return 0
	For index, candidateNote in match.candidateNotes
	{
		if(candidateNote != noteIndex
		&& Mod(candidateNote, 7) != Mod(noteIndex, 7))
			continue
		score := match.HasKey("candidateScores")
			&& IsObject(match.candidateScores)
			&& index <= match.candidateScores.Length()
			? match.candidateScores[index] : 0.0
		if(score >= minimumScore)
			return 1
	}
	return 0
}

ensemble_follow_trace_candidates(match)
{
	if(!IsObject(match) || !match.HasKey("candidateNotes")
	|| !IsObject(match.candidateNotes))
		return "-"
	text := ""
	For index, noteIndex in match.candidateNotes
	{
		keyText := ensemble_piano_key_for_note(noteIndex)
		StringUpper, keyText, keyText
		score := match.HasKey("candidateScores")
			&& IsObject(match.candidateScores)
			&& index <= match.candidateScores.Length()
			? Round(match.candidateScores[index] * 100) : 0
		text .= (text = "" ? "" : ",") keyText score
	}
	return text != "" ? text : "-"
}

ensemble_follow_chord_voice_a_candidate(match, voiceANote)
{
	if(voiceANote < 0 || voiceANote > 20 || !IsObject(match))
		return -1
	if(match.HasKey("selected") && IsObject(match.selected))
	{
		For _, selectedNote in match.selected
		{
			if(selectedNote = voiceANote)
				return voiceANote
		}
		For _, selectedNote in match.selected
		{
			if(Mod(selectedNote, 7) = Mod(voiceANote, 7))
				return voiceANote
		}
	}
	; A near-threshold model candidate is not proof of a chord, but it is enough
	; acoustic support for a locked Voice A guide to resolve an ambiguous attack.
	if(ensemble_follow_model_candidate(match, voiceANote, 0.34))
		return voiceANote
	return -1
}

ensemble_follow_predict_lead_ms()
{
	global ensemble_follow_confidence, ensemble_follow_last_latency_ms
	global ensemble_follow_predict_error_ema, ensemble_follow_predict_error_samples
	leadMs := 28.0 + Min(10.0
		, Max(0.0, ensemble_follow_confidence - 0.70) * 45.0)
	leadMs += Min(4.0, Max(0.0, ensemble_follow_last_latency_ms) * 0.15)
	if(ensemble_follow_predict_error_samples >= 2)
		leadMs -= Min(10.0, ensemble_follow_predict_error_ema * 0.22)
	return Max(24.0, Min(42.0, leadMs))
}

ensemble_follow_predict_candidate(nowMs)
{
	global ensemble_score_ready, ensemble_score_prediction_groups
	global ensemble_follow_state, ensemble_follow_confidence
	global ensemble_follow_last_observation_score, ensemble_follow_transpose_steps
	global ensemble_follow_anchor_live_ms, ensemble_follow_tempo_ratio
	global ensemble_follow_last_voice_a_group_time
	global ensemble_follow_predict_pending, ensemble_follow_predict_chain_count
	global ensemble_follow_predict_max_chain
	global ensemble_follow_predict_error_ema, ensemble_follow_predict_error_samples
	result := {"ready":0}
	if(!ensemble_follow_uses_loaded_score()
	|| !ensemble_score_ready || ensemble_follow_state != "locked"
	|| ensemble_follow_confidence < 0.70
	|| ensemble_follow_last_observation_score < 0.66
	|| ensemble_follow_last_voice_a_group_time < 0
	|| IsObject(ensemble_follow_predict_pending)
	|| ensemble_follow_predict_chain_count >= ensemble_follow_predict_max_chain
	|| !IsObject(ensemble_score_prediction_groups))
		return result
	if(ensemble_follow_predict_error_samples >= 2
	&& ensemble_follow_predict_error_ema > 55.0)
		return result
	nextGroup := ""
	For _, group in ensemble_score_prediction_groups
	{
		if(group.time > ensemble_follow_last_voice_a_group_time + 26.0)
		{
			nextGroup := group
			break
		}
	}
	if(!IsObject(nextGroup))
		return result
	scoreGapMs := nextGroup.time - ensemble_follow_last_voice_a_group_time
	liveGapMs := scoreGapMs * Max(0.45, ensemble_follow_tempo_ratio)
	; Do not jump over a long pause. Prediction is one nearby phrase step, never a
	; free-running score scheduler.
	if(scoreGapMs < 45.0 || liveGapMs > 1200.0)
		return result
	expectedLiveMs := ensemble_score_follow_predict_live_ms(nextGroup.time)
	if(expectedLiveMs < 0 || nowMs > expectedLiveMs + 12.0)
		return result
	if(ensemble_follow_anchor_live_ms <= 0
	|| nowMs - ensemble_follow_anchor_live_ms > Max(1200.0, liveGapMs * 1.80))
		return result
	leadMs := ensemble_follow_predict_lead_ms()
	result := {"ready":1
		, "note":ensemble_follow_transpose_prediction(nextGroup.notes[1]
			, ensemble_follow_transpose_steps)
		, "groupTime":nextGroup.time, "expectedLiveMs":expectedLiveMs
		, "dueMs":expectedLiveMs - leadMs, "leadMs":leadMs
		, "durationMs":Max(55.0, Min(600.0
			, nextGroup.duration * Max(0.45, ensemble_follow_tempo_ratio)))}
	return result
}

ensemble_follow_predict_cancel(blockFurther := 1, missed := 0)
{
	global ensemble_follow_predict_pending, ensemble_follow_predict_chain_count
	global ensemble_follow_predict_max_chain, ensemble_follow_predict_miss_count
	global ensemble_follow_predict_cancel_count
	if(!IsObject(ensemble_follow_predict_pending))
		return 0
	ensemble_follow_predict_pending := ""
	if(blockFurther)
		ensemble_follow_predict_chain_count := ensemble_follow_predict_max_chain
	if(missed)
		ensemble_follow_predict_miss_count += 1
	else
		ensemble_follow_predict_cancel_count += 1
	return 1
}

ensemble_follow_predict_accepts_onset(nowMs)
{
	global ensemble_follow_predict_pending
	return IsObject(ensemble_follow_predict_pending)
		&& nowMs >= ensemble_follow_predict_pending.expectedLiveMs - 24.0
		&& nowMs <= ensemble_follow_predict_pending.expectedLiveMs + 190.0
}

ensemble_follow_predict_confirm(onsetMs, followNote, voiceAGroupTime)
{
	global ensemble_follow_predict_pending, ensemble_follow_predict_confirm_count
	global ensemble_follow_predict_error_ema, ensemble_follow_predict_error_samples
	global ensemble_follow_last_voice_a_group_time
	if(!IsObject(ensemble_follow_predict_pending)
	|| onsetMs < ensemble_follow_predict_pending.expectedLiveMs - 24.0
	|| onsetMs > ensemble_follow_predict_pending.expectedLiveMs + 220.0)
		return 0
	if(followNote != ensemble_follow_predict_pending.note
	|| Abs(voiceAGroupTime - ensemble_follow_predict_pending.groupTime) > 26.0)
	{
		ensemble_follow_predict_cancel(1, 0)
		return 0
	}
	timingError := Abs(onsetMs - ensemble_follow_predict_pending.expectedLiveMs)
	if(ensemble_follow_predict_error_samples < 1)
		ensemble_follow_predict_error_ema := timingError
	else
		ensemble_follow_predict_error_ema := ensemble_follow_predict_error_ema * 0.72
			+ timingError * 0.28
	ensemble_follow_predict_error_samples += 1
	ensemble_follow_last_voice_a_group_time := ensemble_follow_predict_pending.groupTime
	ensemble_follow_predict_pending := ""
	ensemble_follow_predict_confirm_count += 1
	return 1
}

ensemble_follow_predict_natural_confirm(usesVoiceAGroup, match)
{
	global ensemble_follow_predict_pending, ensemble_follow_predict_chain_count
	if(IsObject(ensemble_follow_predict_pending) || !usesVoiceAGroup
	|| !IsObject(match) || !match.reliable)
		return 0
	polyphonic := ensemble_follow_match_is_polyphonic(match)
	if(match.score < (polyphonic ? 0.68 : 0.88))
		return 0
	; One ordinary peer-driven note earns a new bounded two-note look-ahead burst.
	ensemble_follow_predict_chain_count := 0
	return 1
}

ensemble_follow_predict_schedule(nowMs)
{
	; Kept as a compatibility hook for old callers/self-tests. Predictions no
	; longer schedule key presses: session memory and Voice A can only re-rank a
	; pitch inside a confirmed live acoustic event.
	return 0
}

ensemble_follow_decide(ByRef item, match, nowMs)
{
	result := {"action":"wait", "note":-1, "reason":""}
	if(nowMs > item.expiresMs)
	{
		result.action := "drop"
		result.reason := "expired"
		return result
	}
	item.attempts += 1
	rawDetectedNote := IsObject(match) && match.HasKey("bestNote")
		? (ensemble_follow_match_is_polyphonic(match) ? match.note : match.bestNote)
		: (IsObject(match) ? match.note : -1)
	detectedNote := rawDetectedNote
	polyphonicLive := ensemble_follow_match_is_polyphonic(match)
	modelTrusted := item.HasKey("modelTrusted") && item.modelTrusted
	modelEvent := item.HasKey("modelEvent") && item.modelEvent
	valid := IsObject(match) && match.reliable
		&& detectedNote >= 0 && detectedNote <= 20
		&& (modelTrusted
			|| (modelEvent && match.HasKey("modelAcceptable") && match.modelAcceptable)
			|| (polyphonicLive && match.score >= 0.66)
			|| (!polyphonicLive && match.score >= 0.84 && match.margin >= 0.024))
	if(valid)
	{
		expectedVoiceANote := -1
		expectedVoiceAGroupTime := -1.0
		voiceADue := ensemble_follow_voice_a_due(item.onsetMs
			, expectedVoiceANote, expectedVoiceAGroupTime)
		chordGuideNote := voiceADue
			? ensemble_follow_chord_voice_a_candidate(match, expectedVoiceANote) : -1
		if(chordGuideNote >= 0)
			rawDetectedNote := chordGuideNote
		detectedNote := rawDetectedNote
		modelCandidateCount := modelEvent && match.HasKey("candidateNotes")
			&& IsObject(match.candidateNotes) ? match.candidateNotes.Length() : 0
		ambiguousLivePitch := !match.HasKey("singleLike") || !match.singleLike
			|| match.margin < (modelEvent && modelCandidateCount > 1 ? 0.10 : 0.035)
		rawMatchesExpected := voiceADue
			&& Mod(Round(rawDetectedNote), 7) = Mod(expectedVoiceANote, 7)
		rawExactlyExpected := voiceADue
			&& Round(rawDetectedNote) = expectedVoiceANote
		candidateFollowsDue := voiceADue && (rawMatchesExpected
			|| (!item.echoRisk && ambiguousLivePitch
				&& (!polyphonicLive || chordGuideNote >= 0)))
		if(candidateFollowsDue && (item.echoRisk || ambiguousLivePitch))
			detectedNote := expectedVoiceANote
		noteIndex := Round(detectedNote)
		octaveEchoRisk := !modelEvent && item.HasKey("octaveEchoRisk")
			&& item.octaveEchoRisk && item.octaveEchoNote >= 0
			&& noteIndex != item.octaveEchoNote
			&& Mod(noteIndex, 7) = Mod(item.octaveEchoNote, 7)
		octaveEchoClear := !octaveEchoRisk || rawExactlyExpected
			|| (modelCandidateCount = 1 && match.HasKey("modelAttack")
				&& match.modelAttack >= 0.86 && match.score >= 0.82)
			|| (match.HasKey("modelAttack") && match.modelAttack >= 0.90
				&& match.score >= 0.82 && match.margin >= 0.14)
		instrument := match.HasKey("instrument") ? match.instrument : ""
		if(item.candidate = noteIndex
		&& (candidateFollowsDue || item.candidateInstrument = "" || instrument = ""
			|| item.candidateInstrument = instrument))
			item.candidateCount += 1
		else
		{
			item.candidate := noteIndex
			item.candidateInstrument := instrument
			item.candidateCount := 1
		}
		item.candidateScore := match.score
		fastClean := !item.echoRisk && !item.scoreProbe
			&& (!match.HasKey("echoRecovered") || !match.echoRecovered)
			&& item.candidateCount = 1
			&& match.HasKey("singleLike") && match.singleLike
			&& match.score >= 0.965 && match.margin >= 0.055
		fastGuided := !item.echoRisk && !item.scoreProbe
			&& (!match.HasKey("echoRecovered") || !match.echoRecovered)
			&& item.candidateCount = 1 && rawExactlyExpected
			&& match.HasKey("singleLike") && match.singleLike
			&& match.score >= 0.93 && match.margin >= 0.038
		stableCandidate := modelTrusted || fastClean || fastGuided
			|| item.candidateCount >= 2
		; Reusing one UDP event on the second 8 ms analysis tick is a bounded
		; ambiguity delay. Clean model events still take the zero-extra-wait path.
		if(modelEvent && !modelTrusted)
			stableCandidate := item.candidateCount >= 2
		if(octaveEchoRisk)
		{
			; Exact-note loopback is suppressed inside the model runtime. This
			; catches the remaining failure where our local key returns as the
			; same scale degree in another octave. A clear single-candidate live
			; octave survives after one bounded 8 ms confirmation.
			if(item.candidateCount >= 2 && !octaveEchoClear)
			{
				result.action := "drop"
				result.reason := "octaveEcho"
				return result
			}
			stableCandidate := octaveEchoClear && item.candidateCount >= 2
		}
		if(item.echoRisk)
		{
			if(candidateFollowsDue)
			{
				; The next unconsumed Voice-A onset plus two live frames is
				; already stronger evidence than a blanket three-frame echo test.
				dueRepeatsLast := item.echoNote >= 0
					&& Mod(expectedVoiceANote, 7) = Mod(item.echoNote, 7)
				fastEchoGuided := !item.scoreProbe && !item.hardEchoRisk
					&& (!match.HasKey("echoRecovered") || !match.echoRecovered)
					&& !dueRepeatsLast
					&& item.echoAge >= 90.0 && rawExactlyExpected
					&& item.candidateCount = 1
					&& match.HasKey("singleLike") && match.singleLike
					&& match.score >= 0.95 && match.margin >= 0.048
				if(item.hardEchoRisk)
					stableCandidate := !dueRepeatsLast && rawExactlyExpected
						&& item.candidateCount >= 3
						&& match.score >= 0.94 && match.margin >= 0.040
				else
					stableCandidate := fastEchoGuided
						|| item.candidateCount >= (dueRepeatsLast ? 3 : 2)
						&& match.score >= (dueRepeatsLast ? 0.94 : 0.84)
						&& match.margin >= (dueRepeatsLast ? 0.040 : 0.024)
			}
			else
			{
				samePitch := item.echoNote >= 0
					&& Mod(noteIndex, 7) = Mod(item.echoNote, 7)
				repeatedVoiceADue := samePitch
					&& ensemble_follow_voice_a_repeat_due(item.onsetMs, noteIndex)
				unscoredRepeatSafe := samePitch && item.echoAge >= 240.0
				stableCandidate := item.candidateCount >= 3
					&& (!samePitch || repeatedVoiceADue || unscoredRepeatSafe)
					&& match.score >= 0.94 && match.margin >= 0.040
			}
		}
		if(stableCandidate)
		{
			result.action := "emit"
			result.note := noteIndex
			return result
		}
	}
	else
	{
		; Confirmation must be consecutive.  A noisy or low-margin middle frame
		; invalidates the previous proposal instead of borrowing its confidence.
		item.candidate := -1
		item.candidateScore := 0.0
		item.candidateInstrument := ""
		item.candidateCount := 0
	}
	if(item.attempts >= 14)
	{
		result.action := "drop"
		result.reason := "unconfirmed"
		return result
	}
	item.dueMs := nowMs + 8.0
	return result
}

ensemble_follow_directional_shape(expectedEnergy, ownEnergy, strongestOther, rms)
{
	return rms >= 0.00065 && expectedEnergy > 0
		&& expectedEnergy >= ownEnergy * 1.18
		&& expectedEnergy >= strongestOther * 0.70
}

ensemble_follow_directional_probe(nowMs)
{
	global ensemble_follow_active, ensemble_follow_pending, ensemble_io_focus_ok
	global ensemble_follow_last_emit_ms, ensemble_follow_last_emit_note
	global ensemble_follow_directional_scan_ms, ensemble_follow_directional_note
	global ensemble_follow_directional_count, ensemble_follow_directional_probe_count
	global ensemble_follow_onset_count
	global ensemble_pitch_buffer

	if(!ensemble_follow_active || !ensemble_io_focus_ok
	|| ensemble_follow_pending.Length() > 0
	|| ensemble_follow_last_emit_ms <= 0
	|| nowMs - ensemble_follow_last_emit_ms < 45.0
	|| nowMs - ensemble_follow_directional_scan_ms < 8.0
	|| ensemble_pitch_buffer.Length() < 432)
		return 0
	expectedNote := -1
	expectedGroupTime := -1.0
	if(!ensemble_follow_voice_a_due(nowMs, expectedNote, expectedGroupTime)
	|| expectedNote < 0 || ensemble_follow_last_emit_note < 0
	|| Mod(expectedNote, 7) = Mod(ensemble_follow_last_emit_note, 7))
	{
		ensemble_follow_directional_note := -1
		ensemble_follow_directional_count := 0
		return 0
	}
	ensemble_follow_directional_scan_ms := nowMs
	energies := ensemble_live_extract_energies(432)
	if(!IsObject(energies) || energies.Length() != 21)
		return 0
	expectedEnergy := energies[expectedNote + 1]
	ownEnergy := energies[ensemble_follow_last_emit_note + 1]
	strongestOther := 0.0
	Loop, 21
	{
		noteIndex := A_Index - 1
		if(noteIndex = expectedNote || noteIndex = ensemble_follow_last_emit_note)
			continue
		strongestOther := Max(strongestOther, energies[A_Index])
	}
	if(!ensemble_follow_directional_shape(expectedEnergy, ownEnergy
		, strongestOther, energies.rms))
	{
		ensemble_follow_directional_note := -1
		ensemble_follow_directional_count := 0
		return 0
	}
	if(ensemble_follow_directional_note = expectedNote)
		ensemble_follow_directional_count += 1
	else
	{
		ensemble_follow_directional_note := expectedNote
		ensemble_follow_directional_count := 1
	}
	if(ensemble_follow_directional_count < 2)
		return 0
	item := ensemble_follow_new_pending(nowMs, 1.0)
	item.scoreProbe := 1
	echoAge := nowMs - ensemble_follow_last_emit_ms
	if(echoAge >= 45.0 && echoAge < 420.0)
	{
		item.echoRisk := 1
		item.hardEchoRisk := echoAge < 78.0 ? 1 : 0
		item.echoNote := ensemble_follow_last_emit_note
		item.echoAge := echoAge
	}
	ensemble_follow_pending.Push(item)
	ensemble_follow_directional_probe_count += 1
	ensemble_follow_onset_count += 1
	ensemble_follow_directional_note := -1
	ensemble_follow_directional_count := 0
	return 1
}

ensemble_follow_echo_recover_match(energies, rawMatch, ByRef item, nowMs)
{
	if(!item.echoRisk || item.hardEchoRisk || item.echoAge < 90.0
	|| !IsObject(rawMatch) || !rawMatch.reliable || item.echoNote < 0)
		return rawMatch
	rawNote := rawMatch.HasKey("bestNote") ? rawMatch.bestNote : rawMatch.note
	if(rawNote < 0 || Mod(rawNote, 7) != Mod(item.echoNote, 7))
		return rawMatch
	expectedNote := -1
	expectedGroupTime := -1.0
	if(!ensemble_follow_voice_a_due(item.onsetMs
		, expectedNote, expectedGroupTime)
	|| expectedNote < 0 || Mod(expectedNote, 7) = Mod(item.echoNote, 7))
		return rawMatch
	expectedEnergy := energies[expectedNote + 1]
	ownEnergy := energies[item.echoNote + 1]
	strongestOther := 0.0
	Loop, 21
	{
		noteIndex := A_Index - 1
		if(noteIndex = expectedNote || noteIndex = item.echoNote)
			continue
		strongestOther := Max(strongestOther, energies[A_Index])
	}
	if(!ensemble_follow_echo_recovery_shape(expectedEnergy, ownEnergy
		, strongestOther, energies.rms))
		return rawMatch
	recovered := ensemble_timbre_match(energies.timbreFeatures
		, nowMs, item.echoNote)
	recoveredNote := recovered.HasKey("bestNote") ? recovered.bestNote : recovered.note
	if(!recovered.reliable || recoveredNote != expectedNote
	|| recovered.score < 0.90 || recovered.margin < 0.030)
		return rawMatch
	recovered.echoRecovered := 1
	return recovered
}

ensemble_follow_echo_recovery_shape(expectedEnergy, ownEnergy, strongestOther, rms)
{
	return rms >= 0.00065 && expectedEnergy >= ownEnergy * 0.70
		&& expectedEnergy >= strongestOther * 0.65
}

ensemble_follow_analyze(nowMs)
{
	global ensemble_follow_active, ensemble_follow_pending
	global ensemble_follow_last_scan_ms, ensemble_pitch_buffer
	global ensemble_io_focus_ok, ensemble_io_evidence_ema
	global ensemble_io_last_context, ensemble_follow_last_detect_ms
	global ensemble_follow_last_note, ensemble_follow_last_instrument
	global ensemble_follow_last_score, ensemble_follow_last_margin
	global ensemble_follow_last_polyphony
	global ensemble_follow_last_latency_ms, ensemble_follow_last_emit_note
	global ensemble_follow_last_emit_ms, ensemble_follow_match_count
	global ensemble_follow_miss_count
	global ensemble_follow_echo_drop_count
	global ensemble_follow_octave_echo_drop_count
	global ensemble_score_ready, ensemble_follow_state, ensemble_follow_ever_locked
	global ensemble_follow_voice_a_note, ensemble_follow_reference_duration_ms
	global ensemble_follow_guide_corrected
	global ensemble_follow_last_voice_a_group_time
	global ensemble_follow_duplicate_drop_count, ensemble_follow_align_silent_count
	global ensemble_follow_gate_probe_count
	global ensemble_follow_directional_probe_count

	if(!ensemble_follow_active || !ensemble_io_focus_ok)
		return 0
	while(ensemble_follow_pending.Length() > 0
	&& nowMs > ensemble_follow_pending[1].expiresMs)
	{
		ensemble_follow_pending.RemoveAt(1)
		ensemble_follow_miss_count += 1
	}
	if(ensemble_follow_pending.Length() < 1)
		ensemble_follow_directional_probe(nowMs)
	if(ensemble_follow_pending.Length() < 1
	|| nowMs < ensemble_follow_pending[1].dueMs
	|| nowMs - ensemble_follow_last_scan_ms < 8.0)
		return 0

	ensemble_follow_last_scan_ms := nowMs
	item := ensemble_follow_pending[1]
	if(item.HasKey("modelMatch") && IsObject(item.modelMatch))
	{
		match := item.modelMatch
		evidence := match.HasKey("modelConfidence")
			? match.modelConfidence : match.score
		ensemble_io_evidence_ema := ensemble_io_evidence_ema * 0.72
			+ Min(1.0, Max(0.0, evidence)) * 0.28
	}
	else
	{
		analysisSamples := item.attempts < 1 ? 432 : 600
		if(ensemble_pitch_buffer.Length() < analysisSamples)
			return 0
		energies := ensemble_live_extract_energies(analysisSamples)
		if(!IsObject(energies) || energies.Length() != 21)
			return 0
		evidence := Min(1.0, Max(0.0, energies.rms / 0.0030))
		ensemble_io_evidence_ema := ensemble_io_evidence_ema * 0.72 + evidence * 0.28
		; Onsets created by our own output are suppressed before they enter this
		; queue. Matching without a long note mask allows rapid same-note taps.
		match := ensemble_timbre_match(energies.timbreFeatures, -1)
		match := ensemble_follow_echo_recover_match(energies, match, item, nowMs)
	}
	decision := ensemble_follow_decide(item, match, nowMs)
	if(IsObject(match))
	{
		detectedNote := match.HasKey("bestNote")
			? (ensemble_follow_match_is_polyphonic(match) ? match.note : match.bestNote)
			: match.note
		ensemble_follow_last_detect_ms := nowMs
		ensemble_follow_last_note := match.reliable ? detectedNote : -1
		ensemble_follow_last_instrument := match.instrument
		ensemble_follow_last_score := match.score
		ensemble_follow_last_margin := match.margin
		ensemble_follow_last_polyphony := (match.HasKey("selected")
			&& IsObject(match.selected)) ? match.selected.Length() : 0
		ensemble_io_last_context := {"melodyNote":ensemble_follow_last_note
			, "timbreInstrument":match.instrument, "timbreScore":match.score
			, "timbreMargin":match.margin, "timbreReliable":match.reliable}
	}

	if(decision.action = "wait")
		return 0
	if(decision.action = "drop")
	{
		dropReason := decision.HasKey("reason") ? decision.reason : "decision"
		if(dropReason = "octaveEcho")
			ensemble_follow_octave_echo_drop_count += 1
		traceSequence := IsObject(match) && match.HasKey("modelSequence")
			? match.modelSequence : -1
		traceNote := IsObject(match) && match.HasKey("note") ? match.note : -1
		traceScore := IsObject(match) && match.HasKey("score") ? match.score : 0.0
		traceAttack := IsObject(match) && match.HasKey("modelAttack")
			? match.modelAttack : 0.0
		log_write("F4 TRACE followDrop | reason " dropReason
			. " seq " traceSequence " note " traceNote
			. " score " Round(traceScore, 3)
			. " attack " Round(traceAttack, 3)
			. " cand " ensemble_follow_trace_candidates(match))
		ensemble_follow_pending.RemoveAt(1)
		ensemble_follow_miss_count += 1
		return 0
	}
	; This is the only key-producing melody path. Session and Voice A information
	; may disambiguate its candidates, but neither owns an independent scheduler.
	scoreGuided := ensemble_follow_uses_loaded_score()
	wasAligned := scoreGuided && ensemble_score_ready && (ensemble_follow_state = "locked"
		|| ensemble_follow_state = "degraded")
	predictedScoreTime := wasAligned
		? ensemble_score_follow_predict_time(item.onsetMs) : -1.0
	referenceDurationMs := 78.0
	voiceANote := -1
	guideCorrected := 0
	voiceAGroupTime := -1.0
	alignmentNote := ensemble_follow_voice_a_reference(decision.note, match
		, predictedScoreTime, wasAligned, referenceDurationMs
		, voiceANote, guideCorrected, voiceAGroupTime)
	scorePriorApplied := IsObject(match) && match.HasKey("scorePriorApplied")
		&& match.scorePriorApplied
	; A score-rescued event may be heard and copied, but cannot be fed back as
	; evidence that the score prediction itself was correct. A later ordinary
	; acoustic event must refresh alignment before more guides are allowed.
	if(scoreGuided && ensemble_score_ready && !scorePriorApplied)
		ensemble_score_follow_observe(item.onsetMs, alignmentNote
			, match.score, item.strength, 1)
	referenceDurationMs := 78.0
	voiceANote := -1
	guideCorrected := 0
	voiceAGroupTime := -1.0
	followNote := ensemble_follow_voice_a_reference(decision.note, match
		, predictedScoreTime, wasAligned, referenceDurationMs
		, voiceANote, guideCorrected, voiceAGroupTime)
	; TXT alignment learns in parallel. Loading a score must never silence or
	; replace the real-time follower while acquisition/reacquisition is running.
	usesVoiceAGroup := scoreGuided && ensemble_score_ready
		&& ensemble_follow_uses_voice_a_group(followNote
			, voiceANote, voiceAGroupTime)
	modelDriven := item.HasKey("modelEvent") && item.modelEvent
	if(usesVoiceAGroup && ensemble_follow_last_voice_a_group_time >= 0
	&& voiceAGroupTime <= ensemble_follow_last_voice_a_group_time + 26.0)
	{
		ensemble_follow_duplicate_drop_count += 1
		ensemble_follow_pending.RemoveAt(1)
		return 0
	}
	if(!usesVoiceAGroup)
	{
		; A one-shot sample has no audible key-up edge. Use the Session's recent
		; IOI/phrase timing to leave a small articulation gap instead of forcing
		; every decoded note into a 650 ms legato chain.
		if(modelDriven && IsObject(match) && match.HasKey("sessionHoldMs"))
			referenceDurationMs := Min(520.0, Max(75.0, match.sessionHoldMs))
		else
			referenceDurationMs := modelDriven ? 210.0 : 78.0
	}
	plan := {"noteIndices":[followNote], "durationMs":referenceDurationMs
		, "followExact":1, "melodyShadow":1
		, "replaceMelody":modelDriven ? 1 : 0
		, "modelSequence":IsObject(match) && match.HasKey("modelSequence")
			? match.modelSequence : -1}
    memoryDecision := f4_memory_event_decision(item,followNote,nowMs)
    if(memoryDecision="wait")
        return 0
    if(memoryDecision="confirmed")
    {
        f4_memory_anchor(plan.modelSequence,item.onsetMs,followNote,nowMs)
        ensemble_follow_duplicate_drop_count += 1
        ensemble_follow_pending.RemoveAt(1)
        return 0
    }
	emitted := ensemble_live_io_emit(plan, nowMs)
	if(emitted)
	{
        f4_memory_anchor(plan.modelSequence,item.onsetMs,followNote,nowMs)
		ensemble_follow_last_emit_note := followNote
		ensemble_follow_last_emit_ms := nowMs
		ensemble_follow_voice_a_note := voiceANote
		ensemble_follow_reference_duration_ms := referenceDurationMs
		ensemble_follow_guide_corrected := guideCorrected
		if(usesVoiceAGroup)
		{
			ensemble_follow_last_voice_a_group_time := voiceAGroupTime
			ensemble_follow_predict_natural_confirm(usesVoiceAGroup, match)
		}
		ensemble_follow_match_count += 1
		traceKey := ensemble_piano_key_for_note(followNote)
		StringUpper, traceKey, traceKey
		log_write("F4 TRACE emit | seq " plan.modelSequence
			. " heard " decision.note " follow " followNote " key " traceKey
			. " score " Round(match.score, 3)
			. " attack " Round(match.HasKey("modelAttack")
				? match.modelAttack : 0.0, 3)
			. " margin " Round(match.margin, 3)
			. " source " (match.HasKey("modelDecisionSource")
				? match.modelDecisionSource : 0)
			. " cand " ensemble_follow_trace_candidates(match)
			. " latency " Round(Max(0.0, nowMs - item.onsetMs)) "ms"
			. " voiceA " voiceANote " corrected " guideCorrected)
	}
	else
		ensemble_follow_miss_count += 1
	ensemble_follow_last_latency_ms := Max(0.0, nowMs - item.onsetMs)
	ensemble_follow_pending.RemoveAt(1)
	return emitted
}

ensemble_follow_apply_voice_a_hint(rawNote, voiceANote, match, confidence)
{
	if(!ensemble_follow_uses_loaded_score())
		return rawNote
	if(rawNote < 0 || rawNote > 20 || voiceANote < 0 || voiceANote > 20
	|| confidence < 0.58)
		return rawNote
	if(rawNote = voiceANote)
		return rawNote
	sameDegree := Mod(rawNote, 7) = Mod(voiceANote, 7)
	ambiguous := !IsObject(match) || !match.HasKey("singleLike")
		|| !match.singleLike || !match.HasKey("margin") || match.margin < 0.035
	polyphonic := ensemble_follow_match_is_polyphonic(match)
	chordGuideNote := polyphonic ? ensemble_follow_chord_voice_a_candidate(match, voiceANote) : -1
	modelCandidate := ensemble_follow_model_candidate(match, voiceANote, 0.34)
	modelAmbiguous := IsObject(match) && match.HasKey("modelDecisionMargin")
		&& match.modelDecisionMargin < 0.10
	; Same-degree octave errors are safe to correct. A polyphonic/low-margin result
	; uses Voice A only when that voice exists in the decomposed chord. A clear
	; live melodic variation or a chord without the guide note remains live-led.
	if(sameDegree || (modelCandidate && modelAmbiguous && confidence >= 0.66)
	|| (ambiguous && (!polyphonic || chordGuideNote >= 0)))
		return voiceANote
	return rawNote
}

ensemble_follow_transpose_prediction(noteIndex, transposeSteps)
{
	noteIndex := noteIndex + transposeSteps
	while(noteIndex < 0)
		noteIndex += 7
	while(noteIndex > 20)
		noteIndex -= 7
	return noteIndex
}

ensemble_follow_uses_voice_a_group(followNote, voiceANote, groupTime)
{
	return groupTime >= 0 && voiceANote >= 0 && followNote = voiceANote
}

ensemble_follow_voice_a_due(onsetMs, ByRef expectedNote, ByRef expectedGroupTime)
{
	global ensemble_score_ready, ensemble_score_prediction_groups
	global ensemble_follow_state, ensemble_follow_last_voice_a_group_time
	global ensemble_follow_transpose_steps
	expectedNote := -1
	expectedGroupTime := -1.0
	if(!ensemble_follow_uses_loaded_score()
	|| !ensemble_score_ready || (ensemble_follow_state != "locked"
	&& ensemble_follow_state != "degraded")
	|| ensemble_follow_last_voice_a_group_time < 0)
		return 0
	scoreTime := ensemble_score_follow_predict_time(onsetMs)
	if(scoreTime < 0)
		return 0
	bestGroup := ""
	bestDistance := 999999.0
	For _, group in ensemble_score_prediction_groups
	{
		if(group.time <= ensemble_follow_last_voice_a_group_time + 26.0)
			continue
		distance := Abs(group.time - scoreTime)
		if(distance < bestDistance)
		{
			bestDistance := distance
			bestGroup := group
		}
	}
	if(!IsObject(bestGroup))
		return 0
	windowMs := Max(100.0, Min(220.0
		, ensemble_score_beat_ms_at_time(scoreTime) * 0.38))
	if(bestDistance > windowMs)
		return 0
	expectedNote := ensemble_follow_transpose_prediction(bestGroup.notes[1]
		, ensemble_follow_transpose_steps)
	expectedGroupTime := bestGroup.time
	return 1
}

ensemble_follow_voice_a_repeat_due(onsetMs, noteIndex)
{
	expectedNote := -1
	expectedGroupTime := -1.0
	if(!ensemble_follow_voice_a_due(onsetMs, expectedNote, expectedGroupTime))
		return 0
	return Mod(expectedNote, 7) = Mod(noteIndex, 7)
}

ensemble_follow_voice_a_reference(rawNote, match, predictedScoreTime, wasAligned, ByRef referenceDurationMs, ByRef voiceANote, ByRef guideCorrected, ByRef voiceAGroupTime)
{
	global ensemble_score_ready, ensemble_score_prediction_groups
	global ensemble_follow_state, ensemble_follow_confidence
	global ensemble_follow_anchor_index, ensemble_follow_last_observation_score
	global ensemble_score_anchors, ensemble_follow_tempo_ratio
	global ensemble_follow_transpose_steps
	global ensemble_follow_last_voice_a_group_time

	referenceDurationMs := 78.0
	voiceANote := -1
	guideCorrected := 0
	voiceAGroupTime := -1.0
	if(!ensemble_follow_uses_loaded_score()
	|| !ensemble_score_ready || !IsObject(ensemble_score_prediction_groups)
	|| ensemble_score_prediction_groups.Length() < 1)
		return rawNote

	alignedNow := ensemble_follow_state = "locked"
		|| ensemble_follow_state = "degraded"
	targetScoreTime := predictedScoreTime
	strictCurrentAnchor := 0
	if(alignedNow && ensemble_follow_last_observation_score >= 0.60
	&& ensemble_follow_anchor_index >= 1
	&& ensemble_follow_anchor_index <= ensemble_score_anchors.Length())
	{
		targetScoreTime := ensemble_score_anchors[ensemble_follow_anchor_index].time
		strictCurrentAnchor := 1
	}
	if(targetScoreTime < 0 || (!alignedNow && !wasAligned))
		return rawNote

	bestGroup := ""
	bestDistance := 999999.0
	For _, group in ensemble_score_prediction_groups
	{
		; Once a guide onset was consumed, an extra live ornament must not map
		; backward onto it. It remains raw live melody until a future guide onset
		; is genuinely close enough.
		if((alignedNow || wasAligned)
		&& ensemble_follow_last_voice_a_group_time >= 0
		&& group.time <= ensemble_follow_last_voice_a_group_time + 26.0)
			continue
		distance := Abs(group.time - targetScoreTime)
		if(distance < bestDistance)
		{
			bestDistance := distance
			bestGroup := group
		}
	}
	if(!IsObject(bestGroup))
		return rawNote
	maxDistance := strictCurrentAnchor ? 35.0
		: Max(180.0, ensemble_score_beat_ms_at_time(targetScoreTime) * 0.55)
	if(bestDistance > maxDistance)
		return rawNote

	voiceAGroupTime := bestGroup.time
	voiceANote := ensemble_follow_transpose_prediction(bestGroup.notes[1]
		, ensemble_follow_transpose_steps)
	referenceDurationMs := Max(55.0, Min(600.0
		, bestGroup.duration * Max(0.45, ensemble_follow_tempo_ratio)))
	confidence := Max(ensemble_follow_confidence, wasAligned ? 0.60 : 0.0)
	resultNote := ensemble_follow_apply_voice_a_hint(rawNote, voiceANote
		, match, confidence)
	guideCorrected := resultNote != rawNote ? 1 : 0
	return resultNote
}

ensemble_follow_schedule(nowMs)
{
	global ensemble_game_hwnd, ensemble_io_focus_ok
	global ensemble_io_focus_lost_since_ms, ensemble_io_focus_reset_done

	ensemble_live_io_release_due(nowMs)
	focused := WinActive("ahk_id " ensemble_game_hwnd) ? 1 : 0
    f4_memory_tick(nowMs,focused)
	if(!focused)
	{
		if(ensemble_io_focus_lost_since_ms <= 0)
		{
			ensemble_io_focus_lost_since_ms := nowMs
			ensemble_io_focus_ok := 0
			ensemble_io_clear_output(nowMs)
		}
		if(!ensemble_io_focus_reset_done
		&& nowMs - ensemble_io_focus_lost_since_ms >= 250.0)
		{
			ensemble_follow_reset_observations()
			ensemble_io_focus_reset_done := 1
			log_write("F4 Piano Follow focus loss reset | grace 250ms")
		}
		ensemble_follow_update_runtime_status(nowMs, "focus lost; silent")
		return 0
	}
	if(ensemble_io_focus_lost_since_ms > 0)
	{
		ensemble_io_focus_lost_since_ms := 0.0
		ensemble_io_focus_reset_done := 0
		ensemble_io_clear_output(nowMs)
		ensemble_follow_reset_observations()
	}
	ensemble_io_focus_ok := 1
	ensemble_follow_update_runtime_status(nowMs)
	return 1
}

ensemble_follow_update_runtime_status(nowMs, detail := "")
{
	global ensemble_last_status_ms, ensemble_follow_start_ms
	global ensemble_follow_last_detect_ms, ensemble_follow_last_note
	global ensemble_follow_last_instrument, ensemble_follow_last_score
	global ensemble_follow_last_margin, ensemble_follow_last_latency_ms
	global ensemble_follow_last_polyphony
	global ensemble_follow_onset_count, ensemble_follow_match_count
	global ensemble_follow_miss_count, ensemble_follow_pending
	global ensemble_follow_echo_drop_count, ensemble_follow_gate_armed
	global ensemble_follow_octave_echo_drop_count
	global ensemble_score_ready, ensemble_score_prediction_role
	global ensemble_follow_state, ensemble_follow_confidence
	global ensemble_follow_voice_a_note, ensemble_follow_reference_duration_ms
	global ensemble_follow_guide_corrected, ensemble_follow_transpose_steps
	global ensemble_follow_last_emit_note
	global ensemble_follow_jump_recovery_count
	global ensemble_follow_duplicate_drop_count, ensemble_follow_align_silent_count
	global ensemble_follow_predict_pending, ensemble_follow_predict_chain_count
	global ensemble_follow_predict_max_chain, ensemble_follow_predict_emit_count
	global ensemble_follow_predict_confirm_count, ensemble_follow_predict_miss_count
	global ensemble_follow_predict_cancel_count, ensemble_follow_predict_last_lead_ms
	global ensemble_follow_predict_error_ema
	global ensemble_io_emit_count, ensemble_io_emit_reject_count
	global ensemble_io_last_packet_energy, ensemble_io_last_packet_peak
	global ensemble_io_evidence_ema, ensemble_io_last_packet_ms
	global ensemble_io_last_signal_ms, ensemble_io_last_audio_ms
	global ensemble_io_packet_count, ensemble_io_signal_packet_count
	global ensemble_io_silent_packet_count, ensemble_io_timestamp_error_count
	global ensemble_io_timestamp_clamp_count
	global ensemble_io_last_diag_signature, ensemble_io_last_diag_log_ms
	global ensemble_io_last_status_state
	global ensemble_model_started, ensemble_model_ready
	global ensemble_model_last_inference_us, ensemble_model_event_count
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
	global ensemble_model_session_prior_applied
	global ensemble_model_candidate_text, ensemble_model_decision_margin
	global ensemble_model_decision_source, ensemble_model_gate_drop_count
	global ensemble_model_score_prior_count

	if(nowMs - ensemble_last_status_ms < 350.0)
		return
	ensemble_last_status_ms := nowMs
	scoreGuided := ensemble_follow_uses_loaded_score()
	if(!scoreGuided || !ensemble_score_ready)
		stateText := "DIRECT"
	else if(ensemble_follow_state = "locked")
		stateText := "A-SYNCED"
	else if(ensemble_follow_state = "degraded"
	|| ensemble_follow_state = "reacquire")
		stateText := "REACQUIRE"
	else if(ensemble_follow_state = "fallback")
		stateText := "DIRECT-FALLBACK"
	else
		stateText := "ALIGNING"
	noteText := ensemble_follow_last_note >= 0
		? ensemble_piano_key_for_note(ensemble_follow_last_note) : "-"
	StringUpper, noteText, noteText
	instrumentText := ensemble_follow_last_instrument != ""
		? ensemble_follow_last_instrument : "waiting"
	followText := ensemble_follow_last_emit_note >= 0
		? ensemble_piano_key_for_note(ensemble_follow_last_emit_note) : "-"
	StringUpper, followText, followText
	voiceAText := "-"
	if(scoreGuided && ensemble_follow_voice_a_note >= 0)
	{
		voiceAText := ensemble_piano_key_for_note(ensemble_follow_voice_a_note)
		StringUpper, voiceAText, voiceAText
		voiceAText .= " " Round(ensemble_follow_reference_duration_ms) "ms"
	}
	predictText := scoreGuided && ensemble_follow_state = "locked" ? "PRIOR" : "OFF"
	sessionPredictionText := "-"
	if(ensemble_model_session_predicted_note >= 0)
	{
		sessionPredictionText := ensemble_piano_key_for_note(ensemble_model_session_predicted_note)
		StringUpper, sessionPredictionText, sessionPredictionText
		sessionPredictionText .= " " Round(ensemble_model_session_prediction_confidence * 100)
			. "%/" ensemble_model_session_prediction_order
	}
	reason := detail != "" ? detail : (!scoreGuided || !ensemble_score_ready
		? "direct live shadow; loaded score ignored"
		: (ensemble_follow_state = "fallback"
			? "direct live fallback; Voice A alignment continues"
			: ensemble_score_prediction_role
				. " | align " Round(ensemble_follow_confidence * 100) "%"))
	if(detail = "" && ensemble_follow_start_ms > 0
	&& nowMs - ensemble_follow_start_ms > 5000.0)
	{
		if(ensemble_model_started)
		{
			audioReason := ensemble_model_audio_diagnostic(nowMs)
			if(audioReason != "")
				reason := audioReason
		}
		else if(!ensemble_io_last_packet_ms || nowMs - ensemble_io_last_packet_ms > 5000.0)
			reason := "NO AUDIO INPUT: no capture packets"
		else if(!ensemble_io_last_signal_ms || nowMs - ensemble_io_last_signal_ms > 5000.0)
			reason := "NO AUDIO INPUT: selected endpoint is silent"
		else if(!ensemble_io_last_audio_ms || nowMs - ensemble_io_last_audio_ms > 5000.0)
			reason := "AUDIO TOO QUIET for piano analysis"
	}
	modelText := ensemble_model_started
		? (ensemble_model_ready ? "ML " Round(ensemble_model_last_inference_us) "us"
			: "ML STARTING") : "LEGACY"
	decisionSourceText := ensemble_model_decision_source = 3 ? "SCORE"
		: (ensemble_model_decision_source = 2 ? "SESSION"
			: (ensemble_model_decision_source = 1 ? "CONTOUR" : "ACOUSTIC"))
	statusText := "F4 ML Melody Follow | " modelText " | " stateText " | heard " noteText
		. " | follow " followText " | A " voiceAText
		. " | voices " ensemble_follow_last_polyphony
		. " | predict " predictText
		. " | Session " Round(ensemble_model_session_bpm) " BPM "
		. Round(ensemble_model_session_bpm_confidence * 100) "%"
		. " next " sessionPredictionText
		. " learned " ensemble_model_session_learned_events
		. " repeats " ensemble_model_session_repeat_hits
		. " clustered " ensemble_model_session_cluster_drops
		. " rapidDrop " ensemble_model_session_rapid_drops
		. " fastBypass " ensemble_model_session_separated_events
		. " prior " ensemble_model_session_prior_applied
		. " scorePrior " ensemble_model_score_prior_count
		. " cand " ensemble_model_candidate_text
		. " choose " decisionSourceText
		. " gap " Round(ensemble_model_decision_margin * 100) "%"
		. " corrected " ensemble_follow_guide_corrected
		. " shift " ensemble_follow_transpose_steps
		. " jumps " ensemble_follow_jump_recovery_count
		. " | " instrumentText " " Round(ensemble_follow_last_score * 100) "%"
		. " | " Round(ensemble_follow_last_latency_ms) "ms"
		. " | sent " ensemble_io_emit_count " miss " ensemble_follow_miss_count
		. " modelEvents " ensemble_model_event_count
		. " echo " ensemble_follow_echo_drop_count
		. " octEcho " ensemble_follow_octave_echo_drop_count
		. " dup " ensemble_follow_duplicate_drop_count
		. " alignSilent " ensemble_follow_align_silent_count
		. " legatoProbe " ensemble_follow_gate_probe_count
		. " pitchProbe " ensemble_follow_directional_probe_count
		. " learnReject " ensemble_model_session_rejected_events
		. " gateDrop " ensemble_model_gate_drop_count
		. " | " reason " | F4 Stop"
	statubar_txt(statusText)
	diagnosticSignature := stateText "|" reason "|" ensemble_follow_last_note
		. "|" ensemble_io_emit_count "|" ensemble_follow_miss_count
	diagnosticChanged := diagnosticSignature != ensemble_io_last_diag_signature
	if(diagnosticChanged || nowMs - ensemble_io_last_diag_log_ms >= 5000.0)
	{
		ensemble_io_last_diag_signature := diagnosticSignature
		ensemble_io_last_diag_log_ms := nowMs
		audioDetail := ensemble_model_started ? ensemble_model_audio_summary(nowMs)
			: " energy " Round(ensemble_io_last_packet_energy, 6)
				. " peak " Round(ensemble_io_last_packet_peak, 6)
				. " evidence " Round(ensemble_io_evidence_ema, 3)
				. " packetAge " (ensemble_io_last_packet_ms
					? Round(nowMs - ensemble_io_last_packet_ms) : -1) "ms"
				. " signalAge " (ensemble_io_last_signal_ms
					? Round(nowMs - ensemble_io_last_signal_ms) : -1) "ms"
				. " lastAudioAge " (ensemble_io_last_audio_ms
					? Round(nowMs - ensemble_io_last_audio_ms) : -1) "ms"
				. " packets " ensemble_io_packet_count
				. " signalPackets " ensemble_io_signal_packet_count
				. " silentPackets " ensemble_io_silent_packet_count
		log_write(statusText
			. " | score " Round(ensemble_follow_last_score, 3)
			. " margin " Round(ensemble_follow_last_margin, 3)
			. " onsets " ensemble_follow_onset_count
			. " matched " ensemble_follow_match_count
			. " pending " ensemble_follow_pending.Length()
			. " echoDrops " ensemble_follow_echo_drop_count
			. " gateArmed " ensemble_follow_gate_armed
			. " |" audioDetail
			. " predictError " Round(ensemble_follow_predict_error_ema) "ms"
			. " timestampErrors " ensemble_io_timestamp_error_count
			. " timestampClamps " ensemble_io_timestamp_clamp_count)
	}
	if(diagnosticChanged && InStr(reason, "NO AUDIO INPUT"))
		ttm("F4 Follow: no instrument audio; check the Genshin output device", 2600)
	else if(diagnosticChanged && InStr(reason, "AUDIO TOO QUIET"))
		ttm("F4 Follow: audio is too quiet for reliable note detection", 2400)
	ensemble_io_last_status_state := stateText
}

ensemble_follow_self_assert(ByRef result, condition, name, detail := "")
{
	if(condition)
		result.passed += 1
	else
	{
		result.ok := 0
		result.failed += 1
		result.failures.Push({"name":name, "detail":detail})
	}
}

ensemble_follow_self_test()
{
	global ensemble_follow_active, ensemble_io_focus_ok
	global ensemble_follow_score_guided
	global ensemble_follow_last_emit_ms, ensemble_follow_last_emit_note
	global ensemble_follow_pending, ensemble_follow_echo_drop_count
	global ensemble_follow_gate_armed, ensemble_follow_gate_attack_ms
	global ensemble_follow_gate_peak_energy, ensemble_follow_gate_quiet_since_ms

	result := {"ok":1, "passed":0, "failed":0, "failures":Array()}
	; Exercise the legacy score utility explicitly. Ordinary F4 starts with this
	; disabled and is covered separately by the EVENT-to-plan regression.
	ensemble_follow_score_guided := 1
	strong := {"reliable":1, "note":9, "score":0.97, "margin":0.05
		, "singleLike":1, "instrument":"Lyre"}
	item := ensemble_follow_new_pending(1000.0, 1.0)
	first := ensemble_follow_decide(item, strong, 1030.0)
	second := ensemble_follow_decide(item, strong, 1048.0)
	ensemble_follow_self_assert(result, first.action = "wait"
		&& second.action = "emit" && second.note = 9
		, "strong profile still needs two matching frames")
	veryStrong := {"reliable":1, "note":6, "score":0.985, "margin":0.065
		, "singleLike":1, "instrument":"Lyre"}
	item := ensemble_follow_new_pending(1500.0, 1.0)
	fast := ensemble_follow_decide(item, veryStrong, 1515.0)
	ensemble_follow_self_assert(result, fast.action = "emit" && fast.note = 6
		, "exceptionally clean non-echo note uses the first-frame fast path")
	modelMatch := {"reliable":1, "note":8, "bestNote":8
		, "score":0.88, "margin":0.06, "singleLike":1
		, "polyphonicEvidence":0, "instrument":"HarmonicKey"
		, "selected":Array()}
	modelMatch.selected.Push(8)
	item := ensemble_follow_new_pending(1600.0, 1.0)
	item.modelTrusted := 1
	modelDecision := ensemble_follow_decide(item, modelMatch, 1620.0)
	ensemble_follow_self_assert(result
		, modelDecision.action = "emit" && modelDecision.note = 8
		, "decoded ONNX event enters the melody path without spectral reconfirmation")
	octaveEchoMatch := {"reliable":1, "note":9, "bestNote":9
		, "score":0.90, "margin":0.06, "singleLike":0
		, "polyphonicEvidence":1, "instrument":"Lyre"
		, "modelAttack":0.95, "modelAcceptable":1
		, "candidateNotes":[9,2], "candidateScores":[0.90,0.87]
		, "selected":[9,2]}
	item := ensemble_follow_new_pending(1650.0, 1.0)
	item.modelEvent := 1
	item.modelTrusted := 1
	item.octaveEchoRisk := 1
	item.octaveEchoNote := 2
	octaveFirst := ensemble_follow_decide(item, octaveEchoMatch, 1658.0)
	octaveSecond := ensemble_follow_decide(item, octaveEchoMatch, 1666.0)
	clearOctaveMatch := {"reliable":1, "note":9, "bestNote":9
		, "score":0.90, "margin":0.80, "singleLike":1
		, "polyphonicEvidence":0, "instrument":"Lyre"
		, "modelAttack":0.95, "modelAcceptable":1
		, "candidateNotes":[9], "candidateScores":[0.90]
		, "selected":[9]}
	item := ensemble_follow_new_pending(1670.0, 1.0)
	item.modelEvent := 1
	item.modelTrusted := 1
	item.octaveEchoRisk := 1
	item.octaveEchoNote := 2
	clearFirst := ensemble_follow_decide(item, clearOctaveMatch, 1678.0)
	clearSecond := ensemble_follow_decide(item, clearOctaveMatch, 1686.0)
	ensemble_follow_self_assert(result
		, octaveFirst.action = "emit" && octaveSecond.action = "emit"
		&& clearFirst.action = "emit" && clearSecond.action = "emit"
		&& clearSecond.note = 9
		, "model octave candidates are not discarded or delayed by key history")
	item := ensemble_follow_new_pending(1700.0, 1.0)
	item.scoreProbe := 1
	probeFirst := ensemble_follow_decide(item, veryStrong, 1715.0)
	probeSecond := ensemble_follow_decide(item, veryStrong, 1725.0)
	ensemble_follow_self_assert(result, probeFirst.action = "wait"
		&& probeSecond.action = "emit"
		, "legato probe cannot use a first-frame shortcut")
	octaveCorrected := ensemble_follow_apply_voice_a_hint(12, 5
		, strong, 0.80)
	clearVariation := ensemble_follow_apply_voice_a_hint(10, 9
		, strong, 0.80)
	ambiguousMatch := {"reliable":1, "note":10, "score":0.88
		, "margin":0.025, "singleLike":0, "instrument":"Lyre"}
	ambiguousCorrected := ensemble_follow_apply_voice_a_hint(10, 9
		, ambiguousMatch, 0.80)
	polyphonicCorrected := ensemble_follow_apply_voice_a_hint(2, 11
		, ambiguousMatch, 0.80)
	ensemble_follow_self_assert(result, octaveCorrected = 5
		&& clearVariation = 10 && ambiguousCorrected = 9
		&& polyphonicCorrected = 11
		, "Voice A fixes ambiguity without replacing clear live variations")
	chordMatch := {"reliable":1, "note":12, "bestNote":5, "score":0.76
		, "margin":0.010, "singleLike":0, "polyphonicEvidence":1
		, "instrument":"Lyre", "selected":Array()}
	chordMatch.selected.Push(5)
	chordMatch.selected.Push(9)
	chordMatch.selected.Push(12)
	chordExactGuide := ensemble_follow_chord_voice_a_candidate(chordMatch, 9)
	chordOctaveGuide := ensemble_follow_chord_voice_a_candidate(chordMatch, 16)
	chordAbsentGuide := ensemble_follow_chord_voice_a_candidate(chordMatch, 10)
	chordGuided := ensemble_follow_apply_voice_a_hint(12, 9
		, chordMatch, 0.80)
	chordUnguided := ensemble_follow_apply_voice_a_hint(12, 10
		, chordMatch, 0.80)
	ensemble_follow_self_assert(result
		, ensemble_follow_match_is_polyphonic(chordMatch)
		&& chordExactGuide = 9 && chordOctaveGuide = 16
		&& chordAbsentGuide = -1 && chordGuided = 9 && chordUnguided = 12
		, "polyphonic Voice A picks only a guide present in the recovered chord")
	item := ensemble_follow_new_pending(1800.0, 1.0)
	chordFirst := ensemble_follow_decide(item, chordMatch, 1815.0)
	chordSecond := ensemble_follow_decide(item, chordMatch, 1825.0)
	ensemble_follow_self_assert(result, chordFirst.action = "wait"
		&& chordSecond.action = "emit" && chordSecond.note = 12
		, "direct chord follow emits the recovered top voice, not loudest template")
	ensemble_follow_self_assert(result
		, ensemble_follow_uses_voice_a_group(9, 9, 1500.0)
		&& !ensemble_follow_uses_voice_a_group(10, 9, 1500.0)
		&& !ensemble_follow_uses_voice_a_group(9, 9, -1.0)
		, "only an actual Voice A note consumes its guide onset")

	weak := {"reliable":1, "note":4, "score":0.88, "margin":0.030
		, "singleLike":0, "instrument":"HarmonicKey"}
	item := ensemble_follow_new_pending(2000.0, 1.0)
	first := ensemble_follow_decide(item, weak, 2030.0)
	second := ensemble_follow_decide(item, weak, 2048.0)
	ensemble_follow_self_assert(result, first.action = "wait"
		&& second.action = "emit" && second.note = 4
		, "weak profile needs two matching frames")

	item := ensemble_follow_new_pending(3000.0, 1.0)
	left := {"reliable":1, "note":2, "score":0.88, "margin":0.030
		, "singleLike":0, "instrument":"Lyre"}
	right := {"reliable":1, "note":12, "score":0.88, "margin":0.030
		, "singleLike":0, "instrument":"Lyre"}
	first := ensemble_follow_decide(item, left, 3030.0)
	second := ensemble_follow_decide(item, right, 3048.0)
	third := ensemble_follow_decide(item, right, 3066.0)
	ensemble_follow_self_assert(result, first.action = "wait"
		&& second.action = "wait" && third.action = "emit" && third.note = 12
		, "changing candidate waits for agreement")

	unreliable := {"reliable":0, "note":7, "score":0.62, "margin":0.0
		, "singleLike":0, "instrument":""}
	item := ensemble_follow_new_pending(4000.0, 1.0)
	Loop, 13
		stillWaiting := ensemble_follow_decide(item, unreliable
			, 4002.0 + A_Index * 10.0)
	lastWeak := ensemble_follow_decide(item, unreliable, 4142.0)
	ensemble_follow_self_assert(result, stillWaiting.action = "wait"
		&& lastWeak.action = "drop"
		, "unreliable audio stays silent through the wider retry window")

	item := ensemble_follow_new_pending(4500.0, 1.0)
	first := ensemble_follow_decide(item, strong, 4530.0)
	second := ensemble_follow_decide(item, unreliable, 4548.0)
	third := ensemble_follow_decide(item, strong, 4566.0)
	fourth := ensemble_follow_decide(item, strong, 4584.0)
	ensemble_follow_self_assert(result, first.action = "wait"
		&& second.action = "wait" && third.action = "wait"
		&& fourth.action = "emit"
		, "invalid middle frame resets confirmation without losing the onset")

	item := ensemble_follow_new_pending(5000.0, 1.0)
	expired := ensemble_follow_decide(item, strong, 5221.0)
	ensemble_follow_self_assert(result, expired.action = "drop"
		, "expired onset never catches up late")

	item := ensemble_follow_new_pending(6000.0, 1.0)
	item.echoRisk := 1
	item.echoNote := 2
	item.echoAge := 120.0
	echoSamePitch := {"reliable":1, "note":9, "score":0.97, "margin":0.05
		, "singleLike":1, "instrument":"Lyre"}
	first := ensemble_follow_decide(item, echoSamePitch, 6030.0)
	second := ensemble_follow_decide(item, echoSamePitch, 6048.0)
	third := ensemble_follow_decide(item, echoSamePitch, 6066.0)
	Loop, 11
		lastEcho := ensemble_follow_decide(item, echoSamePitch
			, 6066.0 + A_Index * 10.0)
	ensemble_follow_self_assert(result, first.action = "wait"
		&& second.action = "wait" && third.action = "wait"
		&& lastEcho.action = "drop"
		, "echo-tail octave is rejected")

	item := ensemble_follow_new_pending(6500.0, 1.0)
	item.echoRisk := 1
	item.echoNote := 2
	item.echoAge := 260.0
	first := ensemble_follow_decide(item, echoSamePitch, 6530.0)
	second := ensemble_follow_decide(item, echoSamePitch, 6548.0)
	third := ensemble_follow_decide(item, echoSamePitch, 6566.0)
	ensemble_follow_self_assert(result, first.action = "wait"
		&& second.action = "wait" && third.action = "emit"
		, "strong repeated live note survives after the immediate echo tail")

	item := ensemble_follow_new_pending(7000.0, 1.0)
	item.echoRisk := 1
	item.echoNote := 2
	echoDifferent := {"reliable":1, "note":4, "score":0.96, "margin":0.045
		, "singleLike":1, "instrument":"HarmonicKey"}
	first := ensemble_follow_decide(item, echoDifferent, 7030.0)
	second := ensemble_follow_decide(item, echoDifferent, 7048.0)
	third := ensemble_follow_decide(item, echoDifferent, 7066.0)
	ensemble_follow_self_assert(result, first.action = "wait"
		&& second.action = "wait" && third.action = "emit" && third.note = 4
		, "strong different note needs three frames inside echo tail")

	ensemble_follow_active := 1
	ensemble_follow_gate_armed := 1
	ensemble_follow_gate_attack_ms := 0.0
	ensemble_follow_gate_peak_energy := 0.0
	ensemble_follow_gate_quiet_since_ms := 0.0
	attack := ensemble_follow_audio_gate(8000.0, 0.010, 0.020
		, 0.001, 0.009, 10.0)
	tail := ensemble_follow_audio_gate(8020.0, 0.008, 0.012
		, 0.001, -0.002, 8.0)
	tailSpike := ensemble_follow_audio_gate(8100.0, 0.010, 0.020
		, 0.001, 0.008, 10.0)
	quiet1 := ensemble_follow_audio_gate(8120.0, 0.0002, 0.0004
		, 0.001, -0.009, 0.2)
	quiet2 := ensemble_follow_audio_gate(8160.0, 0.0002, 0.0004
		, 0.001, 0.0, 0.2)
	secondAttack := ensemble_follow_audio_gate(8180.0, 0.010, 0.020
		, 0.001, 0.008, 10.0)
	ensemble_follow_self_assert(result, attack && !tail && !tailSpike
		&& !quiet1 && !quiet2 && secondAttack
		, "attack gate requires deep 32ms release before retrigger")
	ensemble_follow_self_assert(result
		, ensemble_follow_renewed_attack_shape(0.004, 0.007
			, 0.001, 0.0012, 4.0, 0.002)
		&& !ensemble_follow_renewed_attack_shape(0.0021, 0.004
			, 0.0018, 0.0001, 1.17, 0.002)
		, "legato probe requires a renewed attack above the sustained valley")
	ensemble_follow_self_assert(result
		, ensemble_follow_directional_shape(12.0, 8.0, 15.0, 0.001)
		&& !ensemble_follow_directional_shape(8.0, 9.0, 15.0, 0.001)
		&& !ensemble_follow_directional_shape(12.0, 8.0, 20.0, 0.001)
		, "directional probe needs expected-pitch dominance over echo and rivals")
	ensemble_follow_self_assert(result
		, ensemble_follow_echo_recovery_shape(7.5, 10.0, 11.0, 0.001)
		&& !ensemble_follow_echo_recovery_shape(6.0, 10.0, 8.0, 0.001)
		&& !ensemble_follow_echo_recovery_shape(7.5, 10.0, 12.0, 0.001)
		, "echo recovery requires a real expected band beneath local rebound")

	ensemble_io_focus_ok := 1
	ensemble_follow_pending := Array()
	ensemble_follow_echo_drop_count := 0
	ensemble_follow_last_emit_ms := 9000.0
	ensemble_follow_last_emit_note := 6
	hardEcho := ensemble_follow_onset(9030.0, 2.0)
	tailOnset := ensemble_follow_onset(9060.0, 2.0)
	ensemble_follow_self_assert(result, !hardEcho && tailOnset
		&& ensemble_follow_echo_drop_count = 1
		&& ensemble_follow_pending[1].echoRisk
		&& ensemble_follow_pending[1].hardEchoRisk
		, "sub-45ms echo is dropped and early attack is strictly marked")
	ensemble_follow_init()
	return result
}
