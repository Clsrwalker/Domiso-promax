; Tolerant online score follower for TXT-guided melody prediction.
; A small beam of hypotheses allows octave changes, decorations and skipped notes.

ensemble_score_follow_reset(nowMs := 0)
{
	global ensemble_score_ready
	global ensemble_follow_state, ensemble_follow_hypotheses
	global ensemble_follow_observation_count, ensemble_follow_confidence
	global ensemble_follow_low_streak, ensemble_follow_recover_streak
	global ensemble_follow_start_ms, ensemble_follow_reacquire_ms
	global ensemble_follow_ever_locked, ensemble_follow_anchor_index
	global ensemble_follow_anchor_live_ms, ensemble_follow_anchor_score_ms
	global ensemble_follow_anchor_score_beat, ensemble_follow_tempo_ratio
	global ensemble_follow_transpose_steps
	global ensemble_follow_last_observation_score
	global ensemble_follow_last_scheduled_score_beat
	global ensemble_follow_due_plan
	global ensemble_follow_raw_last_note, ensemble_follow_raw_last_live_ms
	global ensemble_follow_last_voice_a_group_time
	global ensemble_follow_jump_recovery_count

	if(nowMs <= 0)
		nowMs := A_TickCount
	ensemble_follow_state := ensemble_follow_uses_loaded_score() && ensemble_score_ready
		? "listening" : "fallback"
	ensemble_follow_hypotheses := Array()
	ensemble_follow_observation_count := 0
	ensemble_follow_confidence := 0.0
	ensemble_follow_low_streak := 0
	ensemble_follow_recover_streak := 0
	ensemble_follow_start_ms := nowMs
	ensemble_follow_reacquire_ms := 0
	ensemble_follow_ever_locked := 0
	ensemble_follow_anchor_index := 0
	ensemble_follow_anchor_live_ms := 0.0
	ensemble_follow_anchor_score_ms := 0.0
	ensemble_follow_anchor_score_beat := 0.0
	ensemble_follow_tempo_ratio := 1.0
	ensemble_follow_transpose_steps := 0
	ensemble_follow_last_observation_score := 0.0
	ensemble_follow_last_scheduled_score_beat := -100000
	ensemble_follow_due_plan := ""
	ensemble_follow_raw_last_note := -1
	ensemble_follow_raw_last_live_ms := 0.0
	ensemble_follow_last_voice_a_group_time := -1.0
	ensemble_follow_jump_recovery_count := 0
}

ensemble_score_follow_observe(liveMs, noteIndex, confidence := 1.0, strength := 1.0, isAttack := 1)
{
	global ensemble_score_ready, ensemble_score_anchors
	global ensemble_follow_state, ensemble_follow_hypotheses
	global ensemble_follow_observation_count, ensemble_follow_confidence
	global ensemble_follow_low_streak, ensemble_follow_recover_streak
	global ensemble_follow_start_ms, ensemble_follow_reacquire_ms
	global ensemble_follow_ever_locked, ensemble_follow_anchor_index
	global ensemble_follow_anchor_live_ms, ensemble_follow_anchor_score_ms
	global ensemble_follow_anchor_score_beat, ensemble_follow_tempo_ratio
	global ensemble_follow_last_observation_score
	global ensemble_follow_last_scheduled_score_beat
	global ensemble_follow_raw_last_note, ensemble_follow_raw_last_live_ms
	global ensemble_follow_last_voice_a_group_time
	global ensemble_follow_jump_recovery_count

	if(!ensemble_follow_uses_loaded_score()
	|| !ensemble_score_ready || !IsObject(ensemble_score_anchors)
	|| ensemble_score_anchors.Length() < 4 || noteIndex < 0)
		return 0
	if(liveMs <= 0)
		liveMs := A_TickCount
	ensemble_follow_observation_count += 1
	previousRawNote := ensemble_follow_raw_last_note
	previousRawLiveMs := ensemble_follow_raw_last_live_ms

	if(!IsObject(ensemble_follow_hypotheses)
	|| ensemble_follow_hypotheses.Length() < 1)
	{
		ensemble_follow_hypotheses := ensemble_score_follow_seed(liveMs, noteIndex)
		ensemble_follow_state := "candidate"
		ensemble_score_follow_publish_best()
		ensemble_follow_raw_last_note := noteIndex
		ensemble_follow_raw_last_live_ms := liveMs
		return 1
	}

	nextHypotheses := Array()
	For _, hypothesis in ensemble_follow_hypotheses
	{
		; Preserve one low-cost "ornament" path. This is what lets a complex live
		; arrangement contain notes that do not exist in a simpler loaded score.
		ignored := ensemble_score_follow_clone_hypothesis(hypothesis)
		ignored.quality := Max(0.0, ignored.quality - (isAttack ? 0.035 : 0.022))
		ignored.lastScore := 0.36
		ensemble_score_follow_insert_hypothesis(nextHypotheses, ignored, 48)

		maxAdvance := Min(24, ensemble_score_anchors.Length() - hypothesis.index)
		advance := 0
		while(advance <= maxAdvance)
		{
			candidateIndex := hypothesis.index + advance
			if(candidateIndex < 1 || candidateIndex > ensemble_score_anchors.Length())
			{
				advance += 1
				continue
			}
			candidate := ensemble_score_anchors[candidateIndex]
			melodyMatch := 0.0
			pitchScore := ensemble_score_follow_anchor_pitch_score(noteIndex
				, candidate, melodyMatch, hypothesis.transpose)
			if(pitchScore < 0.20 && advance != 0)
			{
				advance += 1
				continue
			}

			liveGap := Max(1.0, liveMs - hypothesis.lastLive)
			scoreGap := candidate.time - hypothesis.lastScoreTime
			if(hypothesis.lastWasMelody && melodyMatch >= 0.86)
				intervalScore := ensemble_score_follow_interval_score(hypothesis.lastNote
					, noteIndex
					, hypothesis.lastAnchorNote, candidate.note)
			else
				intervalScore := 0.48
			rhythmScore := 0.36
			newTempoRatio := hypothesis.tempoRatio
			if(advance > 0 && scoreGap >= 35.0 && liveGap >= 35.0)
			{
				measuredRatio := Max(0.45, Min(2.20, liveGap / scoreGap))
				ratioError := Abs(Ln(measuredRatio / Max(0.45, hypothesis.tempoRatio)))
				rhythmScore := Max(0.0, 1.0 - ratioError / 0.95)
				if(rhythmScore >= 0.18)
					newTempoRatio := hypothesis.tempoRatio * 0.72
						+ measuredRatio * 0.28
			}
			else if(advance = 0)
				rhythmScore := 0.24

			skipPenalty := advance > 1
				? ensemble_score_follow_skip_penalty(hypothesis.index
					, candidateIndex) : 0.0
			if(melodyMatch >= 0.86)
				observationScore := pitchScore * 0.58 + intervalScore * 0.22
					+ rhythmScore * 0.20 - skipPenalty
			else
				observationScore := pitchScore * 0.68 + intervalScore * 0.05
					+ rhythmScore * 0.27 - skipPenalty
			if(!isAttack)
				observationScore := observationScore * 0.92 + pitchScore * 0.08
			if(advance = 0)
				observationScore -= 0.08
			observationScore := Max(0.0, Min(1.0, observationScore))
			newQuality := hypothesis.quality * 0.72 + observationScore * 0.28
			matched := pitchScore >= 0.70 ? hypothesis.matches + 1
				: hypothesis.matches
			newHypothesis := {"index":candidateIndex, "quality":newQuality
				, "matches":matched, "lastNote":noteIndex, "lastLive":liveMs
				, "lastAnchorNote":candidate.note, "lastScoreTime":candidate.time
				, "tempoRatio":newTempoRatio, "lastScore":observationScore
				, "anchorLive":liveMs
				, "transpose":hypothesis.transpose
				, "lastWasMelody":melodyMatch >= 0.86 ? 1 : 0}
			ensemble_score_follow_insert_hypothesis(nextHypotheses
				, newHypothesis, 48)
			advance += 1
		}
	}
	if(previousRawNote >= 0 && (ensemble_follow_observation_count <= 4
	|| ensemble_follow_state = "candidate"
	|| ensemble_follow_state = "reacquire"
	|| ensemble_follow_state = "degraded"
	|| ensemble_follow_low_streak >= 2))
	{
		contourSeeds := ensemble_score_follow_contour_seed(liveMs, noteIndex
			, previousRawLiveMs, previousRawNote)
		For _, contourSeed in contourSeeds
			ensemble_score_follow_insert_hypothesis(nextHypotheses
				, contourSeed, 48)
	}

	if(nextHypotheses.Length() < 1)
		nextHypotheses := ensemble_score_follow_seed(liveMs, noteIndex)
	ensemble_follow_hypotheses := nextHypotheses
	ensemble_score_follow_publish_best()
	best := ensemble_follow_hypotheses[1]
	secondQuality := ensemble_follow_hypotheses.Length() > 1
		? ensemble_follow_hypotheses[2].quality : 0.0
	margin := Max(0.0, best.quality - secondQuality)
	ensemble_follow_confidence := Max(0.0, Min(1.0
		, best.quality * 0.82 + Min(0.18, margin * 2.4)))
	ensemble_follow_last_observation_score := best.lastScore

	if(best.lastScore < 0.43)
	{
		ensemble_follow_low_streak += 1
		ensemble_follow_recover_streak := 0
	}
	else
	{
		ensemble_follow_low_streak := Max(0, ensemble_follow_low_streak - 1)
		if(best.lastScore >= 0.66)
			ensemble_follow_recover_streak += 1
		else
			ensemble_follow_recover_streak := 0
	}

	canLock := best.matches >= 5 && best.quality >= 0.67
		&& ensemble_follow_low_streak < 2
		&& (margin >= 0.018 || best.matches >= 8)
	if(canLock)
	{
		if(ensemble_follow_anchor_score_beat
		< ensemble_follow_last_scheduled_score_beat - 1.0)
			ensemble_follow_last_scheduled_score_beat :=
				Floor(ensemble_follow_anchor_score_beat) - 1
		if(ensemble_follow_state != "locked"
		&& ensemble_follow_state != "degraded")
			ensemble_follow_state := "locked"
		else if(ensemble_follow_state = "degraded"
		&& ensemble_follow_recover_streak >= 2)
			ensemble_follow_state := "locked"
		ensemble_follow_ever_locked := 1
		ensemble_follow_reacquire_ms := 0
	}
	else if(ensemble_follow_state = "locked" && ensemble_follow_low_streak >= 2)
		ensemble_follow_state := "degraded"
	else if((ensemble_follow_state = "locked"
	|| ensemble_follow_state = "degraded") && ensemble_follow_low_streak >= 4)
	{
		ensemble_follow_state := "reacquire"
		ensemble_follow_reacquire_ms := liveMs
		ensemble_follow_last_scheduled_score_beat := -100000
		ensemble_follow_hypotheses := ensemble_score_follow_seed(liveMs, noteIndex)
		; Release the consumed Voice-A cursor so a backward repeat, forward skip,
		; or mid-song jump may lock anywhere in the TXT again. The contour beam on
		; the next observation supplies the two-note direction/rhythm evidence.
		ensemble_follow_last_voice_a_group_time := -1.0
		ensemble_follow_jump_recovery_count += 1
	}
	else if(ensemble_follow_state != "locked"
	&& ensemble_follow_state != "degraded"
	&& ensemble_follow_state != "reacquire")
		ensemble_follow_state := "candidate"
	ensemble_follow_raw_last_note := noteIndex
	ensemble_follow_raw_last_live_ms := liveMs

	if(!ensemble_follow_ever_locked && liveMs - ensemble_follow_start_ms >= 6500
	&& ensemble_follow_observation_count >= 6)
		ensemble_follow_state := "fallback"
	else if(ensemble_follow_state = "reacquire"
	&& ensemble_follow_reacquire_ms > 0
	&& liveMs - ensemble_follow_reacquire_ms >= 9000)
		ensemble_follow_state := "fallback"
	return 1
}

ensemble_score_follow_seed(liveMs, noteIndex)
{
	global ensemble_score_anchors
	allHypotheses := Array()
	For index, anchor in ensemble_score_anchors
	{
		if(!anchor.reliable)
			continue
		transpose := noteIndex - anchor.note
		if(Abs(transpose) > 14)
			continue
		registerBonus := transpose = 0 ? 0.16
			: (Mod(Abs(transpose), 7) = 0 ? 0.10 : 0.0)
		quality := 0.62 + registerBonus
		hypothesis := {"index":index, "quality":quality, "matches":1
			, "lastNote":noteIndex, "lastLive":liveMs
			, "lastAnchorNote":anchor.note, "lastScoreTime":anchor.time
			, "tempoRatio":1.0, "lastScore":0.78 + registerBonus
			, "anchorLive":liveMs
			, "transpose":transpose, "lastWasMelody":1}
		allHypotheses.Push(hypothesis)
	}
	return ensemble_score_follow_distribute_seeds(allHypotheses, 48)
}

ensemble_score_follow_contour_seed(liveMs, noteIndex, previousLiveMs, previousNote)
{
	global ensemble_score_anchors
	allHypotheses := Array()
	if(previousNote < 0 || previousLiveMs <= 0)
		return allHypotheses
	liveGap := Max(1.0, liveMs - previousLiveMs)
	index := 2
	while(index <= ensemble_score_anchors.Length())
	{
		previousAnchor := ensemble_score_anchors[index - 1]
		anchor := ensemble_score_anchors[index]
		intervalScore := ensemble_score_follow_interval_score(previousNote
			, noteIndex, previousAnchor.note, anchor.note)
		if(intervalScore >= 0.70 && anchor.reliable)
		{
			scoreGap := Max(1.0, anchor.time - previousAnchor.time)
			measuredRatio := Max(0.45, Min(2.20, liveGap / scoreGap))
			transpose := noteIndex - anchor.note
			if(Abs(transpose) <= 14)
			{
				quality := 0.56 + intervalScore * 0.24
				allHypotheses.Push({"index":index, "quality":quality
					, "matches":2, "lastNote":noteIndex, "lastLive":liveMs
					, "lastAnchorNote":anchor.note, "lastScoreTime":anchor.time
					, "tempoRatio":measuredRatio, "lastScore":intervalScore
					, "anchorLive":liveMs, "transpose":transpose
					, "lastWasMelody":1})
			}
		}
		index += 1
	}
	return ensemble_score_follow_distribute_seeds(allHypotheses, 48)
}

ensemble_score_follow_distribute_seeds(allHypotheses, limit)
{
	selected := Array()
	if(!IsObject(allHypotheses) || allHypotheses.Length() < 1)
		return selected
	if(allHypotheses.Length() <= limit)
	{
		For _, hypothesis in allHypotheses
			ensemble_score_follow_insert_hypothesis(selected, hypothesis, limit)
		return selected
	}
	; One first note is often repeated throughout a piece. Sampling across the
	; complete score allows F4 acquisition even when the performers start mid-song.
	Loop, % limit
	{
		sourceIndex := Round(1 + (A_Index - 1)
			* (allHypotheses.Length() - 1) / Max(1, limit - 1))
		ensemble_score_follow_insert_hypothesis(selected
			, allHypotheses[sourceIndex], limit)
	}
	return selected
}

ensemble_score_follow_clone_hypothesis(source)
{
	return {"index":source.index, "quality":source.quality
		, "matches":source.matches, "lastNote":source.lastNote
		, "lastLive":source.lastLive, "lastAnchorNote":source.lastAnchorNote
		, "lastScoreTime":source.lastScoreTime, "tempoRatio":source.tempoRatio
		, "lastScore":source.lastScore, "anchorLive":source.anchorLive
		, "transpose":source.HasKey("transpose") ? source.transpose : 0
		, "lastWasMelody":source.HasKey("lastWasMelody")
			? source.lastWasMelody : 0}
}

ensemble_score_follow_insert_hypothesis(ByRef hypotheses, hypothesis, limit)
{
	; Keep one best path per score anchor, then maintain descending quality.
	For index, existing in hypotheses
	{
		if(existing.index = hypothesis.index)
		{
			if(existing.quality >= hypothesis.quality)
				return
			hypotheses.RemoveAt(index)
			break
		}
	}
	insertAt := hypotheses.Length() + 1
	For index, existing in hypotheses
	{
		if(hypothesis.quality > existing.quality)
		{
			insertAt := index
			break
		}
	}
	hypotheses.InsertAt(insertAt, hypothesis)
	while(hypotheses.Length() > limit)
		hypotheses.RemoveAt(hypotheses.Length())
}

ensemble_score_follow_pitch_score(liveNote, scoreNote)
{
	if(liveNote = scoreNote)
		return 1.0
	livePc := ensemble_score_note_pitch_class(liveNote)
	scorePc := ensemble_score_note_pitch_class(scoreNote)
	if(livePc = scorePc)
		return 0.88
	difference := Abs(liveNote - scoreNote)
	if(difference = 1)
		return 0.28
	return 0.0
}

ensemble_score_follow_anchor_pitch_score(liveNote, anchor
	, ByRef melodyMatch, transpose := 0)
{
	melodyMatch := ensemble_score_follow_pitch_score(liveNote
		, anchor.note + transpose)
	if(melodyMatch >= 0.88)
		return melodyMatch
	bestScore := melodyMatch
	if(anchor.HasKey("notes") && IsObject(anchor.notes))
	{
		livePc := ensemble_score_note_pitch_class(liveNote)
		For _, scoreNote in anchor.notes
		{
			shiftedNote := scoreNote + transpose
			if(liveNote = shiftedNote)
				bestScore := Max(bestScore, 0.82)
			else if(shiftedNote >= 0 && shiftedNote <= 20
			&& livePc = ensemble_score_note_pitch_class(shiftedNote))
				bestScore := Max(bestScore, 0.72)
		}
	}
	return bestScore
}

ensemble_score_follow_interval_score(previousLive, liveNote
	, previousScore, scoreNote)
{
	if(previousLive < 0 || previousScore < 0)
		return 0.50
	liveDifference := liveNote - previousLive
	scoreDifference := scoreNote - previousScore
	if(liveDifference = scoreDifference)
		return 1.0
	if(Abs(Abs(liveDifference) - Abs(scoreDifference)) <= 1
	&& liveDifference * scoreDifference >= 0)
		return 0.80
	if(Mod(Abs(liveDifference), 7) = Mod(Abs(scoreDifference), 7)
	&& liveDifference * scoreDifference >= 0)
		return 0.70
	if(liveDifference = 0 || scoreDifference = 0)
		return 0.34
	if(liveDifference * scoreDifference > 0)
		return 0.46
	return 0.10
}

ensemble_score_follow_skip_penalty(fromIndex, toIndex)
{
	global ensemble_score_anchors
	if(toIndex <= fromIndex + 1)
		return 0.0
	penalty := 0.0
	index := fromIndex + 1
	while(index < toIndex)
	{
		penalty += ensemble_score_anchors[index].optional ? 0.012 : 0.034
		index += 1
	}
	return Min(0.24, penalty)
}

ensemble_score_follow_publish_best()
{
	global ensemble_score_anchors, ensemble_follow_hypotheses
	global ensemble_follow_anchor_index, ensemble_follow_anchor_live_ms
	global ensemble_follow_anchor_score_ms, ensemble_follow_anchor_score_beat
	global ensemble_follow_tempo_ratio, ensemble_follow_transpose_steps
	global ensemble_follow_last_voice_a_group_time
	if(!IsObject(ensemble_follow_hypotheses)
	|| ensemble_follow_hypotheses.Length() < 1)
		return
	best := ensemble_follow_hypotheses[1]
	if(best.index < 1 || best.index > ensemble_score_anchors.Length())
		return
	anchor := ensemble_score_anchors[best.index]
	ensemble_follow_anchor_index := best.index
	ensemble_follow_anchor_live_ms := best.anchorLive
	ensemble_follow_anchor_score_ms := anchor.time
	ensemble_follow_anchor_score_beat := anchor.beat
	ensemble_follow_tempo_ratio := Max(0.45, Min(2.20, best.tempoRatio))
	ensemble_follow_transpose_steps := best.HasKey("transpose")
		? Round(best.transpose) : 0
}

ensemble_score_follow_predict_beat(nowMs)
{
	global ensemble_score_total_beats
	global ensemble_follow_anchor_index, ensemble_follow_anchor_live_ms
	global ensemble_follow_anchor_score_ms, ensemble_follow_anchor_score_beat
	global ensemble_follow_tempo_ratio
	if(ensemble_follow_anchor_index < 1 || ensemble_follow_anchor_live_ms <= 0)
		return -1.0
	scoreBeatMs := ensemble_score_beat_ms_at_time(ensemble_follow_anchor_score_ms)
	liveBeatMs := scoreBeatMs * Max(0.45, ensemble_follow_tempo_ratio)
	if(liveBeatMs <= 0)
		return ensemble_follow_anchor_score_beat
	predicted := ensemble_follow_anchor_score_beat
		+ (nowMs - ensemble_follow_anchor_live_ms) / liveBeatMs
	return Max(0.0, Min(ensemble_score_total_beats, predicted))
}

ensemble_score_follow_predict_time(nowMs)
{
	global ensemble_score_duration_ms
	global ensemble_follow_anchor_index, ensemble_follow_anchor_live_ms
	global ensemble_follow_anchor_score_ms, ensemble_follow_tempo_ratio
	if(ensemble_follow_anchor_index < 1 || ensemble_follow_anchor_live_ms <= 0)
		return -1.0
	predicted := ensemble_follow_anchor_score_ms
		+ (nowMs - ensemble_follow_anchor_live_ms)
			/ Max(0.45, ensemble_follow_tempo_ratio)
	return Max(0.0, Min(ensemble_score_duration_ms, predicted))
}

ensemble_score_follow_predict_live_ms(scoreMs)
{
	global ensemble_follow_anchor_index, ensemble_follow_anchor_live_ms
	global ensemble_follow_anchor_score_ms, ensemble_follow_tempo_ratio
	if(ensemble_follow_anchor_index < 1 || ensemble_follow_anchor_live_ms <= 0)
		return -1.0
	return ensemble_follow_anchor_live_ms
		+ (scoreMs - ensemble_follow_anchor_score_ms)
			* Max(0.45, ensemble_follow_tempo_ratio)
}

ensemble_score_follow_grid_tick(nowMs)
{
	global ensemble_follow_state, ensemble_follow_anchor_score_ms
	global ensemble_follow_tempo_ratio, ensemble_follow_last_scheduled_score_beat
	global ensemble_score_total_beats
	global ensemble_piano_meter, ensemble_harmony_due_ms, ensemble_harmony_role
	global ensemble_piano_bar_index
	global ensemble_follow_due_plan
	if(ensemble_follow_state != "locked" && ensemble_follow_state != "degraded")
		return 0
	scoreBeat := ensemble_score_follow_predict_beat(nowMs)
	if(scoreBeat < 0)
		return 0
	nextFrameIndex := Floor(scoreBeat * 2.0 + 0.001) + 1
	nextScoreBeat := nextFrameIndex / 2.0
	if(nextScoreBeat > ensemble_score_total_beats + 0.05)
		return 1
	if(nextScoreBeat <= ensemble_follow_last_scheduled_score_beat)
		return 1

	scoreBeatMs := ensemble_score_beat_ms_at_time(ensemble_follow_anchor_score_ms)
	liveBeatMs := Max(240.0, Min(1400.0
		, scoreBeatMs * Max(0.45, ensemble_follow_tempo_ratio)))
	timeUntilBeat := (nextScoreBeat - scoreBeat) * liveBeatMs
	lookAheadMs := Max(65.0, Min(115.0, liveBeatMs * 0.20))
	if(timeUntilBeat > lookAheadMs)
		return 1

	ensemble_follow_last_scheduled_score_beat := nextScoreBeat
	plan := ensemble_score_accompaniment_plan(nextScoreBeat
		, ensemble_piano_meter, ensemble_follow_state = "degraded")
	if(Abs(nextScoreBeat - Round(nextScoreBeat)) < 0.10
	&& ensemble_drum4_positive_mod(Round(nextScoreBeat)
		, ensemble_piano_meter) = 0)
		ensemble_piano_bar_index += 1
	if(ensemble_harmony_due_ms && ensemble_harmony_role != 100)
	{
		ensemble_harmony_due_ms := 0
		ensemble_harmony_role := -1
	}
	if(IsObject(plan) && plan.action != "rest" && !ensemble_harmony_due_ms)
	{
		ensemble_follow_due_plan := plan
		ensemble_harmony_due_ms := Max(nowMs + 1
			, nowMs + timeUntilBeat - 18.0)
		ensemble_harmony_role := 100
	}
	return 1
}

ensemble_score_follow_suppress_output(nowMs)
{
	global ensemble_score_ready, ensemble_follow_state
	global ensemble_follow_start_ms
	if(!ensemble_score_ready)
		return 0
	if(ensemble_follow_state = "locked" || ensemble_follow_state = "degraded"
	|| ensemble_follow_state = "fallback")
		return 0
	if(nowMs - ensemble_follow_start_ms >= 14000)
	{
		ensemble_follow_state := "fallback"
		return 0
	}
	return 1
}

ensemble_score_follow_disable_phrase_response()
{
	global ensemble_score_ready, ensemble_follow_state
	return ensemble_score_ready && ensemble_follow_state != "fallback"
}

ensemble_score_follow_is_degraded()
{
	global ensemble_follow_state
	return ensemble_follow_state = "degraded"
}

ensemble_score_follow_choose_chord(nowMs, liveChord, liveMargin
	, ByRef guideConfidence, ByRef predictedMelody, ByRef followText)
{
	global ensemble_score_ready, ensemble_follow_state, ensemble_follow_confidence
	guideConfidence := 0.0
	predictedMelody := -1
	followText := ensemble_follow_state
	if(!ensemble_score_ready || (ensemble_follow_state != "locked"
	&& ensemble_follow_state != "degraded"))
		return liveChord
	scoreBeat := ensemble_score_follow_predict_beat(nowMs + 20.0)
	if(scoreBeat < 0)
		return liveChord
	frame := ensemble_score_frame_at_beat(scoreBeat)
	if(!IsObject(frame))
		return liveChord
	predictedMelody := frame.melodyNote
	guideConfidence := ensemble_follow_confidence * frame.confidence
	minimum := ensemble_follow_state = "degraded" ? 0.36 : 0.24
	if(frame.chord != "" && guideConfidence >= minimum)
		return frame.chord
	return liveChord
}

ensemble_score_follow_status_detail(detail := "")
{
	global ensemble_score_ready, ensemble_follow_state, ensemble_follow_confidence
	global ensemble_follow_observation_count
	if(!ensemble_score_ready)
		return detail
	if(ensemble_follow_state = "fallback")
		scoreText := "score fallback"
	else if(ensemble_follow_state = "locked"
	|| ensemble_follow_state = "degraded")
	{
		scoreBeat := ensemble_score_follow_predict_beat(A_TickCount)
		scoreText := "score " ensemble_follow_state
			. (scoreBeat >= 0 ? " b" Round(scoreBeat, 1) : "")
			. " " Round(ensemble_follow_confidence * 100) "%"
		if(scoreBeat >= 0)
		{
			frame := ensemble_score_frame_at_beat(scoreBeat)
			if(IsObject(frame) && frame.melodyNote >= 0)
				scoreText .= " melody " ensemble_score_note_name(frame.melodyNote)
		}
	}
	else
		scoreText := "score " ensemble_follow_state " "
			. ensemble_follow_observation_count "/5"
	return detail != "" ? scoreText " | " detail : scoreText
}

ensemble_score_sync_self_test()
{
	global ensemble_score_ready, ensemble_score_anchors
	global ensemble_follow_score_guided
	global ensemble_score_tempo_markers, ensemble_score_duration_ms
	global ensemble_score_total_beats, ensemble_score_prediction_groups
	global ensemble_score_prediction_role
	global ensemble_follow_state, ensemble_follow_confidence
	global ensemble_follow_tempo_ratio, ensemble_follow_transpose_steps
	global ensemble_follow_anchor_index
	global ensemble_follow_ever_locked
	global ensemble_follow_last_voice_a_group_time
	global ensemble_follow_jump_recovery_count
	global ensemble_follow_active, ensemble_follow_last_emit_note
	global ensemble_follow_last_emit_ms, ensemble_follow_pending, ensemble_io_focus_ok
	global ensemble_follow_predict_pending, ensemble_follow_predict_chain_count
	global ensemble_follow_predict_max_chain, ensemble_follow_predict_miss_count
	global ensemble_follow_predict_confirm_count, ensemble_follow_predict_cancel_count
	global ensemble_follow_gate_armed, ensemble_follow_gate_attack_ms
	global ensemble_follow_gate_peak_energy, ensemble_follow_gate_quiet_since_ms
	global ensemble_follow_gate_valley_energy, ensemble_follow_gate_probe_ms
	global ensemble_follow_gate_probe_count, ensemble_follow_gate_last_onset_probe
	global genshin_play_array, beat_time_markers, yihuan_play_time_scale
	result := {"ok":1, "passed":0, "failed":0, "failures":Array()}
	; This is an isolated score-algorithm test, not the ordinary F4 entry point.
	savedScoreGuided := ensemble_follow_score_guided
	ensemble_follow_score_guided := 1

	genshin_play_array := Array()
	melodyPitches := [60,62,64,65,67]
	For index, pitch in melodyPitches
	{
		timeMs := (index - 1) * 500.0
		genshin_play_array.Push({"delay":timeMs, "time":300.0
			, "pitch":pitch, "voiceMask":1})
		genshin_play_array.Push({"delay":timeMs, "time":420.0
			, "pitch":48, "voiceMask":2})
		genshin_play_array.Push({"delay":timeMs, "time":420.0
			, "pitch":55, "voiceMask":4})
	}
	beat_time_markers := [{"delay":0.0, "beatMs":500.0}]
	yihuan_play_time_scale := 1.0
	ensemble_score_snapshot_refresh()
	ensemble_follow_self_assert(result, ensemble_score_ready
		&& ensemble_score_prediction_groups.Length() = 5
		&& ensemble_score_prediction_groups[1].notes.Length() = 1
		&& ensemble_score_prediction_groups[1].notes[1] = 7
		&& ensemble_score_prediction_groups[5].notes[1] = 11
		&& ensemble_score_prediction_role = "Voice A melody guide"
		, "Voice A alone supplies the melody guide; B+C stay silent")
	genshin_play_array := Array()
	Loop, 5
		genshin_play_array.Push({"delay":(A_Index - 1) * 500.0, "time":300.0
			, "pitch":48 + (A_Index - 1) * 2, "voiceMask":2})
	ensemble_score_snapshot_refresh()
	ensemble_follow_self_assert(result, !ensemble_score_ready
		&& ensemble_score_anchors.Length() = 0
		&& ensemble_score_prediction_groups.Length() = 0
		&& ensemble_score_prediction_role = "no Voice A guide; direct shadow"
		, "scores without Voice A never become a TXT melody guide")

	predictionAnchors := [{"time":0.0, "beat":0.0, "duration":440.0
		, "note":8, "optional":0, "reliable":1}
		, {"time":500.0, "beat":1.0, "duration":900.0
		, "note":10, "optional":0, "reliable":1}
		, {"time":1000.0, "beat":2.0, "duration":120.0
		, "note":9, "optional":1, "reliable":0}]
	predictions := ensemble_score_build_prediction_groups(predictionAnchors)
	ensemble_follow_self_assert(result, predictions.Length() = 2
		&& predictions[1].notes.Length() = 1
		&& predictions[1].notes[1] = 8
		&& predictions[2].duration = 900.0
		, "Voice A reference keeps one melody note with TXT duration")
	ensemble_follow_self_assert(result, predictions[1].duration <= 360.0
		, "prediction duration leaves a rest before the next onset")

	anchorNotes := [7,8,9,11,10,9,8,7,5,7]
	ensemble_score_anchors := Array()
	For index, noteIndex in anchorNotes
	{
		timeMs := (index - 1) * 500.0
		ensemble_score_anchors.Push({"time":timeMs, "beat":index - 1
			, "note":noteIndex, "pc":ensemble_score_note_pitch_class(noteIndex)
			, "durationBeats":0.7, "duration":350.0
			, "optional":0, "reliable":1
			, "notes":[noteIndex], "pcs":[ensemble_score_note_pitch_class(noteIndex)]
			, "attackCount":1, "group":index})
	}
	ensemble_score_tempo_markers := [{"time":0.0, "beatMs":500.0, "beat":0.0}]
	ensemble_score_duration_ms := 5000.0
	ensemble_score_total_beats := 10.0
	ensemble_score_prediction_groups := ensemble_score_build_prediction_groups(ensemble_score_anchors)
	ensemble_score_ready := 1
	ensemble_score_follow_reset(10000.0)
	For index, noteIndex in anchorNotes
	{
		liveMs := 12000.0 + (index - 1) * 560.0
		if(index = 3)
			ensemble_score_follow_observe(liveMs - 210.0, 19, 0.90, 1.0, 1)
		ensemble_score_follow_observe(liveMs, noteIndex + 3, 0.94, 1.0, 1)
	}
	ensemble_follow_self_assert(result, ensemble_follow_state = "locked"
		&& ensemble_follow_confidence >= 0.60
		&& Abs(ensemble_follow_tempo_ratio - 1.12) < 0.24
		&& ensemble_follow_transpose_steps = 3
		, "transposed contour with ornament locks score and tempo")
	ensemble_follow_self_assert(result
		, ensemble_follow_transpose_prediction(19, 3) = 15
		&& ensemble_follow_transpose_prediction(0, -3) = 4
		, "predicted notes keep the live shift inside the 21-key range")
	ensemble_follow_last_voice_a_group_time := 4000.0
	expectedNote := -1
	expectedGroupTime := -1.0
	due := ensemble_follow_voice_a_due(17040.0, expectedNote, expectedGroupTime)
	ensemble_follow_self_assert(result, due && expectedNote = 10
		&& expectedGroupTime = 4500.0
		, "next unconsumed Voice A onset supplies the echo-safe pitch prior"
		, "due=" due " note=" expectedNote " group=" expectedGroupTime
			. " predicted=" ensemble_score_follow_predict_time(17040.0)
			. " state=" ensemble_follow_state
			. " last=" ensemble_follow_last_voice_a_group_time
			. " groups=" ensemble_score_prediction_groups.Length())
	predictedLiveMs := ensemble_score_follow_predict_live_ms(4500.0)
	predictCandidate := ensemble_follow_predict_candidate(17000.0)
	ensemble_follow_self_assert(result, Abs(predictedLiveMs - 17040.0) < 2.0
		&& predictCandidate.ready && predictCandidate.note = 10
		&& predictCandidate.groupTime = 4500.0
		&& predictCandidate.dueMs < predictCandidate.expectedLiveMs
		&& predictCandidate.leadMs >= 24.0 && predictCandidate.leadMs <= 42.0
		, "locked TXT maps the next Voice A onset into an early candidate prior"
		, "live=" predictedLiveMs " ready=" predictCandidate.ready
			. " lead=" (predictCandidate.ready ? predictCandidate.leadMs : -1)
			. " confidence=" ensemble_follow_confidence
			. " observation=" ensemble_follow_last_observation_score)
	ensemble_follow_state := "degraded"
	degradedPrediction := ensemble_follow_predict_candidate(17000.0)
	ensemble_follow_state := "locked"
	ensemble_follow_self_assert(result, !degradedPrediction.ready
		, "degraded or reacquiring follow disables the TXT candidate prior")
	guidedMatch := {"reliable":1, "note":10, "bestNote":10
		, "score":0.97, "margin":0.052, "singleLike":1
		, "instrument":"Lyre"}
	guidedItem := ensemble_follow_new_pending(17040.0, 1.0)
	guidedItem.echoRisk := 1
	guidedItem.echoAge := 140.0
	guidedItem.echoNote := 9
	guidedFast := ensemble_follow_decide(guidedItem, guidedMatch, 17051.0)
	ensemble_follow_self_assert(result, guidedFast.action = "emit"
		&& guidedFast.note = 10
		, "exact changed Voice A pitch uses the safe echo-window first frame")
	hardItem := ensemble_follow_new_pending(17040.0, 1.0)
	hardItem.echoRisk := 1
	hardItem.hardEchoRisk := 1
	hardItem.echoAge := 60.0
	hardItem.echoNote := 9
	hardFirst := ensemble_follow_decide(hardItem, guidedMatch, 17049.0)
	hardSecond := ensemble_follow_decide(hardItem, guidedMatch, 17057.0)
	hardThird := ensemble_follow_decide(hardItem, guidedMatch, 17065.0)
	ensemble_follow_self_assert(result, hardFirst.action = "wait"
		&& hardSecond.action = "wait" && hardThird.action = "emit"
		, "45-78ms changed note needs three exact frames instead of being lost")
	ensemble_follow_active := 1
	ensemble_follow_gate_armed := 0
	ensemble_follow_gate_attack_ms := 16900.0
	ensemble_follow_gate_peak_energy := 0.010
	ensemble_follow_gate_quiet_since_ms := 0.0
	ensemble_follow_gate_valley_energy := 0.002
	ensemble_follow_gate_probe_ms := 0.0
	ensemble_follow_gate_probe_count := 0
	ensemble_follow_gate_last_onset_probe := 0
	ensemble_follow_last_emit_note := 9
	legatoProbe := ensemble_follow_audio_gate(17040.0, 0.004, 0.007
		, 0.001, 0.0012, 4.0)
	ensemble_follow_self_assert(result, legatoProbe
		&& ensemble_follow_gate_last_onset_probe
		&& ensemble_follow_gate_probe_count = 1
		, "renewed score-timed attack opens analysis without rearming the tail")
	probeItem := ensemble_follow_new_pending(17040.0, 1.0)
	probeItem.echoRisk := 1
	probeItem.echoAge := 140.0
	probeItem.echoNote := 9
	probeItem.scoreProbe := 1
	probeFirst := ensemble_follow_decide(probeItem, guidedMatch, 17051.0)
	probeSecond := ensemble_follow_decide(probeItem, guidedMatch, 17061.0)
	ensemble_follow_self_assert(result, probeFirst.action = "wait"
		&& probeSecond.action = "emit"
		, "score-timed legato probe still needs two live pitch frames")
	; A score candidate may be early enough to reduce ambiguity, but the scheduler
	; is output-free. No TXT/session prediction may create a keydown by itself.
	ensemble_follow_predict_pending := ""
	ensemble_follow_pending := Array()
	ensemble_io_focus_ok := 1
	predictionScheduled := ensemble_follow_predict_schedule(17008.0)
	ensemble_follow_self_assert(result, !predictionScheduled
		&& !IsObject(ensemble_follow_predict_pending)
		&& ensemble_follow_pending.Length() = 0
		, "TXT prediction remains a candidate prior and never plays alone")
	Loop, 4
		ensemble_score_follow_observe(18000.0 + A_Index * 420.0
			, 20, 0.94, 1.0, 1)
	ensemble_follow_self_assert(result, ensemble_follow_state = "reacquire"
		&& ensemble_follow_jump_recovery_count >= 1
		&& ensemble_follow_last_voice_a_group_time < 0
		, "sustained disagreement releases the Voice A cursor for jump recovery")
	jumpLive := [7,8,9,11,10,9,8,7,5,7]
	For index, noteIndex in jumpLive
		ensemble_score_follow_observe(20500.0 + (index - 1) * 520.0
			, noteIndex + 1, 0.95, 1.0, 1)
	ensemble_follow_self_assert(result
		, ensemble_follow_state = "locked"
		&& ensemble_follow_transpose_steps = 1
		&& ensemble_follow_anchor_index >= 8
		, "reacquire contour locks a new TXT section after a live jump"
		, "state=" ensemble_follow_state " shift=" ensemble_follow_transpose_steps
			. " anchor=" ensemble_follow_anchor_index
			. " confidence=" Round(ensemble_follow_confidence, 3))

	; A peer may use a denser arrangement: keep the shared contour while adding
	; an ornament and skipping one guide note. The tolerant beam must still lock.
	ensemble_score_follow_reset(30000.0)
	arrangedLive := [{"dt":0.0, "note":7}, {"dt":560.0, "note":8}
		, {"dt":800.0, "note":12}, {"dt":1120.0, "note":9}
		, {"dt":1680.0, "note":11}, {"dt":2240.0, "note":10}
		, {"dt":2800.0, "note":8}, {"dt":3360.0, "note":7}
		, {"dt":3920.0, "note":5}, {"dt":4480.0, "note":7}]
	For _, event in arrangedLive
		ensemble_score_follow_observe(32000.0 + event.dt
			, event.note + 2, 0.94, 1.0, 1)
	ensemble_follow_self_assert(result, ensemble_follow_ever_locked
		&& (ensemble_follow_state = "locked"
			|| ensemble_follow_state = "degraded")
		&& ensemble_follow_transpose_steps = 2
		, "different arrangement with ornament and skipped guide note still locks"
		, "state=" ensemble_follow_state " ever=" ensemble_follow_ever_locked
			. " confidence=" ensemble_follow_confidence
			. " shift=" ensemble_follow_transpose_steps)
	ensemble_follow_score_guided := savedScoreGuided
	ensemble_score_follow_reset()
	return result
}
