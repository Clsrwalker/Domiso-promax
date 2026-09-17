; Conservative timbre-template layer for the F4 unknown-song piano mode.
; It identifies melody notes only.  Harmony still uses the original 21-band
; energies so a template failure cannot change chord/beat acquisition.

ensemble_timbre_init()
{
	global ensemble_timbre_templates, ensemble_timbre_ready
	global ensemble_timbre_profile_count

	ensemble_timbre_templates := Array()
	ensemble_timbre_profile_count := 0
	data := ensemble_timbre_profile_data()
	Loop, Parse, data, `n, `r
	{
		line := Trim(A_LoopField)
		if(line = "")
			continue
		fields := StrSplit(line, "|")
		if(fields.Length() != 4)
			continue
		parts := StrSplit(fields[4], ",")
		if(parts.Length() != 42)
			continue
		values := Array()
		normSq := 0.0
		For _, part in parts
		{
			value := part + 0.0
			values.Push(value)
			normSq += value * value
		}
		noteIndex := fields[2] + 0
		if(noteIndex < 0 || noteIndex > 20 || normSq <= 0)
			continue
		ensemble_timbre_templates.Push({"instrument":fields[1]
			, "note":noteIndex, "phase":fields[3], "values":values
			, "norm":Sqrt(normSq)})
	}
	ensemble_timbre_profile_count := ensemble_timbre_templates.Length()
	ensemble_timbre_ready := ensemble_timbre_profile_count = 126 ? 1 : 0
	return ensemble_timbre_ready
}

ensemble_timbre_instrument_name(code)
{
	if(code = "H")
		return "HarmonicKey"
	if(code = "P")
		return "LeapingSpiritPiano"
	if(code = "L")
		return "Lyre"
	return ""
}

ensemble_timbre_note_mask_factor(noteIndex, nowMs, onlyNote := -1)
{
	global ensemble_io_self_mask_until
	if(!IsObject(ensemble_io_self_mask_until) || nowMs < 0)
		return 1.0
	if(onlyNote >= 0)
	{
		if(noteIndex = onlyNote)
			return 0.06
		if(Mod(noteIndex, 7) = Mod(onlyNote, 7))
			return 0.30
		return 1.0
	}
	factor := 1.0
	For ownIndex, untilMs in ensemble_io_self_mask_until
	{
		if(nowMs > untilMs)
			continue
		if(noteIndex = ownIndex)
			factor := Min(factor, 0.06)
		else if(Mod(noteIndex, 7) = Mod(ownIndex, 7))
			factor := Min(factor, 0.30)
	}
	return factor
}

ensemble_timbre_match(features, nowMs := -1, maskOnlyNote := -1)
{
	global ensemble_timbre_templates, ensemble_timbre_ready
	result := {"reliable":0, "note":-1, "bestNote":-1, "score":0.0, "margin":0.0
		, "instrument":"", "singleLike":0, "polyphonicEvidence":0
		, "selected":Array()}
	if(!ensemble_timbre_ready || !IsObject(features) || features.Length() != 42)
		return result

	featureNormSq := 0.0
	Loop, 42
	{
		value := Max(0.0, features[A_Index] + 0.0)
		featureNormSq += value * value
	}
	if(featureNormSq <= 0.000000000001)
		return result
	featureNorm := Sqrt(featureNormSq)
	noteScores := Array()
	noteInstruments := Array()
	Loop, 21
	{
		noteScores.Push(-1.0)
		noteInstruments.Push("")
	}
	For _, profile in ensemble_timbre_templates
	{
		dot := 0.0
		Loop, 42
			dot += features[A_Index] * profile.values[A_Index]
		score := dot / Max(0.000001, featureNorm * profile.norm)
		score *= ensemble_timbre_note_mask_factor(profile.note, nowMs, maskOnlyNote)
		arrayIndex := profile.note + 1
		if(score > noteScores[arrayIndex])
		{
			noteScores[arrayIndex] := score
			noteInstruments[arrayIndex] := profile.instrument
		}
	}

	bestNote := -1
	bestScore := -1.0
	secondScore := -1.0
	Loop, 21
	{
		score := noteScores[A_Index]
		if(score > bestScore)
		{
			secondScore := bestScore
			bestScore := score
			bestNote := A_Index - 1
		}
		else if(score > secondScore)
			secondScore := score
	}
	if(bestNote < 0)
		return result
	margin := Max(0.0, bestScore - Max(0.0, secondScore))
	; A high runner-up cosine is not enough to prove a chord: one piano note's
	; harmonics can resemble another template.  Keep the proven single-note gate
	; and call a frame polyphonic only after a strong residual component survives.
	polyphonicEvidence := 0
	singleLike := bestScore >= 0.95 && margin >= 0.035
	selected := Array()
	if(singleLike)
		selected.Push(bestNote)
	else
	{
		; A mixed frame is decomposed into at most four note templates.  Choosing
		; the highest recovered note follows the melody instead of the loudest bass.
		residual := Array()
		Loop, 42
			residual.Push(Max(0.0, features[A_Index] / featureNorm))
		firstResidualScore := 0.0
		firstCoefficient := 0.0
		Loop, 4
		{
			pursuitStep := A_Index
			residualNormSq := 0.0
			Loop, 42
				residualNormSq += residual[A_Index] * residual[A_Index]
			if(residualNormSq <= 0.000000000001)
				break
			residualNorm := Sqrt(residualNormSq)
			pickedProfile := ""
			pickedScore := -1.0
			For _, profile in ensemble_timbre_templates
			{
				alreadySelected := 0
				For _, selectedNote in selected
				{
					if(selectedNote = profile.note)
					{
						alreadySelected := 1
						break
					}
				}
				if(alreadySelected)
					continue
				dot := 0.0
				Loop, 42
					dot += residual[A_Index] * profile.values[A_Index]
				score := dot / Max(0.000001, residualNorm * profile.norm)
				score *= ensemble_timbre_note_mask_factor(profile.note, nowMs, maskOnlyNote)
				if(score > pickedScore)
				{
					pickedScore := score
					pickedProfile := profile
				}
			}
			if(!IsObject(pickedProfile))
				break
			coefficient := 0.0
			Loop, 42
				coefficient += residual[A_Index]
					* pickedProfile.values[A_Index] / pickedProfile.norm
			coefficient := Max(0.0, coefficient)
			if(pursuitStep = 1)
			{
				firstResidualScore := pickedScore
				firstCoefficient := coefficient
			}
			else if(pickedScore < 0.18
			|| coefficient < 0.16 || coefficient < firstCoefficient * 0.28)
				break
			selected.Push(pickedProfile.note)
			Loop, 42
			{
				templateValue := pickedProfile.values[A_Index] / pickedProfile.norm
				residual[A_Index] := Max(0.0, residual[A_Index]
					- 0.70 * coefficient * templateValue)
			}
		}
	}
	polyphonicEvidence := selected.Length() > 1 ? 1 : 0

	melodyNote := bestNote
	For _, selectedNote in selected
		melodyNote := Max(melodyNote, selectedNote)
	; A chord spreads energy over several templates and therefore has a lower
	; best-single-template cosine.  Its residual proof plus frame stability in the
	; follower replaces the single-note margin requirement.
	result.reliable := bestScore >= (polyphonicEvidence ? 0.66 : 0.78) ? 1 : 0
	result.note := melodyNote
	result.bestNote := bestNote
	result.score := bestScore
	result.margin := margin
	result.instrument := ensemble_timbre_instrument_name(noteInstruments[bestNote + 1])
	result.singleLike := singleLike ? 1 : 0
	result.polyphonicEvidence := polyphonicEvidence ? 1 : 0
	result.selected := selected
	return result
}

ensemble_timbre_self_test()
{
	global ensemble_timbre_templates, ensemble_timbre_profile_count
	result := {"ok":1, "passed":0, "failed":0, "failures":Array()}
	if(!ensemble_timbre_init())
	{
		result.ok := 0
		result.failed := 1
		result.failures.Push({"name":"timbre profile count"
			, "detail":"count=" ensemble_timbre_profile_count})
		return result
	}
	For profileIndex, profile in ensemble_timbre_templates
	{
		match := ensemble_timbre_match(profile.values, -1)
		if(match.reliable && match.note = profile.note)
			result.passed += 1
		else
		{
			result.ok := 0
			result.failed += 1
			result.failures.Push({"name":"timbre profile " profileIndex
				, "detail":profile.instrument . " note=" . profile.note
					. " got=" . match.note . " score=" . Round(match.score, 3)})
		}
	}
	; Equal-energy C-E-G notes spread across all three octaves exercise chord
	; decomposition, inversions and top-voice extraction for every timbre phase.
	For _, instrumentCode in ["H", "P", "L"]
	{
		For _, phaseCode in ["A", "B"]
		{
			features := Array()
			Loop, 42
				features.Push(0.0)
			For _, chordNote in [0, 9, 18]
			{
				foundProfile := ""
				For _, profile in ensemble_timbre_templates
				{
					if(profile.instrument = instrumentCode
					&& profile.phase = phaseCode && profile.note = chordNote)
					{
						foundProfile := profile
						break
					}
				}
				if(IsObject(foundProfile))
				{
					Loop, 42
						features[A_Index] += foundProfile.values[A_Index]
				}
			}
			match := ensemble_timbre_match(features, -1)
			containsAll := match.selected.Length() >= 3
			For _, chordNote in [0, 9, 18]
			{
				containsNote := 0
				For _, selectedNote in match.selected
				{
					if(selectedNote = chordNote)
					{
						containsNote := 1
						break
					}
				}
				containsAll := containsAll && containsNote
			}
			if(match.reliable && match.polyphonicEvidence
			&& match.note = 18 && containsAll)
				result.passed += 1
			else
			{
				result.ok := 0
				result.failed += 1
				result.failures.Push({"name":"timbre chord " instrumentCode phaseCode
					, "detail":"top=" match.note " voices=" match.selected.Length()
						. " score=" Round(match.score, 3)})
			}
		}
	}
	return result
}
