; Read-only score preparation for TXT-guided melody following.
; This module copies the normal playback array and never writes back to it.

ensemble_score_snapshot_refresh()
{
	global genshin_play_array, beat_time_markers
	global yihuan_play_time_scale, ensemble_active, ensemble_mode
	global ensemble_score_events, ensemble_score_groups, ensemble_score_anchors
	global ensemble_score_frames, ensemble_score_tempo_markers
	global ensemble_score_prediction_groups, ensemble_score_prediction_role
	global ensemble_score_ready, ensemble_score_duration_ms, ensemble_score_total_beats
	global ensemble_score_snapshot_version

	events := Array()
	if(IsObject(genshin_play_array))
	{
		For _, sourceEvent in genshin_play_array
		{
			if(!IsObject(sourceEvent) || !sourceEvent.HasKey("delay"))
				continue
			pitch := sourceEvent.HasKey("pitch") ? sourceEvent.pitch + 0 : 0
			voiceMask := sourceEvent.HasKey("voiceMask")
				? sourceEvent.voiceMask + 0 : 8
			noteIndex := ensemble_score_note_index_from_pitch(pitch)
			if(noteIndex < 0 && sourceEvent.HasKey("note"))
				noteIndex := ensemble_score_note_index_from_key(sourceEvent.note)
			if(noteIndex < 0)
				continue
			durationMs := sourceEvent.HasKey("time")
				? Max(1.0, sourceEvent.time + 0.0) : 1.0
			events.Push({"time":Max(0.0, sourceEvent.delay + 0.0)
				, "duration":durationMs, "note":noteIndex
				, "pc":ensemble_score_note_pitch_class(noteIndex)
				, "key":ensemble_score_key_for_note(noteIndex), "pitch":pitch
				, "voiceMask":voiceMask
				, "role":voiceMask & 1 ? "melody"
					: (voiceMask & 6 ? "accompaniment" : "unknown")
				, "group":0, "beat":0.0
				, "durationBeats":0.0})
		}
	}
	ensemble_score_sort_events(events)

	timeScale := yihuan_play_time_scale + 0.0
	if(timeScale <= 0)
		timeScale := 1.0
	markers := Array()
	if(IsObject(beat_time_markers))
	{
		For _, sourceMarker in beat_time_markers
		{
			if(!IsObject(sourceMarker) || !sourceMarker.HasKey("beatMs")
			|| sourceMarker.beatMs + 0.0 <= 0)
				continue
			markers.Push({"time":Max(0.0, sourceMarker.delay * timeScale)
				, "beatMs":sourceMarker.beatMs * timeScale, "beat":0.0})
		}
	}
	if(markers.Length() < 1)
		markers.Push({"time":0.0, "beatMs":750.0, "beat":0.0})
	ensemble_score_prepare_tempo_markers(markers)

	For _, event in events
	{
		event.beat := ensemble_score_time_to_beat_from(markers, event.time)
		localBeatMs := ensemble_score_beat_ms_at_time_from(markers, event.time)
		event.durationBeats := localBeatMs > 0
			? event.duration / localBeatMs : 0.0
	}

	groups := ensemble_score_build_groups(events)
	guideEvents := Array()
	hasVoiceA := 0
	For _, event in events
	{
		if(event.voiceMask & 1)
		{
			hasVoiceA := 1
			guideEvents.Push(event)
		}
	}
	if(hasVoiceA)
	{
		guideGroups := ensemble_score_build_groups(guideEvents)
		anchors := ensemble_score_extract_melody(guideGroups)
	}
	else
		anchors := Array()
	predictionGroups := ensemble_score_build_prediction_groups(anchors)
	durationMs := 0.0
	For _, event in events
		durationMs := Max(durationMs, event.time + event.duration)
	totalBeats := ensemble_score_time_to_beat_from(markers, durationMs)
	frames := ensemble_score_build_harmony_frames(events, anchors, totalBeats)

	; Publish only complete, detached structures. A timer tick can therefore never
	; observe a half-built snapshot while Resolve is parsing a new score.
	ensemble_score_events := events
	ensemble_score_groups := groups
	ensemble_score_anchors := anchors
	ensemble_score_frames := frames
	ensemble_score_tempo_markers := markers
	ensemble_score_prediction_groups := predictionGroups
	ensemble_score_prediction_role := hasVoiceA
		? "Voice A melody guide" : "no Voice A guide; direct shadow"
	ensemble_score_duration_ms := durationMs
	ensemble_score_total_beats := totalBeats
	ensemble_score_ready := hasVoiceA && events.Length() >= 4 && anchors.Length() >= 4
		&& predictionGroups.Length() >= 4 && frames.Length() >= 1
	if(ensemble_score_snapshot_version = "")
		ensemble_score_snapshot_version := 0
	ensemble_score_snapshot_version += 1
	if(ensemble_active && ensemble_mode = "piano")
		ensemble_score_follow_reset(A_TickCount)
	return ensemble_score_ready
}

ensemble_score_build_prediction_groups(anchors)
{
	groups := Array()
	For index, anchor in anchors
	{
		if(!anchor.reliable)
			continue
		nextGapMs := 0.0
		nextIndex := index + 1
		while(nextIndex <= anchors.Length())
		{
			if(anchors[nextIndex].reliable)
			{
				nextGapMs := Max(0.0, anchors[nextIndex].time - anchor.time)
				break
			}
			nextIndex += 1
		}
		durationMs := anchor.HasKey("duration")
			? Max(1.0, anchor.duration + 0.0) : 110.0
		if(nextGapMs > 0)
			durationMs := Min(durationMs, Max(55.0, nextGapMs * 0.72))
		groups.Push({"time":anchor.time, "beat":anchor.beat
			, "duration":Max(55.0, durationMs), "nextGap":nextGapMs
			, "notes":[anchor.note]
			, "optional":anchor.HasKey("optional") ? anchor.optional : 0})
	}
	return groups
}

ensemble_score_note_index_from_pitch(pitch)
{
	pitches := [48, 50, 52, 53, 55, 57, 59
		, 60, 62, 64, 65, 67, 69, 71
		, 72, 74, 76, 77, 79, 81, 83]
	For index, candidate in pitches
	{
		if(pitch = candidate)
			return index - 1
	}
	return -1
}

ensemble_score_note_index_from_key(keyName)
{
	keys := ["z", "x", "c", "v", "b", "n", "m"
		, "a", "s", "d", "f", "g", "h", "j"
		, "q", "w", "e", "r", "t", "y", "u"]
	For index, candidate in keys
	{
		if(keyName = candidate)
			return index - 1
	}
	return -1
}

ensemble_score_key_for_note(noteIndex)
{
	keys := ["z", "x", "c", "v", "b", "n", "m"
		, "a", "s", "d", "f", "g", "h", "j"
		, "q", "w", "e", "r", "t", "y", "u"]
	if(noteIndex < 0 || noteIndex >= keys.Length())
		return ""
	return keys[noteIndex + 1]
}

ensemble_score_note_pitch_class(noteIndex)
{
	classes := [0, 2, 4, 5, 7, 9, 11]
	if(noteIndex < 0 || noteIndex > 20)
		return -1
	return classes[Mod(noteIndex, 7) + 1]
}

ensemble_score_note_name(noteIndex)
{
	names := ["C", "D", "E", "F", "G", "A", "B"]
	if(noteIndex < 0 || noteIndex > 20)
		return "?"
	return names[Mod(noteIndex, 7) + 1] (3 + Floor(noteIndex / 7))
}

ensemble_score_sort_events(ByRef events)
{
	index := 2
	while(index <= events.Length())
	{
		value := events[index]
		position := index - 1
		while(position >= 1)
		{
			previous := events[position]
			if(previous.time < value.time
			|| (previous.time = value.time && previous.note <= value.note))
				break
			events[position + 1] := previous
			position -= 1
		}
		events[position + 1] := value
		index += 1
	}
}

ensemble_score_prepare_tempo_markers(ByRef markers)
{
	index := 2
	while(index <= markers.Length())
	{
		value := markers[index]
		position := index - 1
		while(position >= 1 && markers[position].time > value.time)
		{
			markers[position + 1] := markers[position]
			position -= 1
		}
		markers[position + 1] := value
		index += 1
	}
	if(markers[1].time > 0)
		markers.InsertAt(1, {"time":0.0, "beatMs":markers[1].beatMs, "beat":0.0})
	markers[1].beat := 0.0
	index := 2
	while(index <= markers.Length())
	{
		previous := markers[index - 1]
		current := markers[index]
		current.beat := previous.beat
			+ Max(0.0, current.time - previous.time) / previous.beatMs
		index += 1
	}
}

ensemble_score_time_to_beat_from(markers, timeMs)
{
	if(!IsObject(markers) || markers.Length() < 1)
		return Max(0.0, timeMs) / 750.0
	selected := markers[1]
	For _, marker in markers
	{
		if(marker.time > timeMs)
			break
		selected := marker
	}
	return selected.beat + Max(0.0, timeMs - selected.time) / selected.beatMs
}

ensemble_score_beat_ms_at_time_from(markers, timeMs)
{
	if(!IsObject(markers) || markers.Length() < 1)
		return 750.0
	selected := markers[1]
	For _, marker in markers
	{
		if(marker.time > timeMs)
			break
		selected := marker
	}
	return selected.beatMs
}

ensemble_score_time_to_beat(timeMs)
{
	global ensemble_score_tempo_markers
	return ensemble_score_time_to_beat_from(ensemble_score_tempo_markers, timeMs)
}

ensemble_score_beat_ms_at_time(timeMs)
{
	global ensemble_score_tempo_markers
	return ensemble_score_beat_ms_at_time_from(ensemble_score_tempo_markers, timeMs)
}

ensemble_score_build_groups(events)
{
	groups := Array()
	For _, event in events
	{
		if(groups.Length() < 1
		|| event.time - groups[groups.Length()].time > 26.0)
		{
			group := {"time":event.time, "beat":event.beat, "events":Array()
				, "melodyNote":-1, "melodyEvent":0}
			groups.Push(group)
		}
		group := groups[groups.Length()]
		group.events.Push(event)
		event.group := groups.Length()
	}
	return groups
}

ensemble_score_extract_melody(groups)
{
	anchors := Array()
	if(!IsObject(groups) || groups.Length() < 1)
		return anchors

	layers := Array()
	For groupIndex, group in groups
	{
		states := Array()
		topNote := -1
		For _, event in group.events
			topNote := Max(topNote, event.note)
		For eventIndex, event in group.events
		{
			localScore := event.note / 20.0 * 0.62
				+ Min(2.0, event.durationBeats) * 0.22
			if(event.note = topNote)
				localScore += 1.08
			if(group.events.Length() = 1)
				localScore += 0.18
			bestScore := localScore
			bestPrevious := 0
			if(groupIndex > 1)
			{
				bestScore := -999999.0
				previousStates := layers[groupIndex - 1]
				For previousIndex, previousState in previousStates
				{
					difference := Abs(event.note - previousState.note)
					transition := -difference * 0.075
					if(difference <= 2)
						transition += 0.28
					else if(difference > 7)
						transition -= 0.32
					candidateScore := previousState.score + localScore + transition
					if(candidateScore > bestScore)
					{
						bestScore := candidateScore
						bestPrevious := previousIndex
					}
				}
			}
			states.Push({"score":bestScore, "previous":bestPrevious
				, "eventIndex":eventIndex, "note":event.note})
		}
		layers.Push(states)
	}

	lastLayer := layers[layers.Length()]
	bestStateIndex := 1
	For index, state in lastLayer
	{
		if(state.score > lastLayer[bestStateIndex].score)
			bestStateIndex := index
	}
	groupIndex := groups.Length()
	while(groupIndex >= 1)
	{
		state := layers[groupIndex][bestStateIndex]
		group := groups[groupIndex]
		group.melodyEvent := state.eventIndex
		group.melodyNote := state.note
		For eventIndex, event in group.events
			event.role := eventIndex = state.eventIndex ? "melody" : "accompaniment"
		bestStateIndex := state.previous
		groupIndex -= 1
	}

	previousBeat := -1000.0
	previousNote := -1
	For groupIndex, group in groups
	{
		event := group.events[group.melodyEvent]
		gapBeats := previousBeat > -999 ? event.beat - previousBeat : 99.0
		optional := event.durationBeats < 0.24 || gapBeats < 0.16
		if(previousNote = event.note && gapBeats < 0.10)
			optional := 1
		; Keep every onset group for score following, but do not present a short
		; isolated bass note as if it were a trustworthy melody note.
		reliable := !(event.note < 4 && event.durationBeats < 0.34
			&& group.events.Length() = 1)
		if(gapBeats < 0.13 && event.durationBeats < 0.20)
			reliable := 0
		groupNotes := Array()
		groupPcs := Array()
		For _, groupEvent in group.events
		{
			groupNotes.Push(groupEvent.note)
			if(!ensemble_score_array_contains(groupPcs, groupEvent.pc))
				groupPcs.Push(groupEvent.pc)
		}
		anchors.Push({"time":event.time, "beat":event.beat, "note":event.note
			, "pc":event.pc, "durationBeats":event.durationBeats
			, "duration":event.duration
			, "optional":optional ? 1 : 0, "reliable":reliable ? 1 : 0
			, "notes":groupNotes, "pcs":groupPcs
			, "attackCount":group.events.Length(), "group":groupIndex})
		previousBeat := event.beat
		previousNote := event.note
	}
	return anchors
}

ensemble_score_chord_candidates()
{
	return [{"name":"C", "pcs":[0,4,7]}, {"name":"Dm", "pcs":[2,5,9]}
		, {"name":"Em", "pcs":[4,7,11]}, {"name":"F", "pcs":[5,9,0]}
		, {"name":"G", "pcs":[7,11,2]}, {"name":"Am", "pcs":[9,0,4]}]
}

ensemble_score_array_contains(array, value)
{
	For _, item in array
	{
		if(item = value)
			return 1
	}
	return 0
}

ensemble_score_build_harmony_frames(events, anchors, totalBeats)
{
	frames := Array()
	if(!IsObject(events) || events.Length() < 1)
		return frames
	frameCount := Max(1, Ceil(Max(0.0, totalBeats) * 2.0) + 1)
	eventStart := 1
	melodyAnchors := Array()
	For _, anchor in anchors
	{
		if(anchor.reliable)
			melodyAnchors.Push(anchor)
	}
	anchorIndex := 0
	densityStart := 1
	densityEnd := 0
	previousChord := ""
	Loop, % frameCount
	{
		frameBeat := (A_Index - 1) / 2.0
		lowerBeat := frameBeat - 0.32
		upperBeat := frameBeat + 1.08
		while(eventStart <= events.Length()
		&& events[eventStart].beat < lowerBeat)
			eventStart += 1

		lastFrameChord := previousChord
		candidates := ensemble_score_chord_candidates()
		bestName := ""
		bestScore := -999999.0
		secondScore := -999999.0
		evidence := 0.0
		index := eventStart
		while(index <= events.Length() && events[index].beat <= upperBeat)
		{
			event := events[index]
			distance := Abs(event.beat - frameBeat)
			weight := Max(0.16, 1.18 - distance * 0.62)
			weight *= event.role = "accompaniment" ? 1.28 : 0.68
			weight *= 1.0 + Min(1.2, event.durationBeats) * 0.16
			evidence += weight
			For _, candidate in candidates
			{
				if(!candidate.HasKey("score"))
					candidate.score := 0.0
				if(ensemble_score_array_contains(candidate.pcs, event.pc))
				{
					candidate.score += weight
					if(candidate.pcs[1] = event.pc)
						candidate.score += weight * 0.20
				}
				else
					candidate.score -= weight * 0.34
			}
			index += 1
		}
		For _, candidate in candidates
		{
			if(candidate.name = previousChord)
				candidate.score += 0.14
			if(candidate.score > bestScore)
			{
				secondScore := bestScore
				bestScore := candidate.score
				bestName := candidate.name
			}
			else if(candidate.score > secondScore)
				secondScore := candidate.score
		}
		margin := bestScore - secondScore
		confidence := evidence > 0
			? Max(0.0, Min(1.0, 0.28 + margin / (evidence + 0.6))) : 0.0
		if(bestScore < 0.30 || confidence < 0.30)
			bestName := previousChord
		if(bestName != "")
			previousChord := bestName

		while(anchorIndex < melodyAnchors.Length()
		&& melodyAnchors[anchorIndex + 1].beat <= frameBeat + 0.001)
			anchorIndex += 1
		melodyNote := -1
		previousDistance := 999.0
		nextDistance := 999.0
		melodyAttack := 0
		melodyHeld := 0
		if(melodyAnchors.Length() > 0)
		{
			if(anchorIndex >= 1)
			{
				previousAnchor := melodyAnchors[anchorIndex]
				previousDistance := Max(0.0, frameBeat - previousAnchor.beat)
				if(previousDistance <= 1.30)
					melodyNote := previousAnchor.note
				if(frameBeat <= previousAnchor.beat
					+ Max(0.10, previousAnchor.durationBeats) + 0.06)
					melodyHeld := 1
				if(previousDistance <= 0.14)
					melodyAttack := 1
			}
			if(anchorIndex < melodyAnchors.Length())
			{
				nextAnchor := melodyAnchors[anchorIndex + 1]
				nextDistance := Max(0.0, nextAnchor.beat - frameBeat)
				if(nextDistance <= 0.14)
					melodyAttack := 1
				if(nextDistance < previousDistance && nextDistance <= 1.05)
					melodyNote := nextAnchor.note
			}
		}
		while(densityStart <= melodyAnchors.Length()
		&& melodyAnchors[densityStart].beat < frameBeat - 1.0)
			densityStart += 1
		while(densityEnd < melodyAnchors.Length()
		&& melodyAnchors[densityEnd + 1].beat <= frameBeat + 1.0)
			densityEnd += 1
		melodyDensity := densityEnd >= densityStart
			? densityEnd - densityStart + 1 : 0
		melodyRest := !melodyAttack && !melodyHeld
			&& previousDistance > 0.30 && nextDistance > 0.30
		chordChanged := bestName != "" && bestName != lastFrameChord
		frames.Push({"beat":frameBeat, "chord":bestName
			, "confidence":confidence, "melodyNote":melodyNote
			, "melodyAttack":melodyAttack, "melodyHeld":melodyHeld
			, "melodyRest":melodyRest, "melodyDensity":melodyDensity
			, "previousMelodyDistance":previousDistance
			, "nextMelodyDistance":nextDistance
			, "chordChanged":chordChanged})
	}
	return frames
}

ensemble_score_accompaniment_plan(scoreBeat, meter, degraded := 0)
{
	frame := ensemble_score_frame_at_beat(scoreBeat)
	if(!IsObject(frame) || frame.chord = "" || frame.confidence < 0.24)
		return {"action":"rest", "beat":scoreBeat}
	if(meter < 3)
		meter := 4
	phase := Mod(scoreBeat, meter)
	if(phase < 0)
		phase += meter
	isInteger := Abs(scoreBeat - Round(scoreBeat)) < 0.12
	isHalf := Abs(scoreBeat * 2 - Round(scoreBeat * 2)) < 0.12
		&& !isInteger
	isDownbeat := isInteger && (phase < 0.12 || meter - phase < 0.12)

	action := "rest"
	if(degraded)
	{
		if(isDownbeat)
			action := "bass"
	}
	else if(frame.melodyAttack)
	{
		; Do not shadow a known melody attack. Only a harmonic change or a true
		; downbeat gets a quiet bass foundation underneath it.
		if(isDownbeat || (isInteger && frame.chordChanged))
			action := "bass"
	}
	else if(frame.melodyDensity >= 6)
	{
		if(isDownbeat)
			action := "bass"
		else if(isInteger && frame.chordChanged)
			action := "bass"
	}
	else if(frame.melodyRest)
	{
		if(isDownbeat)
			action := "open"
		else if(isHalf)
			action := "support"
		else if(isInteger && frame.chordChanged)
			action := "bass"
	}
	else if(frame.melodyHeld)
	{
		if(isDownbeat)
			action := "bass"
		else if(isHalf && frame.melodyDensity <= 4
		&& frame.nextMelodyDistance > 0.22
		&& Mod(Floor(scoreBeat), 2) = 0)
			action := "support"
	}
	else
	{
		if(isDownbeat || (isInteger && frame.chordChanged))
			action := "bass"
		else if(isHalf && frame.nextMelodyDistance > 0.30
		&& Mod(Floor(scoreBeat), 2) = 0)
			action := "support"
	}
	return {"action":action, "beat":scoreBeat, "chord":frame.chord
		, "confidence":frame.confidence, "melodyNote":frame.melodyNote
		, "melodyAttack":frame.melodyAttack
		, "melodyDensity":frame.melodyDensity}
}

ensemble_score_frame_at_beat(scoreBeat)
{
	global ensemble_score_frames
	if(!IsObject(ensemble_score_frames) || ensemble_score_frames.Length() < 1)
		return ""
	index := Round(Max(0.0, scoreBeat) * 2.0) + 1
	index := Max(1, Min(ensemble_score_frames.Length(), index))
	return ensemble_score_frames[index]
}

ensemble_score_snapshot_summary()
{
	global ensemble_score_ready, ensemble_score_events, ensemble_score_anchors
	global ensemble_score_total_beats, ensemble_score_prediction_groups
	global ensemble_score_prediction_role
	if(!ensemble_score_ready)
		return "no usable Voice A guide; direct shadow remains available"
	return ensemble_score_events.Length() " notes / "
		. ensemble_score_anchors.Length() " follow anchors / "
		. ensemble_score_prediction_groups.Length() " melody predictions / "
		. ensemble_score_prediction_role " / "
		. Round(ensemble_score_total_beats, 1) " beats"
}
