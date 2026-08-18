; Tolerant online score follower for loaded-score-guided piano accompaniment.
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
	global ensemble_follow_last_observation_score
	global ensemble_follow_last_scheduled_score_beat
	global ensemble_follow_due_plan

	if(nowMs <= 0)
		nowMs := A_TickCount
	ensemble_follow_state := ensemble_score_ready ? "listening" : "fallback"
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
	ensemble_follow_last_observation_score := 0.0
	ensemble_follow_last_scheduled_score_beat := -100000
	ensemble_follow_due_plan := ""
}

ensemble_score_follow_observe(liveMs, noteIndex, confidence := 1.0
	, strength := 1.0, isAttack := 1)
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

	if(!ensemble_score_ready || !IsObject(ensemble_score_anchors)
	|| ensemble_score_anchors.Length() < 4 || noteIndex < 0)
		return 0
	if(liveMs <= 0)
		liveMs := A_TickCount
	ensemble_follow_observation_count += 1

	if(!IsObject(ensemble_follow_hypotheses)
	|| ensemble_follow_hypotheses.Length() < 1)
	{
		ensemble_follow_hypotheses := ensemble_score_follow_seed(liveMs, noteIndex)
		ensemble_follow_state := "candidate"
		ensemble_score_follow_publish_best()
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
		ensemble_score_follow_insert_hypothesis(nextHypotheses, ignored, 24)

		maxAdvance := Min(18, ensemble_score_anchors.Length() - hypothesis.index)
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
				, candidate, melodyMatch)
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
				, "lastWasMelody":melodyMatch >= 0.86 ? 1 : 0}
			ensemble_score_follow_insert_hypothesis(nextHypotheses
				, newHypothesis, 24)
			advance += 1
		}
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
	}
	else if(ensemble_follow_state != "locked"
	&& ensemble_follow_state != "degraded"
	&& ensemble_follow_state != "reacquire")
		ensemble_follow_state := "candidate"

	if(!ensemble_follow_ever_locked && liveMs - ensemble_follow_start_ms >= 14000
	&& ensemble_follow_observation_count >= 8)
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
		melodyMatch := 0.0
		pitchScore := ensemble_score_follow_anchor_pitch_score(noteIndex
			, anchor, melodyMatch)
		if(pitchScore < 0.70)
			continue
		quality := 0.38 + pitchScore * 0.52
		hypothesis := {"index":index, "quality":quality, "matches":1
			, "lastNote":noteIndex, "lastLive":liveMs
			, "lastAnchorNote":anchor.note, "lastScoreTime":anchor.time
			, "tempoRatio":1.0, "lastScore":pitchScore
			, "anchorLive":liveMs
			, "lastWasMelody":melodyMatch >= 0.86 ? 1 : 0}
		allHypotheses.Push(hypothesis)
	}
	hypotheses := ensemble_score_follow_distribute_seeds(allHypotheses, 24)
	; If pitch-class matching found nothing, keep exact-register near misses so a
	; single detector error does not permanently prevent acquisition.
	if(hypotheses.Length() < 1)
	{
		allHypotheses := Array()
		For index, anchor in ensemble_score_anchors
		{
			melodyMatch := 0.0
			pitchScore := ensemble_score_follow_anchor_pitch_score(noteIndex
				, anchor, melodyMatch)
			if(pitchScore < 0.20)
				continue
			hypothesis := {"index":index, "quality":0.30 + pitchScore * 0.35
				, "matches":0, "lastNote":noteIndex, "lastLive":liveMs
				, "lastAnchorNote":anchor.note, "lastScoreTime":anchor.time
				, "tempoRatio":1.0, "lastScore":pitchScore
				, "anchorLive":liveMs
				, "lastWasMelody":melodyMatch >= 0.86 ? 1 : 0}
			allHypotheses.Push(hypothesis)
		}
		hypotheses := ensemble_score_follow_distribute_seeds(allHypotheses, 24)
	}
	return hypotheses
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
	, ByRef melodyMatch)
{
	melodyMatch := ensemble_score_follow_pitch_score(liveNote, anchor.note)
	if(melodyMatch >= 0.88)
		return melodyMatch
	bestScore := melodyMatch
	if(anchor.HasKey("notes") && IsObject(anchor.notes))
	{
		livePc := ensemble_score_note_pitch_class(liveNote)
		For _, scoreNote in anchor.notes
		{
			if(liveNote = scoreNote)
				bestScore := Max(bestScore, 0.82)
			else if(livePc = ensemble_score_note_pitch_class(scoreNote))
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
	global ensemble_follow_tempo_ratio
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
