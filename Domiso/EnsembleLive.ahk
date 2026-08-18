; Deterministic, side-effect-free logic for F4 Piano unknown-song accompaniment.
; Audio capture, timers and key delivery stay in Ensemble.ahk.  This module only
; accepts observations and returns decisions.  AutoHotkey v1.1 compatible.

ensemble_live_init(nowMs := 0, options := "")
{
	global ensemble_live_source_token, ensemble_live_initialized
	global ensemble_live_min_beat_confidence, ensemble_live_min_meter_confidence
	global ensemble_live_provisional_beat_confidence
	global ensemble_live_provisional_beat_phase_error_beats
	global ensemble_live_provisional_beat_wins, ensemble_live_beat_match_tolerance
	global ensemble_live_min_provisional_beat_ms
	global ensemble_live_meter_locked, ensemble_live_meter
	global ensemble_live_downbeat_phase, ensemble_live_meter_confidence
	global ensemble_live_last_meter_ms, ensemble_live_meter_candidate
	global ensemble_live_meter_candidate_phase, ensemble_live_meter_candidate_count
	global ensemble_live_meter_candidate_confidence
	global ensemble_live_min_chord_confidence, ensemble_live_min_chord_margin
	global ensemble_live_max_phase_error_beats
	global ensemble_live_required_candidate_wins, ensemble_live_listen_bars
	global ensemble_live_fallback_listen_bars
	global ensemble_live_expand_bars, ensemble_live_beat_timeout_ms
	global ensemble_live_meter_timeout_ms, ensemble_live_harmony_timeout_ms
	global ensemble_live_silence_floor, ensemble_live_low_activity_limit
	global ensemble_live_melody_activity_limit
	global ensemble_live_harmony_memory_ms

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_source_token := "ensemble-live-v1.4"
	; These defaults are deliberately conservative.  The output gate is the
	; safety boundary: a missing or weak estimate always means silence.
	ensemble_live_min_beat_confidence := 0.66
	; Real melodies contain legitimate off-beat notes, so integer-grid coverage can
	; remain near 0.48 even when one pulse has won for many observations.  This
	; second path requires much longer agreement and still passes the meter,
	; harmony and one-bar listen gates before a sparse root note is allowed.
	ensemble_live_provisional_beat_confidence := 0.45
	ensemble_live_provisional_beat_phase_error_beats := 0.14
	ensemble_live_provisional_beat_wins := 8
	ensemble_live_beat_match_tolerance := 0.06
	ensemble_live_min_provisional_beat_ms := 330.0
	ensemble_live_min_meter_confidence := 0.50
	ensemble_live_min_chord_confidence := 0.60
	ensemble_live_min_chord_margin := 0.10
	ensemble_live_max_phase_error_beats := 0.16
	ensemble_live_required_candidate_wins := 2
	; One fully stable bar is enough for a deliberately sparse first chord cue.
	; Requiring two uninterrupted bars caused real melodies to lose a briefly
	; acquired clock before the scheduler ever received its first plan.
	ensemble_live_listen_bars := 1
	; If harmony remains ambiguous but beat and meter stay locked for one bar,
	; allow one octave-displaced melody support note on each downbeat.  This is a
	; conservative audible fallback, not permission to guess a chord.
	ensemble_live_fallback_listen_bars := 1
	ensemble_live_expand_bars := 4
	ensemble_live_beat_timeout_ms := 2200
	ensemble_live_meter_timeout_ms := 6500
	ensemble_live_harmony_timeout_ms := 4800
	ensemble_live_harmony_memory_ms := 1700
	ensemble_live_silence_floor := 0.000001
	ensemble_live_low_activity_limit := 0.56
	ensemble_live_melody_activity_limit := 0.55
	if(IsObject(options))
	{
		ensemble_live_min_beat_confidence := ensemble_live_option(options
			, "minBeatConfidence", ensemble_live_min_beat_confidence)
		ensemble_live_provisional_beat_confidence := ensemble_live_option(options
			, "provisionalBeatConfidence", ensemble_live_provisional_beat_confidence)
		ensemble_live_provisional_beat_phase_error_beats := ensemble_live_option(options
			, "provisionalBeatPhaseErrorBeats"
			, ensemble_live_provisional_beat_phase_error_beats)
		ensemble_live_provisional_beat_wins := Round(ensemble_live_option(options
			, "provisionalBeatWins", ensemble_live_provisional_beat_wins))
		ensemble_live_beat_match_tolerance := ensemble_live_option(options
			, "beatMatchTolerance", ensemble_live_beat_match_tolerance)
		ensemble_live_min_provisional_beat_ms := ensemble_live_option(options
			, "minProvisionalBeatMs", ensemble_live_min_provisional_beat_ms)
		ensemble_live_min_meter_confidence := ensemble_live_option(options
			, "minMeterConfidence", ensemble_live_min_meter_confidence)
		ensemble_live_min_chord_confidence := ensemble_live_option(options
			, "minChordConfidence", ensemble_live_min_chord_confidence)
		ensemble_live_min_chord_margin := ensemble_live_option(options
			, "minChordMargin", ensemble_live_min_chord_margin)
		ensemble_live_max_phase_error_beats := ensemble_live_option(options
			, "maxPhaseErrorBeats", ensemble_live_max_phase_error_beats)
		ensemble_live_required_candidate_wins := Round(ensemble_live_option(options
			, "requiredCandidateWins", ensemble_live_required_candidate_wins))
		ensemble_live_listen_bars := ensemble_live_option(options
			, "listenBars", ensemble_live_listen_bars)
		ensemble_live_fallback_listen_bars := ensemble_live_option(options
			, "fallbackListenBars", ensemble_live_fallback_listen_bars)
		ensemble_live_expand_bars := ensemble_live_option(options
			, "expandBars", ensemble_live_expand_bars)
		ensemble_live_beat_timeout_ms := ensemble_live_option(options
			, "beatTimeoutMs", ensemble_live_beat_timeout_ms)
		ensemble_live_meter_timeout_ms := ensemble_live_option(options
			, "meterTimeoutMs", ensemble_live_meter_timeout_ms)
		ensemble_live_harmony_timeout_ms := ensemble_live_option(options
			, "harmonyTimeoutMs", ensemble_live_harmony_timeout_ms)
		ensemble_live_harmony_memory_ms := ensemble_live_option(options
			, "harmonyMemoryMs", ensemble_live_harmony_memory_ms)
		ensemble_live_silence_floor := ensemble_live_option(options
			, "silenceFloor", ensemble_live_silence_floor)
		ensemble_live_low_activity_limit := ensemble_live_option(options
			, "lowActivityLimit", ensemble_live_low_activity_limit)
		ensemble_live_melody_activity_limit := ensemble_live_option(options
			, "melodyActivityLimit", ensemble_live_melody_activity_limit)
	}

	ensemble_live_required_candidate_wins := Max(1
		, ensemble_live_required_candidate_wins)
	ensemble_live_provisional_beat_wins := Max(ensemble_live_required_candidate_wins + 1
		, ensemble_live_provisional_beat_wins)
	ensemble_live_listen_bars := Max(1, ensemble_live_listen_bars)
	ensemble_live_fallback_listen_bars := Max(1
		, ensemble_live_fallback_listen_bars)
	ensemble_live_expand_bars := Max(ensemble_live_listen_bars
		, ensemble_live_expand_bars)
	ensemble_live_initialized := 1
	ensemble_live_reset_runtime(nowMs)
	return ensemble_live_snapshot(nowMs)
}

ensemble_live_start(nowMs := 0)
{
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_state_since_ms, ensemble_live_start_ms

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_ensure_init(nowMs)
	ensemble_live_reset_runtime(nowMs)
	ensemble_live_active := 1
	ensemble_live_start_ms := nowMs
	ensemble_live_state := "listening"
	ensemble_live_state_since_ms := nowMs
	return ensemble_live_snapshot(nowMs)
}

ensemble_live_stop(nowMs := 0, reason := "")
{
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_state_since_ms, ensemble_live_stop_reason
	global ensemble_live_last_slot_token, ensemble_live_last_plan

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_ensure_init(nowMs)
	ensemble_live_active := 0
	ensemble_live_state := "idle"
	ensemble_live_state_since_ms := nowMs
	ensemble_live_stop_reason := reason
	ensemble_live_last_slot_token := ""
	ensemble_live_last_plan := ensemble_live_rest_plan(nowMs, "stopped")
	return ensemble_live_snapshot(nowMs)
}

ensemble_live_reset_runtime(nowMs)
{
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_state_since_ms, ensemble_live_start_ms
	global ensemble_live_stop_reason, ensemble_live_recover_until_ms
	global ensemble_live_safe_since_ms, ensemble_live_stable_bars
	global ensemble_live_beat_locked, ensemble_live_beat_ms
	global ensemble_live_beat_anchor_ms, ensemble_live_beat_confidence
	global ensemble_live_beat_phase_error_beats, ensemble_live_last_beat_ms
	global ensemble_live_beat_candidate_ms, ensemble_live_beat_candidate_anchor_ms
	global ensemble_live_beat_candidate_since_ms
	global ensemble_live_beat_candidate_confidence
	global ensemble_live_beat_candidate_phase_error_beats
	global ensemble_live_beat_candidate_count, ensemble_live_beat_observations
	global ensemble_live_meter_locked, ensemble_live_meter
	global ensemble_live_downbeat_phase, ensemble_live_meter_confidence
	global ensemble_live_last_meter_ms, ensemble_live_meter_candidate
	global ensemble_live_meter_candidate_phase
	global ensemble_live_meter_candidate_confidence
	global ensemble_live_meter_candidate_count, ensemble_live_meter_observations
	global ensemble_live_harmony_valid, ensemble_live_chord_locked
	global ensemble_live_chord, ensemble_live_chord_candidate
	global ensemble_live_chord_candidate_count, ensemble_live_chord_confidence
	global ensemble_live_chord_margin, ensemble_live_last_harmony_ms
	global ensemble_live_chord_observations, ensemble_live_chord_smoothed
	global ensemble_live_last_chroma, ensemble_live_last_ranking
	global ensemble_live_chroma_memory, ensemble_live_last_chroma_ms
	global ensemble_live_last_slot_token, ensemble_live_last_plan
	global ensemble_live_plan_count, ensemble_live_suppressed_count
	global ensemble_live_lock_loss_count
	global ensemble_live_join_cue_pending

	ensemble_live_active := 0
	ensemble_live_state := "idle"
	ensemble_live_state_since_ms := nowMs
	ensemble_live_start_ms := 0
	ensemble_live_stop_reason := ""
	ensemble_live_recover_until_ms := 0
	ensemble_live_safe_since_ms := 0
	ensemble_live_stable_bars := 0.0

	ensemble_live_beat_locked := 0
	ensemble_live_beat_ms := 0.0
	ensemble_live_beat_anchor_ms := 0.0
	ensemble_live_beat_confidence := 0.0
	ensemble_live_beat_phase_error_beats := 1.0
	ensemble_live_last_beat_ms := 0
	ensemble_live_beat_candidate_ms := 0.0
	ensemble_live_beat_candidate_anchor_ms := 0.0
	ensemble_live_beat_candidate_since_ms := 0.0
	ensemble_live_beat_candidate_confidence := 0.0
	ensemble_live_beat_candidate_phase_error_beats := 1.0
	ensemble_live_beat_candidate_count := 0
	ensemble_live_beat_observations := 0

	ensemble_live_meter_locked := 0
	ensemble_live_meter := 0
	ensemble_live_downbeat_phase := 0
	ensemble_live_meter_confidence := 0.0
	ensemble_live_last_meter_ms := 0
	ensemble_live_meter_candidate := 0
	ensemble_live_meter_candidate_phase := 0
	ensemble_live_meter_candidate_confidence := 0.0
	ensemble_live_meter_candidate_count := 0
	ensemble_live_meter_observations := 0

	ensemble_live_harmony_valid := 0
	ensemble_live_chord_locked := 0
	ensemble_live_chord := "N"
	ensemble_live_chord_candidate := "N"
	ensemble_live_chord_candidate_count := 0
	ensemble_live_chord_confidence := 0.0
	ensemble_live_chord_margin := 0.0
	ensemble_live_last_harmony_ms := 0
	ensemble_live_chord_observations := 0
	ensemble_live_chord_smoothed := {}
	For _, candidate in ensemble_live_chord_candidates()
		ensemble_live_chord_smoothed[candidate.name] := 0.0
	ensemble_live_last_chroma := ensemble_live_zero_array(7)
	ensemble_live_last_ranking := Array()
	ensemble_live_chroma_memory := ensemble_live_zero_array(7)
	ensemble_live_last_chroma_ms := 0.0

	ensemble_live_last_slot_token := ""
	ensemble_live_last_plan := ensemble_live_rest_plan(nowMs, "not_started")
	ensemble_live_plan_count := 0
	ensemble_live_suppressed_count := 0
	ensemble_live_lock_loss_count := 0
	ensemble_live_join_cue_pending := 0
}

ensemble_live_chroma_from_21(energies21, normalize := 1)
{
	result := ensemble_live_zero_array(7)
	total := 0.0
	observed := 0
	if(IsObject(energies21))
	{
		Loop, 21
		{
			value := energies21.HasKey(A_Index) ? energies21[A_Index] + 0.0 : 0.0
			if(energies21.HasKey(A_Index))
				observed += 1
			if(value < 0)
				value := 0.0
			degree := Mod(A_Index - 1, 7) + 1
			result[degree] += value
			total += value
		}
	}
	if(normalize && total > 0.0)
	{
		Loop, 7
			result[A_Index] /= total
	}
	peak := 0.0
	activeCount := 0
	Loop, 7
	{
		value := result[A_Index]
		if(value > peak)
			peak := value
	}
	Loop, 7
	{
		fraction := normalize ? result[A_Index]
			: (total > 0.0 ? result[A_Index] / total : 0.0)
		if(fraction >= Max(0.08, (normalize ? peak : peak / Max(total, 0.000001)) * 0.22))
			activeCount += 1
	}
	result.rawTotal := total
	result.total := total
	result.peak := peak
	result.activeCount := activeCount
	result.observedNotes := observed
	result.valid := observed >= 21 ? 1 : 0
	result.normalized := normalize ? 1 : 0
	return result
}

ensemble_live_chord_candidates()
{
	; degree is zero-based C,D,E,F,G,A,B. pcs are MIDI pitch classes.
	return [{"name":"N", "degrees":[], "pcs":[], "rootDegree":-1, "rootPc":-1}
		, {"name":"C", "degrees":[0,2,4], "pcs":[0,4,7], "rootDegree":0, "rootPc":0}
		, {"name":"Dm", "degrees":[1,3,5], "pcs":[2,5,9], "rootDegree":1, "rootPc":2}
		, {"name":"Em", "degrees":[2,4,6], "pcs":[4,7,11], "rootDegree":2, "rootPc":4}
		, {"name":"F", "degrees":[3,5,0], "pcs":[5,9,0], "rootDegree":3, "rootPc":5}
		, {"name":"G", "degrees":[4,6,1], "pcs":[7,11,2], "rootDegree":4, "rootPc":7}
		, {"name":"Am", "degrees":[5,0,2], "pcs":[9,0,4], "rootDegree":5, "rootPc":9}
		, {"name":"Bdim", "degrees":[6,1,3], "pcs":[11,2,5], "rootDegree":6, "rootPc":11}]
}

ensemble_live_score_chords(chroma)
{
	global ensemble_live_silence_floor

	if(ensemble_live_silence_floor = "")
		ensemble_live_silence_floor := 0.000001
	values := ensemble_live_zero_array(7)
	sum := 0.0
	if(IsObject(chroma))
	{
		Loop, 7
		{
			value := chroma.HasKey(A_Index) ? chroma[A_Index] + 0.0 : 0.0
			if(value < 0)
				value := 0.0
			values[A_Index] := value
			sum += value
		}
	}
	if(sum > 0.0)
	{
		Loop, 7
			values[A_Index] /= sum
	}
	rawTotal := sum
	if(IsObject(chroma) && chroma.HasKey("rawTotal"))
		rawTotal := chroma.rawTotal + 0.0
	silent := sum <= ensemble_live_silence_floor
		|| rawTotal <= ensemble_live_silence_floor

	activeCount := 0
	peak := 0.0
	Loop, 7
	{
		if(values[A_Index] > peak)
			peak := values[A_Index]
	}
	Loop, 7
	{
		if(values[A_Index] >= Max(0.08, peak * 0.22))
			activeCount += 1
	}

	entries := Array()
	For _, candidate in ensemble_live_chord_candidates()
	{
		if(candidate.name = "N")
		{
			rawScore := silent ? 1.25 : -0.18 + Max(0, activeCount - 5) * 0.18
			entries.Push({"name":"N", "score":rawScore, "quality":silent ? 1.0 : 0.0
				, "coverage":0, "rootDegree":-1, "rootPc":-1})
			continue
		}
		inEnergy := 0.0
		coverage := 0
		For _, degree in candidate.degrees
		{
			energy := values[degree + 1]
			inEnergy += energy
			if(energy >= Max(0.065, peak * 0.18))
				coverage += 1
		}
		outEnergy := Max(0.0, 1.0 - inEnergy)
		rootEnergy := values[candidate.degrees[1] + 1]
		thirdEnergy := values[candidate.degrees[2] + 1]
		fifthEnergy := values[candidate.degrees[3] + 1]
		rawScore := 0.76 * inEnergy - 0.40 * outEnergy
			+ 0.10 * rootEnergy + 0.06 * thirdEnergy
			+ 0.04 * fifthEnergy + 0.07 * coverage / 3.0
		if(coverage = 1)
			rawScore -= 0.20
		else if(coverage = 2)
			rawScore -= 0.04
		if(silent)
			rawScore := -0.35
		quality := ensemble_live_clamp((rawScore + 0.25) / 1.15, 0.0, 1.0)
		entries.Push({"name":candidate.name, "score":rawScore
			, "quality":quality, "coverage":coverage
			, "rootDegree":candidate.rootDegree, "rootPc":candidate.rootPc})
	}
	ranking := ensemble_live_rank_entries(entries)
	ranking.evidence := rawTotal
	ranking.activeCount := activeCount
	ranking.silent := silent ? 1 : 0
	ranking.chroma := values
	return ranking
}

ensemble_live_observe_energies(nowMs, energies21, onsetStrength := 1.0)
{
	chroma := ensemble_live_chroma_from_21(energies21, 1)
	return ensemble_live_observe_chroma(nowMs, chroma, onsetStrength)
}

ensemble_live_accumulate_chroma(nowMs, chroma, evidence)
{
	global ensemble_live_chroma_memory, ensemble_live_last_chroma_ms
	global ensemble_live_harmony_memory_ms, ensemble_live_silence_floor

	if(!IsObject(ensemble_live_chroma_memory))
		ensemble_live_chroma_memory := ensemble_live_zero_array(7)
	deltaMs := ensemble_live_last_chroma_ms > 0
		? ensemble_live_clamp(nowMs - ensemble_live_last_chroma_ms, 8.0, 500.0)
		: 80.0
	windowMs := Max(500.0, ensemble_live_harmony_memory_ms + 0.0)
	decay := Exp(-deltaMs / windowMs)
	inputTotal := IsObject(chroma) && chroma.HasKey("rawTotal")
		? chroma.rawTotal + 0.0 : 1.0
	hasEvidence := IsObject(chroma) && inputTotal > ensemble_live_silence_floor
		&& evidence >= 0.12
	weight := hasEvidence ? ensemble_live_clamp(deltaMs / 80.0, 0.18, 2.0)
		* ensemble_live_clamp(evidence, 0.12, 1.0) : 0.0
	memoryTotal := 0.0
	Loop, 7
	{
		inputValue := hasEvidence && chroma.HasKey(A_Index)
			? Max(0.0, chroma[A_Index] + 0.0) : 0.0
		; Cap one sustained note so later notes of an arpeggio can still establish
		; their pitch classes inside the rolling 1-2 beat harmony window.
		ensemble_live_chroma_memory[A_Index] := Min(4.0
			, ensemble_live_chroma_memory[A_Index] * decay + inputValue * weight)
		memoryTotal += ensemble_live_chroma_memory[A_Index]
	}
	ensemble_live_last_chroma_ms := nowMs
	result := ensemble_live_copy_chroma(ensemble_live_chroma_memory)
	result.rawTotal := memoryTotal
	result.total := memoryTotal
	result.normalized := 0
	return result
}

ensemble_live_observe_chroma(nowMs, chroma, evidence := 1.0)
{
	global ensemble_live_active, ensemble_live_chord_smoothed
	global ensemble_live_chord_observations, ensemble_live_last_chroma
	global ensemble_live_last_ranking, ensemble_live_harmony_valid
	global ensemble_live_chord_locked, ensemble_live_chord
	global ensemble_live_chord_candidate, ensemble_live_chord_candidate_count
	global ensemble_live_chord_confidence, ensemble_live_chord_margin
	global ensemble_live_last_harmony_ms
	global ensemble_live_min_chord_confidence, ensemble_live_min_chord_margin
	global ensemble_live_required_candidate_wins
	global ensemble_live_safe_since_ms, ensemble_live_stable_bars

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_ensure_init(nowMs)
	evidence := ensemble_live_clamp(evidence + 0.0, 0.0, 1.0)
	accumulated := ensemble_live_accumulate_chroma(nowMs, chroma, evidence)
	ranking := ensemble_live_score_chords(accumulated)
	ensemble_live_last_chroma := ensemble_live_copy_chroma(accumulated)
	ensemble_live_last_ranking := ranking
	if(!ensemble_live_active)
		return {"accepted":0, "reason":"inactive", "ranking":ranking}

	alpha := ensemble_live_chord_observations = 0 ? 1.0
		: ensemble_live_clamp(0.16 + 0.24 * evidence, 0.16, 0.40)
	Loop, % ranking.Length()
	{
		entry := ranking[A_Index]
		previous := ensemble_live_chord_smoothed.HasKey(entry.name)
			? ensemble_live_chord_smoothed[entry.name] : 0.0
		ensemble_live_chord_smoothed[entry.name] := previous * (1.0 - alpha)
			+ entry.score * alpha
	}
	ensemble_live_chord_observations += 1
	smoothed := ensemble_live_rank_score_object(ensemble_live_chord_smoothed)
	rawName := ranking.best
	smoothName := smoothed.best
	rawConfidence := ranking.confidence
	rawMargin := ranking.margin
	smoothConfidence := smoothed.confidence
	smoothMargin := smoothed.margin
	rawReliable := rawName != "N"
		&& ranking.activeCount >= 2 && evidence >= 0.35
		&& rawConfidence >= ensemble_live_min_chord_confidence
		&& rawMargin >= ensemble_live_min_chord_margin
	smoothedReady := rawName = smoothName
		&& smoothConfidence >= ensemble_live_min_chord_confidence
		&& smoothMargin >= ensemble_live_min_chord_margin

	if(rawReliable)
	{
		if(ensemble_live_chord_locked && rawName = ensemble_live_chord)
		{
			; A raw same-chord frame is not enough to lower the confirmed public
			; metrics below their own output gate.  Weak smoothed evidence is neutral;
			; if it persists, the confirmed chord expires through the TTL instead of
			; repeatedly resetting the one-bar join window every 80 ms.
			if(smoothName = rawName
			&& smoothConfidence >= ensemble_live_min_chord_confidence
			&& smoothMargin >= ensemble_live_min_chord_margin)
			{
				ensemble_live_chord_candidate := rawName
				ensemble_live_chord_candidate_count := ensemble_live_required_candidate_wins
				ensemble_live_harmony_valid := 1
				ensemble_live_last_harmony_ms := nowMs
				ensemble_live_chord_confidence := Min(rawConfidence, smoothConfidence)
				ensemble_live_chord_margin := Min(rawMargin, smoothMargin)
			}
		}
		else
		{
			if(rawName != smoothName)
			{
				ensemble_live_chord_candidate := rawName
				ensemble_live_chord_candidate_count := 0
			}
			else if(ensemble_live_chord_candidate = rawName)
				ensemble_live_chord_candidate_count += 1
			else
			{
				ensemble_live_chord_candidate := rawName
				ensemble_live_chord_candidate_count := 1
			}
			; Only a confirmed candidate may refresh the confirmed-harmony clock.
			; Oscillating plausible candidates cannot keep an unrelated old chord
			; alive indefinitely.
			if(smoothedReady
			&& ensemble_live_chord_candidate_count >= ensemble_live_required_candidate_wins)
			{
				chordChanged := ensemble_live_chord_locked
					&& ensemble_live_chord != rawName
				ensemble_live_chord := rawName
				ensemble_live_chord_locked := 1
				ensemble_live_harmony_valid := 1
				ensemble_live_last_harmony_ms := nowMs
				ensemble_live_chord_confidence := Min(rawConfidence, smoothConfidence)
				ensemble_live_chord_margin := Min(rawMargin, smoothMargin)
				if(chordChanged)
				{
					ensemble_live_safe_since_ms := 0
					ensemble_live_stable_bars := 0.0
				}
			}
			else if(!ensemble_live_chord_locked)
			{
				ensemble_live_chord_locked := 0
				ensemble_live_harmony_valid := 0
			}
		}
	}
	else
	{
		; A quiet, single-note or transitional frame is missing evidence, not proof
		; that the confirmed harmony disappeared.  Keep the last reliable chord;
		; ensemble_live_tick() expires it only after a sustained timeout.
		if(!ensemble_live_chord_locked)
			ensemble_live_harmony_valid := 0
		if(evidence >= 0.35 && ranking.activeCount >= 2
		&& ensemble_live_chord_candidate_count > 0)
			ensemble_live_chord_candidate_count -= 1
	}
	ensemble_live_update_state(nowMs)
	return {"accepted":rawReliable ? 1 : 0
		, "chordReady":ensemble_live_chord_locked ? 1 : 0
		, "chord":ensemble_live_chord, "candidate":rawName
		, "confidence":ensemble_live_chord_confidence
		, "margin":ensemble_live_chord_margin
		, "ranking":ranking, "smoothed":smoothed}
}

ensemble_live_observe_beat_candidates(nowMs, candidates)
{
	global ensemble_live_active, ensemble_live_beat_locked
	global ensemble_live_beat_ms, ensemble_live_beat_anchor_ms
	global ensemble_live_beat_confidence, ensemble_live_beat_phase_error_beats
	global ensemble_live_last_beat_ms, ensemble_live_beat_candidate_ms
	global ensemble_live_beat_candidate_anchor_ms
	global ensemble_live_beat_candidate_since_ms
	global ensemble_live_beat_candidate_confidence
	global ensemble_live_beat_candidate_phase_error_beats
	global ensemble_live_beat_candidate_count, ensemble_live_beat_observations
	global ensemble_live_min_beat_confidence
	global ensemble_live_max_phase_error_beats
	global ensemble_live_required_candidate_wins
	global ensemble_live_provisional_beat_confidence
	global ensemble_live_provisional_beat_phase_error_beats
	global ensemble_live_provisional_beat_wins, ensemble_live_beat_match_tolerance
	global ensemble_live_min_provisional_beat_ms
	global ensemble_live_meter_locked, ensemble_live_meter
	global ensemble_live_downbeat_phase, ensemble_live_meter_confidence
	global ensemble_live_last_meter_ms, ensemble_live_meter_candidate
	global ensemble_live_meter_candidate_phase, ensemble_live_meter_candidate_count
	global ensemble_live_meter_candidate_confidence

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_ensure_init(nowMs)
	best := ""
	bestScore := -999999.0
	if(IsObject(candidates))
	{
		For _, item in candidates
		{
			parsed := ensemble_live_parse_beat_candidate(nowMs, item)
			if(!IsObject(parsed))
				continue
			score := parsed.confidence
			if(ensemble_live_beat_ms > 0.0)
			{
				tempoError := Abs(Log(parsed.beatMs / ensemble_live_beat_ms))
				score -= Min(0.42, tempoError * 0.72)
				score -= Max(0.0, parsed.phaseErrorBeats
					- ensemble_live_max_phase_error_beats) * 0.60
			}
			if(score > bestScore)
			{
				bestScore := score
				best := parsed
			}
		}
	}
	if(!IsObject(best))
	{
		ensemble_live_beat_candidate_count := 0
		ensemble_live_beat_candidate_since_ms := 0.0
		ensemble_live_beat_candidate_confidence := 0.0
		ensemble_live_beat_candidate_phase_error_beats := 1.0
		if(!ensemble_live_beat_locked)
		{
			ensemble_live_beat_confidence := 0.0
			ensemble_live_beat_phase_error_beats := 1.0
		}
		ensemble_live_update_state(nowMs)
		return {"accepted":0, "reason":"no_beat_candidate"}
	}

	candidateAlignedAnchor := ensemble_live_beat_candidate_ms > 0.0
		? ensemble_live_align_anchor(best.anchorMs
			, ensemble_live_beat_candidate_anchor_ms, best.beatMs)
		: best.anchorMs
	candidateAnchorError := ensemble_live_beat_candidate_ms > 0.0
		? Abs(candidateAlignedAnchor - ensemble_live_beat_candidate_anchor_ms)
			/ Max(1.0, best.beatMs) : 0.0
	sameCandidate := ensemble_live_beat_candidate_ms > 0.0
		&& Abs(best.beatMs - ensemble_live_beat_candidate_ms)
			/ ensemble_live_beat_candidate_ms <= ensemble_live_beat_match_tolerance
		&& best.phaseErrorBeats <= ensemble_live_max_phase_error_beats
		&& candidateAnchorError <= ensemble_live_max_phase_error_beats
	if(sameCandidate)
	{
		ensemble_live_beat_candidate_count += 1
		ensemble_live_beat_candidate_ms := ensemble_live_beat_candidate_ms * 0.72
			+ best.beatMs * 0.28
		ensemble_live_beat_candidate_anchor_ms := ensemble_live_beat_candidate_anchor_ms
			* 0.72 + candidateAlignedAnchor * 0.28
		ensemble_live_beat_candidate_confidence := ensemble_live_beat_candidate_confidence
			* 0.55 + best.confidence * 0.45
		ensemble_live_beat_candidate_phase_error_beats := ensemble_live_beat_candidate_phase_error_beats
			* 0.55
			+ best.phaseErrorBeats * 0.45
	}
	else
	{
		ensemble_live_beat_candidate_ms := best.beatMs
		ensemble_live_beat_candidate_anchor_ms := best.anchorMs
		ensemble_live_beat_candidate_since_ms := nowMs
		ensemble_live_beat_candidate_confidence := best.confidence
		ensemble_live_beat_candidate_phase_error_beats := best.phaseErrorBeats
		ensemble_live_beat_candidate_count := 1
	}
	ensemble_live_beat_observations += 1
	strictWins := ensemble_live_beat_locked
		? ensemble_live_required_candidate_wins + 1
		: ensemble_live_required_candidate_wins
	strictReady := ensemble_live_beat_candidate_count >= strictWins
		&& ensemble_live_beat_candidate_confidence >= ensemble_live_min_beat_confidence
		&& ensemble_live_beat_candidate_phase_error_beats
			<= ensemble_live_max_phase_error_beats
	provisionalReady := ensemble_live_beat_candidate_count >= ensemble_live_provisional_beat_wins
		&& ensemble_live_beat_candidate_confidence
			>= ensemble_live_provisional_beat_confidence
		&& ensemble_live_beat_candidate_phase_error_beats
			<= ensemble_live_provisional_beat_phase_error_beats
		&& ensemble_live_beat_candidate_ms >= ensemble_live_min_provisional_beat_ms
	switchDwellMs := ensemble_live_beat_locked
		? Max(800.0, ensemble_live_beat_ms * Max(2, ensemble_live_meter)) : 0.0
	switchDwellReady := !ensemble_live_beat_locked
		|| (ensemble_live_beat_candidate_since_ms > 0
			&& nowMs - ensemble_live_beat_candidate_since_ms >= switchDwellMs)
	subdivisionMatch := ensemble_live_beat_locked && ensemble_live_beat_ms > 0.0
		&& best.beatMs < ensemble_live_beat_ms
		&& Abs(best.beatMs * 2.0 - ensemble_live_beat_ms)
			/ ensemble_live_beat_ms <= ensemble_live_beat_match_tolerance
		&& best.confidence >= ensemble_live_provisional_beat_confidence
		&& best.phaseErrorBeats <= ensemble_live_provisional_beat_phase_error_beats
	confirmedAlignedAnchor := ensemble_live_beat_locked && ensemble_live_beat_ms > 0.0
		? ensemble_live_align_anchor(best.anchorMs
			, ensemble_live_beat_anchor_ms, best.beatMs) : best.anchorMs
	confirmedAnchorError := ensemble_live_beat_locked && ensemble_live_beat_ms > 0.0
		? Abs(confirmedAlignedAnchor - ensemble_live_beat_anchor_ms)
			/ Max(1.0, best.beatMs) : 0.0
	matchesConfirmed := ensemble_live_beat_locked && ensemble_live_beat_ms > 0.0
		&& Abs(best.beatMs - ensemble_live_beat_ms) / ensemble_live_beat_ms
			<= ensemble_live_beat_match_tolerance
		&& best.phaseErrorBeats <= ensemble_live_max_phase_error_beats
		&& confirmedAnchorError <= ensemble_live_max_phase_error_beats
	if(subdivisionMatch)
	{
		; A dense melody often makes eighth-note attacks win after a quarter-note
		; clock is already confirmed.  Treat the exact 2x pulse as supporting
		; subdivision evidence; never replace the public beat/meter with 240 BPM.
		ensemble_live_beat_confidence := ensemble_live_beat_confidence * 0.82
			+ best.confidence * 0.18
		ensemble_live_beat_phase_error_beats := ensemble_live_beat_phase_error_beats
			* 0.82 + best.phaseErrorBeats * 0.18
		ensemble_live_last_beat_ms := nowMs
	}
	else if(matchesConfirmed)
	{
		ensemble_live_beat_ms := ensemble_live_beat_ms * 0.82 + best.beatMs * 0.18
		ensemble_live_beat_anchor_ms := ensemble_live_beat_anchor_ms * 0.85
			+ confirmedAlignedAnchor * 0.15
		ensemble_live_beat_confidence := ensemble_live_beat_confidence * 0.72
			+ best.confidence * 0.28
		ensemble_live_beat_phase_error_beats := ensemble_live_beat_phase_error_beats
			* 0.72
			+ best.phaseErrorBeats * 0.28
		ensemble_live_last_beat_ms := nowMs
	}
	else if((strictReady || provisionalReady) && switchDwellReady)
	{
		switchingBeat := ensemble_live_beat_locked ? 1 : 0
		ensemble_live_beat_ms := ensemble_live_beat_candidate_ms
		ensemble_live_beat_anchor_ms := ensemble_live_beat_candidate_anchor_ms
		ensemble_live_beat_confidence := ensemble_live_beat_candidate_confidence
		ensemble_live_beat_phase_error_beats := ensemble_live_beat_candidate_phase_error_beats
		ensemble_live_beat_locked := 1
		ensemble_live_last_beat_ms := nowMs
		if(switchingBeat)
		{
			; A new tempo/phase invalidates the old downbeat coordinate system.
			ensemble_live_meter_locked := 0
			ensemble_live_meter := 0
			ensemble_live_downbeat_phase := 0
			ensemble_live_meter_confidence := 0.0
			ensemble_live_last_meter_ms := 0
			ensemble_live_meter_candidate := 0
			ensemble_live_meter_candidate_phase := 0
			ensemble_live_meter_candidate_count := 0
			ensemble_live_meter_candidate_confidence := 0.0
		}
	}
	else if(!ensemble_live_beat_locked)
	{
		; Expose the current candidate in diagnostics without treating it as a
		; confirmed clock.  A later outlier cannot erase an already confirmed beat.
		ensemble_live_beat_ms := ensemble_live_beat_candidate_ms
		ensemble_live_beat_anchor_ms := ensemble_live_beat_candidate_anchor_ms
		ensemble_live_beat_confidence := ensemble_live_beat_candidate_confidence
		ensemble_live_beat_phase_error_beats := ensemble_live_beat_candidate_phase_error_beats
	}
	reliable := ensemble_live_beat_locked ? 1 : 0
	ensemble_live_update_state(nowMs)
	return {"accepted":reliable ? 1 : 0, "beatMs":ensemble_live_beat_ms
		, "bpm":ensemble_live_beat_ms > 0 ? 60000.0 / ensemble_live_beat_ms : 0.0
		, "anchorMs":ensemble_live_beat_anchor_ms
		, "confidence":ensemble_live_beat_confidence
		, "phaseErrorBeats":ensemble_live_beat_phase_error_beats
		, "candidateWins":ensemble_live_beat_candidate_count}
}

ensemble_live_observe_meter_candidates(nowMs, candidates)
{
	global ensemble_live_active, ensemble_live_meter_locked
	global ensemble_live_meter, ensemble_live_downbeat_phase
	global ensemble_live_meter_confidence, ensemble_live_last_meter_ms
	global ensemble_live_meter_candidate, ensemble_live_meter_candidate_phase
	global ensemble_live_meter_candidate_confidence
	global ensemble_live_meter_candidate_count, ensemble_live_meter_observations
	global ensemble_live_min_meter_confidence
	global ensemble_live_required_candidate_wins
	global ensemble_live_safe_since_ms, ensemble_live_stable_bars

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_ensure_init(nowMs)
	best := ""
	bestScore := -999999.0
	if(IsObject(candidates))
	{
		For _, item in candidates
		{
			parsed := ensemble_live_parse_meter_candidate(item)
			if(!IsObject(parsed))
				continue
			score := parsed.confidence
			if(parsed.meter = ensemble_live_meter
			&& parsed.downbeatPhase = ensemble_live_downbeat_phase)
				score += 0.05
			if(score > bestScore)
			{
				bestScore := score
				best := parsed
			}
		}
	}
	if(!IsObject(best))
	{
		ensemble_live_meter_candidate_count := 0
		ensemble_live_meter_candidate_confidence := 0.0
		if(!ensemble_live_meter_locked)
			ensemble_live_meter_confidence := 0.0
		ensemble_live_update_state(nowMs)
		return {"accepted":0, "reason":"no_meter_candidate"}
	}
	if(ensemble_live_meter_candidate = best.meter
	&& ensemble_live_meter_candidate_phase = best.downbeatPhase)
	{
		ensemble_live_meter_candidate_count += 1
		ensemble_live_meter_candidate_confidence := ensemble_live_meter_candidate_confidence
			* 0.58
			+ best.confidence * 0.42
	}
	else
	{
		ensemble_live_meter_candidate := best.meter
		ensemble_live_meter_candidate_phase := best.downbeatPhase
		ensemble_live_meter_candidate_confidence := best.confidence
		ensemble_live_meter_candidate_count := 1
	}
	ensemble_live_meter_observations += 1
	matchesConfirmed := ensemble_live_meter_locked
		&& ensemble_live_meter = best.meter
		&& ensemble_live_downbeat_phase = best.downbeatPhase
	if(matchesConfirmed && best.confidence >= ensemble_live_min_meter_confidence)
	{
		ensemble_live_meter_confidence := ensemble_live_meter_confidence * 0.72
			+ best.confidence * 0.28
		ensemble_live_last_meter_ms := nowMs
	}
	switchWins := ensemble_live_meter_locked
		? ensemble_live_required_candidate_wins + 1
		: ensemble_live_required_candidate_wins
	candidateReady := ensemble_live_meter_candidate_count >= switchWins
		&& ensemble_live_meter_candidate_confidence >= ensemble_live_min_meter_confidence
	if(!matchesConfirmed && candidateReady)
	{
		meterChanged := ensemble_live_meter_locked
			&& (ensemble_live_meter != ensemble_live_meter_candidate
				|| ensemble_live_downbeat_phase != ensemble_live_meter_candidate_phase)
		ensemble_live_meter := ensemble_live_meter_candidate
		ensemble_live_downbeat_phase := ensemble_live_meter_candidate_phase
		ensemble_live_meter_confidence := ensemble_live_meter_candidate_confidence
		ensemble_live_meter_locked := 1
		ensemble_live_last_meter_ms := nowMs
		if(meterChanged)
		{
			ensemble_live_safe_since_ms := 0
			ensemble_live_stable_bars := 0.0
		}
	}
	else if(!ensemble_live_meter_locked)
	{
		ensemble_live_meter := ensemble_live_meter_candidate
		ensemble_live_downbeat_phase := ensemble_live_meter_candidate_phase
		ensemble_live_meter_confidence := ensemble_live_meter_candidate_confidence
	}
	reliable := ensemble_live_meter_locked ? 1 : 0
	ensemble_live_update_state(nowMs)
	return {"accepted":reliable ? 1 : 0, "meter":ensemble_live_meter
		, "downbeatPhase":ensemble_live_downbeat_phase
		, "confidence":ensemble_live_meter_confidence
		, "candidateWins":ensemble_live_meter_candidate_count}
}

ensemble_live_observe_timing(nowMs, beatCandidates, meterCandidates := "")
{
	beatResult := ensemble_live_observe_beat_candidates(nowMs, beatCandidates)
	if(IsObject(meterCandidates))
		meterResult := ensemble_live_observe_meter_candidates(nowMs, meterCandidates)
	else
		meterResult := {"accepted":0, "reason":"not_observed"}
	ensemble_live_tick(nowMs)
	return {"beat":beatResult, "meter":meterResult
		, "snapshot":ensemble_live_snapshot(nowMs)}
}

ensemble_live_tick(nowMs)
{
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_beat_locked, ensemble_live_last_beat_ms
	global ensemble_live_meter_locked, ensemble_live_last_meter_ms
	global ensemble_live_harmony_valid, ensemble_live_chord_locked
	global ensemble_live_last_harmony_ms
	global ensemble_live_beat_timeout_ms, ensemble_live_meter_timeout_ms
	global ensemble_live_harmony_timeout_ms
	global ensemble_live_beat_ms, ensemble_live_meter
	global ensemble_live_beat_candidate_count
	global ensemble_live_meter_candidate_count

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_ensure_init(nowMs)
	if(!ensemble_live_active)
	{
		ensemble_live_state := "idle"
		return ensemble_live_snapshot(nowMs)
	}
	meterBeats := ensemble_live_meter > 0 ? ensemble_live_meter : 4
	adaptiveBeatTimeout := Max(ensemble_live_beat_timeout_ms
		, Min(6500.0, ensemble_live_beat_ms * meterBeats * 1.35))
	adaptiveMeterTimeout := Max(ensemble_live_meter_timeout_ms
		, Min(9000.0, ensemble_live_beat_ms * meterBeats * 2.0))
	adaptiveHarmonyTimeout := Max(ensemble_live_harmony_timeout_ms
		, Min(6500.0, ensemble_live_beat_ms * meterBeats * 1.60))
	if(ensemble_live_beat_locked && nowMs - ensemble_live_last_beat_ms
		> adaptiveBeatTimeout)
	{
		ensemble_live_beat_locked := 0
		ensemble_live_beat_candidate_count := 0
	}
	if(ensemble_live_meter_locked && nowMs - ensemble_live_last_meter_ms
		> adaptiveMeterTimeout)
	{
		ensemble_live_meter_locked := 0
		ensemble_live_meter_candidate_count := 0
	}
	if(ensemble_live_harmony_valid && nowMs - ensemble_live_last_harmony_ms
		> adaptiveHarmonyTimeout)
	{
		ensemble_live_harmony_valid := 0
		ensemble_live_chord_locked := 0
	}
	ensemble_live_update_state(nowMs)
	return ensemble_live_snapshot(nowMs)
}

ensemble_live_update_state(nowMs)
{
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_state_since_ms, ensemble_live_beat_locked
	global ensemble_live_meter_locked, ensemble_live_harmony_valid
	global ensemble_live_safe_since_ms, ensemble_live_stable_bars
	global ensemble_live_beat_ms, ensemble_live_meter
	global ensemble_live_recover_until_ms, ensemble_live_lock_loss_count
	global ensemble_live_listen_bars, ensemble_live_last_slot_token
	global ensemble_live_last_plan
	global ensemble_live_chord_locked, ensemble_live_chord
	global ensemble_live_meter_confidence
	global ensemble_live_beat_phase_error_beats
	global ensemble_live_min_meter_confidence
	global ensemble_live_max_phase_error_beats
	global ensemble_live_join_cue_pending

	previous := ensemble_live_state
	if(!ensemble_live_active)
		newState := "idle"
	else
	{
		allTracked := ensemble_live_beat_locked && ensemble_live_meter_locked
			&& ensemble_live_harmony_valid && ensemble_live_chord_locked
			&& ensemble_live_chord != "N"
			&& ensemble_live_meter_confidence >= ensemble_live_min_meter_confidence
			&& ensemble_live_beat_phase_error_beats <= ensemble_live_max_phase_error_beats
		if(allTracked)
		{
			if(ensemble_live_safe_since_ms <= 0)
				ensemble_live_safe_since_ms := nowMs
			barMs := Max(1.0, ensemble_live_beat_ms * Max(1, ensemble_live_meter))
			ensemble_live_stable_bars := Max(0.0
				, (nowMs - ensemble_live_safe_since_ms) / barMs)
			if(nowMs < ensemble_live_recover_until_ms)
				newState := "recovering"
			else if(ensemble_live_stable_bars >= ensemble_live_listen_bars)
				newState := "joining"
			else
				newState := "harmony_locked"
		}
		else
		{
			ensemble_live_safe_since_ms := 0
			ensemble_live_stable_bars := 0.0
			if(previous = "joining" || previous = "harmony_locked")
			{
				barMs := ensemble_live_beat_ms > 0 && ensemble_live_meter > 0
					? ensemble_live_beat_ms * ensemble_live_meter : 1200.0
				ensemble_live_recover_until_ms := nowMs + Max(600.0, barMs)
				ensemble_live_lock_loss_count += 1
			}
			if(nowMs < ensemble_live_recover_until_ms)
				newState := "recovering"
			else if(ensemble_live_beat_locked)
				newState := "beat_locked"
			else
				newState := "listening"
		}
	}
	if(newState != previous)
	{
		ensemble_live_state := newState
		ensemble_live_state_since_ms := nowMs
		if(newState = "joining")
			ensemble_live_join_cue_pending := 1
		else
		{
			ensemble_live_join_cue_pending := 0
			ensemble_live_last_slot_token := ""
			ensemble_live_last_plan := ensemble_live_rest_plan(nowMs
				, "state_" newState)
		}
	}
}

ensemble_live_arrangement_plan(nowMs, context := "")
{
	global ensemble_live_source_token, ensemble_live_active
	global ensemble_live_state, ensemble_live_beat_locked
	global ensemble_live_meter_locked, ensemble_live_harmony_valid
	global ensemble_live_chord_locked, ensemble_live_chord
	global ensemble_live_beat_ms, ensemble_live_beat_anchor_ms
	global ensemble_live_meter, ensemble_live_downbeat_phase
	global ensemble_live_max_phase_error_beats, ensemble_live_stable_bars
	global ensemble_live_expand_bars, ensemble_live_last_slot_token
	global ensemble_live_chord_confidence, ensemble_live_chord_margin
	global ensemble_live_beat_confidence
	global ensemble_live_meter_confidence
	global ensemble_live_min_meter_confidence
	global ensemble_live_low_activity_limit
	global ensemble_live_melody_activity_limit
	global ensemble_live_plan_count, ensemble_live_suppressed_count
	global ensemble_live_last_plan
	global ensemble_live_join_cue_pending

	nowMs := ensemble_live_now(nowMs)
	ensemble_live_tick(nowMs)
	fallbackMode := ensemble_live_melody_fallback_ready(nowMs)
	reason := ensemble_live_output_block_reason(nowMs)
	if(reason != "")
	{
		ensemble_live_suppressed_count += 1
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs, reason))
	}
	; Keep the thresholds at the final planning boundary as defense in depth.
	if(ensemble_live_meter_confidence < ensemble_live_min_meter_confidence)
	{
		ensemble_live_suppressed_count += 1
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "confidence_gate"))
	}
	lookAheadMs := ensemble_live_context_value(context, "lookAheadMs", 0.0)
	lookAheadMs := ensemble_live_clamp(lookAheadMs, 0.0
		, ensemble_live_beat_ms * ensemble_live_max_phase_error_beats)
	targetMs := nowMs + lookAheadMs
	gridFloat := (targetMs - ensemble_live_beat_anchor_ms) / ensemble_live_beat_ms
	gridIndex := Round(gridFloat)
	dueMs := ensemble_live_beat_anchor_ms + gridIndex * ensemble_live_beat_ms
	phaseError := Abs(targetMs - dueMs) / ensemble_live_beat_ms
	if(phaseError > ensemble_live_max_phase_error_beats)
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "off_grid", dueMs))
	phase := ensemble_live_positive_mod(gridIndex - ensemble_live_downbeat_phase
		, ensemble_live_meter)
	if(fallbackMode)
		return ensemble_live_melody_fallback_plan(nowMs, context, gridIndex
			, dueMs, phase)
	joinCue := ensemble_live_join_cue_pending ? 1 : 0
	action := "rest"
	slotRole := "rest"
	if(joinCue)
	{
		action := "bass"
		; Reuse the normal downbeat identity when the first cue lands there; this
		; prevents the same bar/phase from being queued once as join and again as bass.
		slotRole := "join"
		if(phase = 0)
			slotRole := "bass"
	}
	else if(phase = 0)
	{
		action := "bass"
		slotRole := "bass"
	}
	else if(ensemble_live_stable_bars >= ensemble_live_expand_bars)
	{
		if(ensemble_live_meter = 4 && phase = 2)
		{
			action := "support"
			slotRole := "support"
		}
		else if(ensemble_live_meter = 6 && phase = 3)
		{
			action := "support"
			slotRole := "support"
		}
	}
	if(action = "rest")
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "sparse_slot", dueMs))
	barIndex := Floor((gridIndex - ensemble_live_downbeat_phase)
		/ ensemble_live_meter)
	suppress := ensemble_live_context_value(context, "suppress", 0)
	lowActivity := ensemble_live_clamp(ensemble_live_context_value(context
		, "lowActivity", 0.0), 0.0, 1.0)
	melodyActivity := ensemble_live_clamp(ensemble_live_context_value(context
		, "melodyActivity", 0.0), 0.0, 1.0)
	melodyNote := ensemble_live_context_value(context, "melodyNote", -1)
	opponentBassActive := ensemble_live_context_value(context
		, "opponentBassActive", 0)
	if(suppress)
		restReason := "context_suppressed"
	else if(opponentBassActive || lowActivity >= ensemble_live_low_activity_limit)
	{
		; Low-frequency energy means a root would double the other performer.  It
		; is a voicing decision, not a permanent veto.  Every bass/join slot moves
		; to one quiet upper chord tone, so a bass-heavy song cannot starve output.
		if(slotRole = "join" || slotRole = "bass")
		{
			action := "upper"
			restReason := ""
		}
		else
			restReason := "melody_busy"
	}
	else if(melodyNote >= 0 && melodyNote <= 6)
	{
		if(slotRole = "join" || slotRole = "bass")
		{
			action := "upper"
			restReason := ""
		}
		else
			restReason := "low_melody_collision"
	}
	else if(action = "support"
	&& melodyActivity >= ensemble_live_melody_activity_limit)
		restReason := "melody_busy"
	else
		restReason := ""
	; Slot identity stays fixed even when live context changes bass into an upper
	; response, so one musical position can never enter the queue twice.
	token := barIndex "|" phase "|" slotRole
	if(token = ensemble_live_last_slot_token)
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "duplicate_slot", dueMs, token))
	if(restReason != "")
	{
		; The scheduler evaluates ahead of the audio capture callback.  Let a
		; temporarily stale context retry until the actual grid time, then commit
		; the deliberate collision rest so it can never become a late note.
		if(nowMs >= dueMs - 4.0)
			ensemble_live_last_slot_token := token
		ensemble_live_suppressed_count += 1
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, restReason, dueMs, token))
	}
	notes := ensemble_live_notes_for_chord(ensemble_live_chord, action)
	if(!IsObject(notes) || !notes.HasKey("noteIndices")
	|| !IsObject(notes.noteIndices) || notes.noteIndices.Length() < 1
	|| notes.noteIndices.Length() > 2)
	{
		if(nowMs >= dueMs - 4.0)
			ensemble_live_last_slot_token := token
		ensemble_live_suppressed_count += 1
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "no_safe_voicing", dueMs, token))
	}
	confidence := Min(ensemble_live_chord_confidence
		, Min(ensemble_live_beat_confidence, ensemble_live_meter_confidence))
	; An emitted plan owns this musical slot immediately; duplicate scheduler
	; ticks may not enqueue it again.
	ensemble_live_last_slot_token := token
	plan := {"source":ensemble_live_source_token, "emit":1, "action":action
		, "reason":"", "atMs":nowMs, "dueMs":dueMs, "token":token
		, "joinCue":joinCue
		, "gridIndex":gridIndex, "barIndex":barIndex, "beatInBar":phase
		, "chord":ensemble_live_chord, "noteIndices":notes.noteIndices
		, "pitchClasses":notes.pitchClasses, "confidence":confidence
		, "durationMs":Round(Min(180.0, Max(90.0, ensemble_live_beat_ms * 0.30)))}
	ensemble_live_plan_count += 1
	ensemble_live_last_plan := plan
	return plan
}

ensemble_live_melody_fallback_ready(nowMs := 0)
{
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_state_since_ms, ensemble_live_beat_locked
	global ensemble_live_meter_locked, ensemble_live_beat_ms, ensemble_live_meter
	global ensemble_live_meter_confidence, ensemble_live_beat_phase_error_beats
	global ensemble_live_min_meter_confidence, ensemble_live_max_phase_error_beats
	global ensemble_live_fallback_listen_bars

	nowMs := ensemble_live_now(nowMs)
	if(!ensemble_live_active || ensemble_live_state != "beat_locked"
	|| !ensemble_live_beat_locked || !ensemble_live_meter_locked
	|| ensemble_live_beat_ms <= 0 || ensemble_live_meter <= 0
	|| ensemble_live_meter_confidence < ensemble_live_min_meter_confidence
	|| ensemble_live_beat_phase_error_beats > ensemble_live_max_phase_error_beats)
		return 0
	barMs := ensemble_live_beat_ms * ensemble_live_meter
	return nowMs - ensemble_live_state_since_ms
		>= barMs * ensemble_live_fallback_listen_bars ? 1 : 0
}

ensemble_live_melody_fallback_plan(nowMs, context, gridIndex, dueMs, phase)
{
	global ensemble_live_source_token, ensemble_live_meter
	global ensemble_live_downbeat_phase, ensemble_live_last_slot_token
	global ensemble_live_beat_ms, ensemble_live_beat_confidence
	global ensemble_live_meter_confidence, ensemble_live_plan_count
	global ensemble_live_last_plan, ensemble_live_suppressed_count

	; Without a confirmed chord, only answer once per bar.  Doubling the detected
	; melody at another octave preserves pitch class and avoids inventing harmony.
	if(phase != 0)
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "fallback_sparse_slot", dueMs))
	melodyNote := Round(ensemble_live_context_value(context, "melodyNote", -1))
	if(melodyNote < 0 || melodyNote > 20)
	{
		ensemble_live_suppressed_count += 1
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "fallback_no_melody", dueMs))
	}
	; Prefer the middle/upper registers so the fallback cannot collide with a
	; bass-heavy peer.  Every result remains exactly seven scale keys away.
	supportNote := melodyNote <= 13 ? melodyNote + 7 : melodyNote - 7
	barIndex := Floor((gridIndex - ensemble_live_downbeat_phase)
		/ ensemble_live_meter)
	token := barIndex "|" phase "|melody_fallback"
	if(token = ensemble_live_last_slot_token)
		return ensemble_live_remember_plan(ensemble_live_rest_plan(nowMs
			, "duplicate_slot", dueMs, token))
	notes := Array()
	notes.Push(supportNote)
	ensemble_live_last_slot_token := token
	confidence := Min(ensemble_live_beat_confidence
		, ensemble_live_meter_confidence)
	plan := {"source":ensemble_live_source_token, "emit":1, "action":"octave"
		, "reason":"melody_fallback", "atMs":nowMs, "dueMs":dueMs
		, "token":token, "joinCue":0, "gridIndex":gridIndex
		, "barIndex":barIndex, "beatInBar":phase, "chord":"N"
		, "noteIndices":notes, "pitchClasses":Array(), "confidence":confidence
		, "durationMs":Round(Min(160.0, Max(85.0, ensemble_live_beat_ms * 0.26)))}
	ensemble_live_plan_count += 1
	ensemble_live_last_plan := plan
	return plan
}

ensemble_live_ack_plan(plan)
{
	global ensemble_live_join_cue_pending
	; Consume the one-shot join cue only after the scheduler actually delivered
	; its key-down batch.  A focus clear, stale drop or internal emit rejection
	; leaves the cue armed for the next grid instead of silently losing first sound.
	if(IsObject(plan) && plan.HasKey("joinCue") && plan.joinCue)
		ensemble_live_join_cue_pending := 0
}

ensemble_live_plan(nowMs, context := "")
{
	return ensemble_live_arrangement_plan(nowMs, context)
}

ensemble_live_snapshot(nowMs := 0)
{
	global ensemble_live_source_token, ensemble_live_initialized
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_state_since_ms, ensemble_live_start_ms
	global ensemble_live_stop_reason, ensemble_live_recover_until_ms
	global ensemble_live_safe_since_ms, ensemble_live_stable_bars
	global ensemble_live_beat_locked, ensemble_live_beat_ms
	global ensemble_live_beat_anchor_ms, ensemble_live_beat_confidence
	global ensemble_live_beat_phase_error_beats, ensemble_live_last_beat_ms
	global ensemble_live_beat_candidate_count, ensemble_live_beat_observations
	global ensemble_live_beat_candidate_ms, ensemble_live_beat_candidate_anchor_ms
	global ensemble_live_beat_candidate_since_ms
	global ensemble_live_beat_candidate_confidence
	global ensemble_live_beat_candidate_phase_error_beats
	global ensemble_live_meter_locked, ensemble_live_meter
	global ensemble_live_downbeat_phase, ensemble_live_meter_confidence
	global ensemble_live_last_meter_ms, ensemble_live_meter_candidate_count
	global ensemble_live_meter_candidate, ensemble_live_meter_candidate_phase
	global ensemble_live_meter_candidate_confidence
	global ensemble_live_meter_observations
	global ensemble_live_harmony_valid, ensemble_live_chord_locked
	global ensemble_live_chord, ensemble_live_chord_candidate
	global ensemble_live_chord_candidate_count, ensemble_live_chord_confidence
	global ensemble_live_chord_margin, ensemble_live_last_harmony_ms
	global ensemble_live_chord_observations, ensemble_live_last_chroma
	global ensemble_live_last_plan, ensemble_live_plan_count
	global ensemble_live_suppressed_count, ensemble_live_lock_loss_count
	global ensemble_live_min_beat_confidence, ensemble_live_min_meter_confidence
	global ensemble_live_min_chord_confidence, ensemble_live_min_chord_margin
	global ensemble_live_max_phase_error_beats
	global ensemble_live_required_candidate_wins, ensemble_live_listen_bars
	global ensemble_live_fallback_listen_bars
	global ensemble_live_expand_bars
	global ensemble_live_provisional_beat_confidence
	global ensemble_live_provisional_beat_phase_error_beats
	global ensemble_live_provisional_beat_wins, ensemble_live_beat_match_tolerance
	global ensemble_live_min_provisional_beat_ms, ensemble_live_join_cue_pending

	nowMs := ensemble_live_now(nowMs)
	if(!ensemble_live_initialized)
		ensemble_live_init(nowMs)
	blockReason := ensemble_live_output_block_reason(nowMs)
	return {"source":ensemble_live_source_token, "nowMs":nowMs
		, "active":ensemble_live_active ? 1 : 0, "state":ensemble_live_state
		, "stateSinceMs":ensemble_live_state_since_ms
		, "startMs":ensemble_live_start_ms, "stopReason":ensemble_live_stop_reason
		, "beat":{"locked":ensemble_live_beat_locked ? 1 : 0
			, "beatMs":ensemble_live_beat_ms
			, "bpm":ensemble_live_beat_ms > 0 ? 60000.0 / ensemble_live_beat_ms : 0.0
			, "anchorMs":ensemble_live_beat_anchor_ms
			, "confidence":ensemble_live_beat_confidence
			, "phaseErrorBeats":ensemble_live_beat_phase_error_beats
			, "candidateWins":ensemble_live_beat_candidate_count
			, "candidateBeatMs":ensemble_live_beat_candidate_ms
			, "candidateAnchorMs":ensemble_live_beat_candidate_anchor_ms
			, "candidateSinceMs":ensemble_live_beat_candidate_since_ms
			, "candidateConfidence":ensemble_live_beat_candidate_confidence
			, "candidatePhaseErrorBeats":ensemble_live_beat_candidate_phase_error_beats
			, "observations":ensemble_live_beat_observations
			, "lastMs":ensemble_live_last_beat_ms}
		, "meter":{"locked":ensemble_live_meter_locked ? 1 : 0
			, "value":ensemble_live_meter, "downbeatPhase":ensemble_live_downbeat_phase
			, "confidence":ensemble_live_meter_confidence
			, "candidateWins":ensemble_live_meter_candidate_count
			, "candidateValue":ensemble_live_meter_candidate
			, "candidatePhase":ensemble_live_meter_candidate_phase
			, "candidateConfidence":ensemble_live_meter_candidate_confidence
			, "observations":ensemble_live_meter_observations
			, "lastMs":ensemble_live_last_meter_ms}
		, "harmony":{"valid":ensemble_live_harmony_valid ? 1 : 0
			, "chordReady":ensemble_live_chord_locked ? 1 : 0
			, "chord":ensemble_live_chord, "candidate":ensemble_live_chord_candidate
			, "confidence":ensemble_live_chord_confidence
			, "margin":ensemble_live_chord_margin
			, "candidateWins":ensemble_live_chord_candidate_count
			, "observations":ensemble_live_chord_observations
			, "lastMs":ensemble_live_last_harmony_ms
			, "chroma":ensemble_live_copy_chroma(ensemble_live_last_chroma)}
		, "safety":{"canEmit":blockReason = "" ? 1 : 0
			, "blockReason":blockReason, "safeSinceMs":ensemble_live_safe_since_ms
			, "stableBars":ensemble_live_stable_bars
			, "recoverUntilMs":ensemble_live_recover_until_ms
			, "thresholds":{"beatConfidence":ensemble_live_min_beat_confidence
				, "provisionalBeatConfidence":ensemble_live_provisional_beat_confidence
				, "provisionalBeatPhaseErrorBeats":ensemble_live_provisional_beat_phase_error_beats
				, "provisionalBeatWins":ensemble_live_provisional_beat_wins
				, "minProvisionalBeatMs":ensemble_live_min_provisional_beat_ms
				, "beatMatchTolerance":ensemble_live_beat_match_tolerance
				, "meterConfidence":ensemble_live_min_meter_confidence
				, "chordConfidence":ensemble_live_min_chord_confidence
				, "chordMargin":ensemble_live_min_chord_margin
				, "phaseErrorBeats":ensemble_live_max_phase_error_beats
				, "candidateWins":ensemble_live_required_candidate_wins
				, "listenBars":ensemble_live_listen_bars
				, "fallbackListenBars":ensemble_live_fallback_listen_bars
				, "expandBars":ensemble_live_expand_bars}}
		, "joinCuePending":ensemble_live_join_cue_pending ? 1 : 0
		, "lastPlan":ensemble_live_clone_object(ensemble_live_last_plan)
		, "counters":{"plans":ensemble_live_plan_count
			, "suppressed":ensemble_live_suppressed_count
			, "lockLosses":ensemble_live_lock_loss_count}}
}

ensemble_live_snapshot_text(nowMs := 0)
{
	snapshot := ensemble_live_snapshot(nowMs)
	meterText := snapshot.meter.locked
		? (snapshot.meter.value = 6 ? "6/8" : snapshot.meter.value "/4")
		: "meter ?"
	return snapshot.source " | " snapshot.state
		. " | " (snapshot.beat.locked ? Round(snapshot.beat.bpm) " BPM" : "beat ?")
		. " | " meterText
		. " | " (snapshot.harmony.chordReady ? snapshot.harmony.chord : "N")
		. " | " (snapshot.safety.canEmit ? "ready" : "silent:" snapshot.safety.blockReason)
}

ensemble_live_self_test(verbose := 0)
{
	global ensemble_live_chord, ensemble_live_chroma_memory
	global ensemble_live_last_chroma_ms, ensemble_live_last_harmony_ms
	result := {"ok":1, "passed":0, "failed":0, "failures":Array()}
	ensemble_live_init(1000)

	energies := ensemble_live_zero_array(21)
	energies[1] := 1.0
	energies[8] := 2.0
	energies[15] := 3.0
	chroma := ensemble_live_chroma_from_21(energies, 1)
	ensemble_live_self_assert(result, Abs(chroma[1] - 1.0) < 0.000001
		, "21-to-7 chroma folds octaves")
	ensemble_live_self_assert(result, chroma.activeCount = 1
		, "chroma active-note metadata")

	candidates := ensemble_live_chord_candidates()
	ensemble_live_self_assert(result, candidates.Length() = 8
		&& candidates[1].name = "N" && candidates[8].name = "Bdim"
		, "complete chord vocabulary")

	triad := ensemble_live_zero_array(21)
	triad[8] := 1.0
	triad[10] := 1.0
	triad[12] := 1.0
	triadChroma := ensemble_live_chroma_from_21(triad, 1)
	ranking := ensemble_live_score_chords(triadChroma)
	ensemble_live_self_assert(result, ranking.best = "C"
		&& ranking.confidence >= 0.68 && ranking.margin >= 0.18
		, "C triad ranking and confidence gate"
		, "best=" ranking.best " confidence=" ranking.confidence
			. " margin=" ranking.margin)

	; A low-confidence eighth-note pulse cannot become the primary clock, but a
	; genuinely strict fast-song pulse remains supported.
	shortWeakBeat := [{"beatMs":250.0, "anchorMs":100.0
		, "confidence":0.49, "phaseErrorBeats":0.04}]
	ensemble_live_start(100)
	Loop, 8
		ensemble_live_observe_beat_candidates(100 + A_Index * 80, shortWeakBeat)
	ensemble_live_self_assert(result, !ensemble_live_snapshot(740).beat.locked
		, "short provisional subdivision cannot acquire primary beat")
	shortStrictBeat := [{"beatMs":250.0, "anchorMs":100.0
		, "confidence":0.90, "phaseErrorBeats":0.02}]
	ensemble_live_start(100)
	ensemble_live_observe_beat_candidates(180, shortStrictBeat)
	ensemble_live_observe_beat_candidates(260, shortStrictBeat)
	ensemble_live_self_assert(result, ensemble_live_snapshot(260).beat.locked
		&& Abs(ensemble_live_snapshot(260).beat.beatMs - 250.0) < 0.1
		, "strict fast-song beat remains supported")

	; Field replay: real unknown-song melody produced ~0.48 integer-grid
	; coverage, but one pulse stayed consistent for 12-43 observations.  It must
	; not lock after two weak frames, then must lock on the conservative eighth.
	ensemble_live_start(200)
	fieldBeat := [{"beatMs":500.0, "anchorMs":200.0
		, "confidence":0.483, "phaseErrorBeats":0.103}]
	Loop, 7
		ensemble_live_observe_beat_candidates(200 + A_Index * 80, fieldBeat)
	ensemble_live_self_assert(result, !ensemble_live_snapshot(760).beat.locked
		, "provisional beat waits for eight consistent observations")
	ensemble_live_observe_beat_candidates(840, fieldBeat)
	fieldSnapshot := ensemble_live_snapshot(840)
	ensemble_live_self_assert(result, fieldSnapshot.beat.locked
		&& fieldSnapshot.beat.confidence < 0.66
		, "field-calibrated provisional beat lock")
	fieldBeatMs := fieldSnapshot.beat.beatMs
	outlierBeat := [{"beatMs":610.0, "anchorMs":320.0
		, "confidence":0.94, "phaseErrorBeats":0.02}]
	ensemble_live_observe_beat_candidates(920, outlierBeat)
	ensemble_live_observe_beat_candidates(1000, outlierBeat)
	fieldAfterOutliers := ensemble_live_snapshot(1000)
	ensemble_live_self_assert(result, fieldAfterOutliers.beat.locked
		&& Abs(fieldAfterOutliers.beat.beatMs - fieldBeatMs) < 0.001
		, "two tempo outliers preserve confirmed beat")
	; Provisional timing is a real acquired lock: after the independent meter,
	; harmony and one-bar gate it must reach a sparse, playable downbeat plan.
	ensemble_live_start(200)
	Loop, 8
		ensemble_live_observe_beat_candidates(200 + A_Index * 80, fieldBeat)
	fieldMeter := [{"meter":4, "downbeatPhase":0, "confidence":0.74}]
	ensemble_live_observe_meter_candidates(900, fieldMeter)
	ensemble_live_observe_meter_candidates(980, fieldMeter)
	ensemble_live_observe_energies(900, triad, 1.0)
	ensemble_live_observe_energies(980, triad, 1.0)
	For _, sampleMs in [1200, 2200, 3200, 4200, 5200, 6150]
	{
		ensemble_live_observe_beat_candidates(sampleMs, fieldBeat)
		ensemble_live_observe_meter_candidates(sampleMs, fieldMeter)
		ensemble_live_observe_energies(sampleMs, triad, 1.0)
	}
	fieldReady := ensemble_live_snapshot(6200)
	fieldPlan := ensemble_live_arrangement_plan(6200)
	ensemble_live_self_assert(result, fieldReady.state = "joining"
		&& fieldReady.safety.canEmit && fieldPlan.emit
		&& fieldPlan.action = "bass"
		, "provisional beat reaches sparse joined output"
		, "state=" fieldReady.state " plan=" fieldPlan.reason)

	; Field fallback: a melody may keep beat and meter stable while never exposing
	; a reliable triad.  Stay silent for a full bar, then answer only on a downbeat
	; with the same pitch class in a different octave.
	ensemble_live_start(1000)
	fallbackBeat := [{"beatMs":500.0, "anchorMs":1000.0
		, "confidence":0.92, "phaseErrorBeats":0.02}]
	fallbackMeter := [{"meter":4, "downbeatPhase":0, "confidence":0.84}]
	For _, sampleMs in [1000, 1100, 2000, 3000]
		ensemble_live_observe_timing(sampleMs, fallbackBeat, fallbackMeter)
	fallbackEarly := ensemble_live_snapshot(3000)
	For _, sampleMs in [4000, 5000]
		ensemble_live_observe_timing(sampleMs, fallbackBeat, fallbackMeter)
	fallbackReady := ensemble_live_snapshot(5000)
	fallbackPlan := ensemble_live_arrangement_plan(5000, {"melodyNote":14})
	ensemble_live_self_assert(result, !fallbackEarly.safety.canEmit
		, "melody fallback waits one complete bar")
	ensemble_live_self_assert(result, fallbackReady.state = "beat_locked"
		&& fallbackReady.safety.canEmit && fallbackPlan.emit
		&& fallbackPlan.action = "octave"
		&& fallbackPlan.noteIndices.Length() = 1
		&& fallbackPlan.noteIndices[1] = 7
		, "beat-only melody fallback emits sparse octave support"
		, "state=" fallbackReady.state " plan=" fallbackPlan.reason)

	ensemble_live_start(1000)
	beats := [{"beatMs":500.0, "anchorMs":1000.0
		, "confidence":0.92, "phaseErrorBeats":0.02}]
	meters := [{"meter":4, "downbeatPhase":0, "confidence":0.84}]
	ensemble_live_observe_timing(1000, beats, meters)
	ensemble_live_observe_timing(1100, beats, meters)
	ensemble_live_self_assert(result, ensemble_live_snapshot(1100).beat.locked
		&& ensemble_live_snapshot(1100).meter.locked
		, "multi-candidate beat and meter confirmation")
	ensemble_live_observe_meter_candidates(1150
		, [{"meter":3, "downbeatPhase":1, "confidence":0.95}])
	meterOutlierSnapshot := ensemble_live_snapshot(1150)
	ensemble_live_self_assert(result, meterOutlierSnapshot.meter.locked
		&& meterOutlierSnapshot.meter.value = 4
		&& meterOutlierSnapshot.meter.downbeatPhase = 0
		, "single meter outlier preserves confirmed downbeat")
	switchBeat := [{"beatMs":610.0, "anchorMs":1000.0
		, "confidence":0.94, "phaseErrorBeats":0.02}]
	Loop, 3
		ensemble_live_observe_beat_candidates(1200 + A_Index * 80, switchBeat)
	shortSwitchSnapshot := ensemble_live_snapshot(1440)
	ensemble_live_self_assert(result, shortSwitchSnapshot.beat.locked
		&& Abs(shortSwitchSnapshot.beat.beatMs - 500.0) < 1.0
		&& shortSwitchSnapshot.meter.locked
		, "sub-bar tempo challenger preserves confirmed grid")
	For _, switchMs in [2000, 2800, 3400]
		ensemble_live_observe_beat_candidates(switchMs, switchBeat)
	ensemble_live_self_assert(result, ensemble_live_snapshot(3400).beat.locked
		&& !ensemble_live_snapshot(3400).meter.locked
		, "sustained confirmed tempo switch invalidates old meter grid")
	; Restore the strict fixture used by the state/planner checks below.
	ensemble_live_start(1000)
	ensemble_live_observe_timing(1000, beats, meters)
	ensemble_live_observe_timing(1100, beats, meters)

	ensemble_live_observe_energies(1100, triad, 1.0)
	ensemble_live_observe_energies(1200, triad, 1.0)
	harmonySnapshot := ensemble_live_snapshot(1200)
	ensemble_live_self_assert(result, harmonySnapshot.harmony.chordReady
		&& harmonySnapshot.harmony.chord = "C"
		, "smoothed chord candidate confirmation")

	For _, sampleMs in [2000, 3000, 4000, 5100, 6000, 6950]
	{
		ensemble_live_observe_timing(sampleMs, beats, meters)
		ensemble_live_observe_energies(sampleMs, triad, 1.0)
	}
	ensemble_live_tick(7000)
	readySnapshot := ensemble_live_snapshot(7000)
	ensemble_live_self_assert(result, readySnapshot.state = "joining"
		&& readySnapshot.safety.canEmit
		, "one-bar listen-before-join state machine"
		, "state=" readySnapshot.state " reason=" readySnapshot.safety.blockReason)

	plan := ensemble_live_arrangement_plan(7000
		, {"lowActivity":0.626, "opponentBassActive":1, "melodyNote":7})
	ensemble_live_self_assert(result, plan.emit && plan.action = "upper"
		&& plan.noteIndices.Length() = 1
		, "bass-heavy context substitutes playable upper cue"
		, "action=" plan.action " reason=" plan.reason)
	; A harmony update during look-ahead must not create a second queue entry for
	; the same musical slot.
	ensemble_live_chord := "G"
	duplicate := ensemble_live_arrangement_plan(7000)
	ensemble_live_self_assert(result, !duplicate.emit
		&& duplicate.reason = "duplicate_slot"
		, "same grid slot stays unique across chord change")
	ensemble_live_chord := "C"

	silence := ensemble_live_zero_array(21)
	ensemble_live_observe_energies(7100, silence, 1.0)
	shortGapSnapshot := ensemble_live_snapshot(7100)
	ensemble_live_self_assert(result, shortGapSnapshot.harmony.chordReady
		&& shortGapSnapshot.state = "joining"
		, "single quiet frame keeps confirmed harmony"
		, "state=" shortGapSnapshot.state)
	ensemble_live_tick(10400)
	lostPlan := ensemble_live_arrangement_plan(10400)
	ensemble_live_self_assert(result, !lostPlan.emit
		&& (lostPlan.reason = "recovering" || lostPlan.reason = "listening"
			|| lostPlan.reason = "harmony_unlocked")
		, "sustained evidence timeout suppresses output", "reason=" lostPlan.reason)

	; A real melody normally exposes one note at a time.  C-E-G across separate
	; frames must accumulate into a C harmony without requiring a simultaneous
	; triad, while the intervening quiet frames remain neutral.
	ensemble_live_init(20000)
	ensemble_live_start(20000)
	monoC := ensemble_live_zero_array(21)
	monoE := ensemble_live_zero_array(21)
	monoG := ensemble_live_zero_array(21)
	monoC[8] := 1.0
	monoE[10] := 1.0
	monoG[12] := 1.0
	For _, item in [{"at":20000, "energy":monoC, "evidence":1.0}
		, {"at":20160, "energy":silence, "evidence":0.0}
		, {"at":20320, "energy":monoE, "evidence":1.0}
		, {"at":20480, "energy":silence, "evidence":0.0}
		, {"at":20640, "energy":monoG, "evidence":1.0}
		, {"at":20800, "energy":monoC, "evidence":1.0}
		, {"at":20960, "energy":monoE, "evidence":1.0}]
		ensemble_live_observe_energies(item.at, item.energy, item.evidence)
	arpeggioSnapshot := ensemble_live_snapshot(21000)
	ensemble_live_self_assert(result, arpeggioSnapshot.harmony.chordReady
		&& arpeggioSnapshot.harmony.chord = "C"
		, "monophonic arpeggio rolling harmony"
		, "chord=" arpeggioSnapshot.harmony.chord
			. " confidence=" arpeggioSnapshot.harmony.confidence)
	confirmedHarmonyMs := ensemble_live_last_harmony_ms
	dmTriad := ensemble_live_zero_array(21)
	dmTriad[9] := 1.0
	dmTriad[11] := 1.0
	dmTriad[13] := 1.0
	emTriad := ensemble_live_zero_array(21)
	emTriad[10] := 1.0
	emTriad[12] := 1.0
	emTriad[14] := 1.0
	ensemble_live_chroma_memory := ensemble_live_zero_array(7)
	ensemble_live_last_chroma_ms := 0.0
	ensemble_live_observe_energies(21200, dmTriad, 1.0)
	ensemble_live_chroma_memory := ensemble_live_zero_array(7)
	ensemble_live_last_chroma_ms := 0.0
	ensemble_live_observe_energies(21360, emTriad, 1.0)
	ensemble_live_self_assert(result, ensemble_live_last_harmony_ms = confirmedHarmonyMs
		&& ensemble_live_snapshot(21360).harmony.chord = "C"
		, "unconfirmed changing candidates do not refresh old chord TTL")

	result.snapshot := arpeggioSnapshot
	result.summary := result.ok ? "PASS " result.passed : "FAIL " result.failed
	ensemble_live_stop(21100, "self-test")
	return result
}

ensemble_live_self_assert(ByRef result, condition, name, detail := "")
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

ensemble_live_output_block_reason(nowMs := 0)
{
	global ensemble_live_active, ensemble_live_state
	global ensemble_live_beat_locked, ensemble_live_meter_locked
	global ensemble_live_harmony_valid, ensemble_live_chord_locked
	global ensemble_live_chord
	global ensemble_live_meter_confidence, ensemble_live_beat_phase_error_beats
	global ensemble_live_min_meter_confidence
	global ensemble_live_max_phase_error_beats

	if(!ensemble_live_active)
		return "inactive"
	if(ensemble_live_state = "recovering")
		return "recovering"
	; A beat+meter lock that has survived one full bar may produce only the
	; octave melody fallback.  The planner still requires a current melody note
	; and restricts it to one downbeat note per bar.
	if(ensemble_live_state = "beat_locked"
	&& ensemble_live_melody_fallback_ready(nowMs))
		return ""
	if(ensemble_live_state != "joining")
		return ensemble_live_state
	if(!ensemble_live_beat_locked)
		return "beat_unlocked"
	if(ensemble_live_beat_phase_error_beats > ensemble_live_max_phase_error_beats)
		return "phase_unlocked"
	if(!ensemble_live_meter_locked
	|| ensemble_live_meter_confidence < ensemble_live_min_meter_confidence)
		return "meter_unlocked"
	if(!ensemble_live_harmony_valid || !ensemble_live_chord_locked
	|| ensemble_live_chord = "N")
		return "harmony_unlocked"
	return ""
}

ensemble_live_parse_beat_candidate(nowMs, item)
{
	global ensemble_live_beat_ms, ensemble_live_beat_anchor_ms
	if(IsObject(item))
	{
		if(item.HasKey("beatMs"))
			beatMs := item.beatMs + 0.0
		else if(item.HasKey("periodMs"))
			beatMs := item.periodMs + 0.0
		else if(item.HasKey("bpm") && item.bpm + 0.0 > 0)
			beatMs := 60000.0 / (item.bpm + 0.0)
		else
			return ""
		confidence := item.HasKey("confidence") ? item.confidence + 0.0
			: (item.HasKey("score") ? item.score + 0.0 : 0.0)
		if(item.HasKey("anchorMs"))
			anchorMs := item.anchorMs + 0.0
		else if(item.HasKey("nextBeatMs"))
			anchorMs := item.nextBeatMs + 0.0
		else
			anchorMs := nowMs
		if(item.HasKey("beatIndex"))
			anchorMs -= (item.beatIndex + 0.0) * beatMs
		if(item.HasKey("phaseErrorBeats"))
			phaseError := Abs(item.phaseErrorBeats + 0.0)
		else if(item.HasKey("phaseErrorMs"))
			phaseError := Abs(item.phaseErrorMs + 0.0) / Max(1.0, beatMs)
		else if(ensemble_live_beat_ms > 0.0)
		{
			aligned := ensemble_live_align_anchor(anchorMs
				, ensemble_live_beat_anchor_ms, beatMs)
			phaseError := Abs(aligned - ensemble_live_beat_anchor_ms)
				/ Max(1.0, beatMs)
		}
		else
			phaseError := 0.0
	}
	else
	{
		beatMs := item + 0.0
		confidence := 1.0
		anchorMs := nowMs
		phaseError := 0.0
	}
	if(beatMs < 250.0 || beatMs > 1500.0)
		return ""
	return {"beatMs":beatMs, "anchorMs":anchorMs
		, "confidence":ensemble_live_clamp(confidence, 0.0, 1.0)
		, "phaseErrorBeats":phaseError}
}

ensemble_live_parse_meter_candidate(item)
{
	global ensemble_live_beat_ms, ensemble_live_beat_anchor_ms
	if(IsObject(item))
	{
		if(!item.HasKey("meter"))
			return ""
		meter := Round(item.meter + 0.0)
		confidence := item.HasKey("confidence") ? item.confidence + 0.0
			: (item.HasKey("score") ? item.score + 0.0 : 0.0)
		if(item.HasKey("downbeatPhase"))
			downbeatPhase := Round(item.downbeatPhase + 0.0)
		else if(item.HasKey("downbeatMs") && ensemble_live_beat_ms > 0.0)
			downbeatPhase := Round((item.downbeatMs - ensemble_live_beat_anchor_ms)
				/ ensemble_live_beat_ms)
		else
			downbeatPhase := 0
	}
	else
	{
		meter := Round(item + 0.0)
		confidence := 1.0
		downbeatPhase := 0
	}
	if(meter != 3 && meter != 4 && meter != 6)
		return ""
	downbeatPhase := ensemble_live_positive_mod(downbeatPhase, meter)
	return {"meter":meter, "downbeatPhase":downbeatPhase
		, "confidence":ensemble_live_clamp(confidence, 0.0, 1.0)}
}

ensemble_live_rank_entries(entries)
{
	ordered := Array()
	maxScore := -999999.0
	For _, entry in entries
	{
		if(entry.score > maxScore)
			maxScore := entry.score
	}
	totalWeight := 0.0
	For _, entry in entries
	{
		entry.probability := Exp((entry.score - maxScore) / 0.12)
		totalWeight += entry.probability
		ensemble_live_insert_ranked(ordered, entry)
	}
	For _, entry in ordered
		entry.probability := totalWeight > 0 ? entry.probability / totalWeight : 0.0
	ordered.best := ordered.Length() >= 1 ? ordered[1].name : "N"
	ordered.second := ordered.Length() >= 2 ? ordered[2].name : "N"
	ordered.confidence := ordered.Length() >= 1 ? ordered[1].probability : 0.0
	ordered.margin := ordered.Length() >= 2
		? Max(0.0, ordered[1].probability - ordered[2].probability) : 0.0
	return ordered
}

ensemble_live_rank_score_object(scores)
{
	entries := Array()
	For name, score in scores
		entries.Push({"name":name, "score":score + 0.0, "quality":0.0
			, "coverage":0, "rootDegree":-1, "rootPc":-1})
	return ensemble_live_rank_entries(entries)
}

ensemble_live_insert_ranked(ByRef ordered, entry)
{
	if(ordered.Length() < 1)
	{
		ordered.Push(entry)
		return
	}
	Loop, % ordered.Length()
	{
		if(entry.score > ordered[A_Index].score)
		{
			ordered.InsertAt(A_Index, entry)
			return
		}
	}
	ordered.Push(entry)
}

ensemble_live_notes_for_chord(chordName, action)
{
	For _, candidate in ensemble_live_chord_candidates()
	{
		if(candidate.name != chordName)
			continue
		if(candidate.rootDegree < 0)
			return ""
		if(action = "bass")
			return {"noteIndices":[candidate.rootDegree]
				, "pitchClasses":[candidate.rootPc]}
		if(action = "upper")
			return {"noteIndices":[candidate.degrees[2] + 7]
				, "pitchClasses":[candidate.pcs[2]]}
		if(action = "support")
			return {"noteIndices":[candidate.rootDegree + 4]
				, "pitchClasses":[candidate.pcs[3]]}
	}
	return ""
}

ensemble_live_rest_plan(nowMs, reason, dueMs := 0, token := "")
{
	global ensemble_live_source_token
	return {"source":ensemble_live_source_token, "emit":0, "action":"rest"
		, "reason":reason, "atMs":nowMs, "dueMs":dueMs, "token":token
		, "noteIndices":Array(), "pitchClasses":Array(), "confidence":0.0}
}

ensemble_live_remember_plan(plan)
{
	global ensemble_live_last_plan
	ensemble_live_last_plan := plan
	return plan
}

ensemble_live_align_anchor(candidateAnchor, referenceAnchor, beatMs)
{
	if(beatMs <= 0.0)
		return candidateAnchor
	shift := Round((referenceAnchor - candidateAnchor) / beatMs)
	return candidateAnchor + shift * beatMs
}

ensemble_live_context_value(context, key, defaultValue)
{
	if(IsObject(context) && context.HasKey(key))
		return context[key]
	return defaultValue
}

ensemble_live_option(options, key, defaultValue)
{
	if(IsObject(options) && options.HasKey(key))
		return options[key]
	return defaultValue
}

ensemble_live_zero_array(count)
{
	values := Array()
	Loop, % count
		values.Push(0.0)
	return values
}

ensemble_live_copy_chroma(chroma)
{
	copy := ensemble_live_zero_array(7)
	if(!IsObject(chroma))
		return copy
	Loop, 7
		copy[A_Index] := chroma.HasKey(A_Index) ? chroma[A_Index] + 0.0 : 0.0
	For _, key in ["rawTotal", "total", "peak", "activeCount"
		, "observedNotes", "valid", "normalized"]
	{
		if(chroma.HasKey(key))
			copy[key] := chroma[key]
	}
	return copy
}

ensemble_live_clone_object(source)
{
	if(!IsObject(source))
		return source
	copy := {}
	For key, value in source
	{
		if(IsObject(value))
		{
			child := Array()
			For childKey, childValue in value
				child[childKey] := childValue
			copy[key] := child
		}
		else
			copy[key] := value
	}
	return copy
}

ensemble_live_positive_mod(value, divisor)
{
	if(divisor <= 0)
		return 0
	result := Mod(value, divisor)
	if(result < 0)
		result += divisor
	return result
}

ensemble_live_clamp(value, minimum, maximum)
{
	return Max(minimum, Min(maximum, value))
}

ensemble_live_now(nowMs)
{
	return nowMs = 0 ? A_TickCount : nowMs
}

ensemble_live_ensure_init(nowMs)
{
	global ensemble_live_initialized
	if(!ensemble_live_initialized)
		ensemble_live_init(nowMs)
}
