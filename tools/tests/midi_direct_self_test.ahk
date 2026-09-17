#Requires AutoHotkey v1.1.34
#NoEnv
#NoTrayIcon
#SingleInstance Off
SetBatchLines, -1
SetWorkingDir, %A_ScriptDir%
FileEncoding, UTF-8
OnError(Func("test_unhandled_error"))
Thread, NoTimers
failures := [], assertions := 0, sink := [], statuses := []
test_python := A_Args[1], test_engine := A_Args[2], test_cases := A_Args[3], test_source := A_Args[4]
Notes := new MidiTestSink()
current_game := "genshin", current_score_path := "fixture.mid", sheet_mode := "midi"
midi_direct_source_hash := "__SOURCE_HASH__", midi_direct_current_recipe := "literal_melodylock"
midi_direct_generation := 1, midi_direct_job := "", midi_direct_status := "ready"
genshin_note_map := {60:"a",64:"d",48:"z"}, genshin_play_array := []
genshin_pressed_array := [], genshin_resume_array := [], genshin_pressed_p := 1
chord_humanize_pending_array := [], human_play_pending_array := [], beat_time_markers := []
voice_active_mode := "full", voice_pending_mode := "", voice_target_mode := "melody"
struggle_enabled := 0, chord_humanize_enabled := 0, ensemble_active := 0
isBtn1Playing := 0, isBtn1Paused := 0, isBtn2Playing := 0, isBtn2Paused := 0
score_output_muted := 0, score_output_suppressed_until_ms := 0
yihuan_play_time_scale := 1, yihuan_play_speed_percent := 100, instrument_select := 1
yihuan_play_hold_min_ms := 150, yihuan_play_same_key_gap_ms := 30
yihuan_play_key_delay_ms := -1, yihuan_play_press_ms := -1
playback_total_ms := 0, playback_seek_ms := 0, playback_pending_seek_ms := 0
global_mode := 1, gui_id := -1, gDebug := 0, nonAdmin := 0, midi_device := 1
live_speed_smoothing_ms := 120, live_phase_smoothing_ms := 60, live_phase_kp := 0.45
live_phase_max_rate := 0.05, live_phase_held_max_rate := 0.1, live_phase_deadband_ms := 1.5
DllCall("QueryPerformanceFrequency", "Int64P", freq)
live_speed_reset(), live_phase_reset()
test_phase("parser and apply")

assert(midi_direct_hash(A_ScriptDir "\source.bin")=midi_direct_source_hash, "SHA256 uses source bytes")
hashA := midi_direct_hash("", "source|genshin|literal_melodylock|v1", 1)
hashB := midi_direct_hash("", "source|sky|sky_melodylock|v1", 1)
assert(StrLen(hashA)=64 && hashA!=hashB, "cache hash isolates game and recipe")
assert(hashA!=midi_direct_hash("", "source|genshin|literal_melodylock|v2", 1), "cache hash isolates engine identity")
assert(midi_direct_default_recipe("genshin")="literal_melodylock", "Genshin default recipe")
assert(midi_direct_default_recipe("sky")="sky_melodylock", "Sky default recipe")
assert(midi_direct_default_recipe("yihuan")="yihuan_melodylock", "Yihuan default recipe")
assert(!midi_direct_valid_recipe("sky_melodylock", "genshin"), "recipe belongs to selected game")
assert(midi_direct_read_events("valid.events"), "valid numeric protocol parsed")
assert(midi_direct_notes.Length()=4 && midi_direct_tempos.Length()=2, "all note and tempo rows retained")
FileRead, good, valid.events
good := StrReplace(good, "`r")

bad := StrReplace(good, "LYRIO_EVENTS`t1", "LYRIO_EVENTS`t1junk")
assert_rejected(bad, "header suffix rejected")
bad := StrReplace(good, "NOTE`t0.000`t1000.500`t60`t90`tA", "NOTE`tjunk`t1000.500`t60`t90`tA")
assert_rejected(bad, "non-numeric note onset rejected")
bad := StrReplace(good, "`t60`t90`tA", "`t60.5`t90`tA")
assert_rejected(bad, "fractional MIDI pitch rejected")
bad := StrReplace(good, "`t60`t90`tA", "`t60`t90.5`tA")
assert_rejected(bad, "fractional velocity rejected")
bad := StrReplace(good, "NOTE`t0.000`t1000.500`t60`t90`tA", "NOTE`t0.000`t1000.500`t60`t90")
assert_rejected(bad, "malformed NOTE row rejected")
assert_rejected(good "UNKNOWN`t1`n", "unknown protocol row rejected")
assert_rejected(good "META`tduration_ms`t99999`n", "duplicate metadata rejected")
assert_rejected(StrReplace(good, "META`tduration_ms`t3500.500`n", ""), "missing duration rejected")
assert_rejected(StrReplace(good, "META`tduration_ms`t3500.500", "META`tduration_ms`t-1"), "negative duration rejected")
assert_rejected(StrReplace(good, "META`tnote_count`t4", "META`tnote_count`t5"), "truncated note count rejected")
assert_rejected(StrReplace(good, "META`tsource_hash`t" midi_direct_source_hash, "META`tsource_hash`twrong"), "wrong source hash rejected")
assert_rejected(StrReplace(good, "META`ttarget`tgenshin", "META`ttarget`tsky"), "wrong game cache rejected")
assert_rejected(StrReplace(good, "META`trecipe`tliteral_melodylock", "META`trecipe`toriginal"), "wrong recipe cache rejected")
assert_rejected(StrReplace(good, "META`tengine_version`t1.0.0", "META`tengine_version`t999.0.0"), "wrong engine protocol version rejected")
assert_rejected(StrReplace(good, "TEMPO`t0.000`t120", "TEMPO`t0.000`t0"), "zero tempo rejected")
assert_rejected(StrReplace(good, "NOTE`t0.000`t1000.500", "NOTE`t0.000`t999999999999"), "unbounded duration rejected")
assert_rejected(StrReplace(good, "NOTE`t0.000`t1000.500", "NOTE`t1000.500`t0.000"), "negative interval rejected")
assert_rejected(StrReplace(good, "`t60`t90`tA", "`t127`t90`tA"), "out-of-layout pitch rejected before event installation")
assert(midi_direct_read_events("valid.events"), "valid cache remains reloadable after corrupt candidates")

midi_direct_apply_events()
priorTimeline := Notes.Timeline, priorGameEvents := genshin_play_array
assert(!midi_direct_apply_events(midi_direct_generation-1) && Notes.Timeline=priorTimeline && genshin_play_array=priorGameEvents, "stale generation cannot install prepared event state")
crossVoice := [{delay:0,time:100,note:"a",pitch:60,voiceMask:1}, {delay:10,time:900,note:"a",pitch:60,voiceMask:2}]
optimize_genshin_play_array(crossVoice)
assert(crossVoice.Length()=2 && crossVoice[1].voiceMask=1 && crossVoice[2].voiceMask=2, "native MIDI optimizer preserves close cross-voice durations")
assert(genshin_play_array.Length()=4, "fractional MIDI times survive native sorter")
assert(voice_count_a=2 && voice_count_b=1 && voice_count_c=1, "A/B/C masks counted")
ensemble_score_snapshot_refresh()
assert(ensemble_score_events.Length()=4 && ensemble_score_events[1].voiceMask=1, "F4 score-follow snapshot retains imported MIDI events and voice identity")
assert(preview_events(Notes).Length()=4, "all native preview events applied")
assert(genshin_play_array[1].voiceMask=1 && genshin_play_array[2].voiceMask=2 && genshin_play_array[3].voiceMask=4, "event voice masks preserved")
assert(Abs(preview_events(Notes)[2].start-500.25)<=0.5, "native preview rounds MIDI timing only to millisecond resolution")

yihuan_play_time_scale := 2, yihuan_play_speed_percent := 50
midi_direct_apply_events()
firstApplied := genshin_play_array[2].delay, firstPreview := preview_events(Notes)[2].start
firstTotal := playback_total_ms
assert(Abs(firstApplied-1001)<=1 && Abs(firstPreview-1000.5)<=0.5, "50 percent speed scales once")
assert(Abs(live_current_beat_ms(3100)-2000)<0.01, "tempo transition follows scaled playback time")
midi_direct_apply_events()

; Sub-millisecond originals must survive the native device's millisecond grid.
shortText := StrReplace(good, "NOTE`t0.000`t1000.500", "NOTE`t0.000`t0.125")
file := FileOpen("short.events","w","UTF-8"), file.Write(shortText), file.Close()
assert(midi_direct_read_events("short.events"), "sub-millisecond MIDI interval is valid")
shortSink := new NativeDeviceSink()
Notes := new NotePlayer(shortSink)
midi_direct_apply_events()
assert(Notes.Timeline.HasKey(0) && Notes.Timeline.HasKey(1), "sub-millisecond interval becomes a nonzero native MIDI interval")
Notes.Start(0)
Sleep, 60
assert(!Notes.ActiveNotes.HasKey(60) && shortSink.Count("off",60)=1, "sub-millisecond note releases instead of sticking after equal-tick sort: active=" Notes.ActiveNotes.HasKey(60) " off=" shortSink.Count("off",60))
Notes.Stop()
Notes := new MidiTestSink()
assert(midi_direct_read_events("valid.events"), "restore main native fixture")
midi_direct_apply_events()
assert(genshin_play_array[2].delay=firstApplied && preview_events(Notes)[2].start=firstPreview && playback_total_ms=firstTotal, "repeated apply does not compound speed")
assert(midi_direct_notes[2].start=500.25 && midi_direct_tempos[2].delay=1500, "raw native cache data remains immutable")
yihuan_play_time_scale := 1, yihuan_play_speed_percent := 100
midi_direct_apply_events()

; F9's actual dispatcher must reject preparing imports and start ready imports.
test_phase("F9 and function keys")
midi_direct_status := "preparing"
Gosub, func_hotkey_play
assert(!isBtn1Playing, "F9 rejects MIDI before ready")
midi_direct_status := "ready"
isBtn2Paused := 1
Gosub, func_hotkey_play
assert(isBtn1Playing && !isBtn1Paused && genshin_pressed_p=1, "F9 starts ready MIDI at beginning")
assert(!isBtn2Paused && !isBtn2Playing, "F9 clears paused Listen state")
assert(sink.Length()=0, "F9 preparation sends no keys before scheduling")
lyrio_active_hwnd := WinExist("A")
live_playhead_ms := 0, live_last_tick_ms := genshin_now_ms()+100000
Gosub, genshin_main
assert(sink_count("down")=1 && genshin_pressed_p=2, "actual scheduler emits first native note through fake sink")

; F5 suppresses output without pausing the native timeline or changing F6.
score_output_mute_toggle("F5",0)
assert(score_output_muted && isBtn1Playing && !isBtn1Paused, "F5 mutes without pausing")
beforeMuted := sink_count("down")
live_playhead_ms := 600
Gosub, genshin_main
assert(sink_count("down")=beforeMuted && genshin_pressed_p=3, "muted scheduler advances index without note output")
assert(score_output_suppressed_until_ms>1500, "muted note end tracked")
score_output_mute_toggle("F5",0)
assert(!score_output_muted && genshin_pressed_p=3, "F5 unmute does not replay skipped notes")

voice_active_mode := "full", voice_target_mode := "melody"
voice_toggle("F6")
assert(voice_pending_mode="melody", "F6 during playback queues next-onset change")
live_playhead_ms := 1300
Gosub, genshin_main
assert(voice_active_mode="melody" && voice_pending_mode="", "native scheduler commits F6")
assert(!voice_event_allowed({voiceMask:4}) && voice_event_allowed({voiceMask:1}), "F6 filters bass and retains melody")
voice_toggle("F6")
voice_commit_pending()
assert(voice_active_mode="full", "F6 toggles back to all voices")

; F7 freeze/restart, with a held note, then a seek while paused.
genshin_pressed_array := [{delay:1200,time:1600,note:"z",pitch:48,voiceMask:4}]
live_playhead_ms := 1500, live_last_tick_ms := genshin_now_ms()+100000
playback_toggle_pause()
assert(isBtn1Paused && !isBtn1Playing && genshin_pause_offset=1500, "F7 pauses actual native player")
assert(genshin_pressed_array.Length()=0 && genshin_resume_array.Length()=1, "F7 releases keys and remembers held notes")
playback_apply_seek(2500)
assert(genshin_pressed_p=5 && genshin_resume_array.Length()=1 && genshin_resume_array[1].pitch=60, "paused forward seek rebuilds index and held notes")
playback_apply_seek(700)
assert(genshin_pressed_p=3 && genshin_resume_array.Length()=2, "paused backward seek rebuilds index and overlapping held notes")
playback_toggle_pause()
assert(isBtn1Playing && !isBtn1Paused && live_playhead_ms=700, "second F7 resumes chosen position")

; F11/F12 use the same native flags and queues for imported MIDI.
voice_active_mode := "melody", voice_pending_mode := ""
struggle_toggle("F11")
assert(struggle_enabled, "F11 enables with an active voice filter")
struggle_toggle("F11")
voice_active_mode := "full"
struggle_toggle("F11")
assert(struggle_enabled, "F11 enables human play on MIDI")
assert(voice_toggle("F6") && (voice_pending_mode!="" || voice_active_mode!="full"), "F6 selects voices while human play remains enabled")
human_play_pending_array := [{delay:2000,humanOriginal:1}, {delay:2100,humanOriginal:0}]
struggle_toggle("F11")
assert(!struggle_enabled && human_play_pending_array.Length()=1, "F11 off removes generated fills and preserves originals")
chord_humanize_toggle("F12")
assert(chord_humanize_enabled, "F12 enables chord shaping")
chord_humanize_toggle("F12")
assert(!chord_humanize_enabled, "F12 disables chord shaping")

score_output_set_muted(1,0,0)
playback_stop_all()
assert(!isBtn1Playing && !isBtn1Paused && !isBtn2Playing && !isBtn2Paused, "F8 stops all player modes")
assert(playback_seek_ms=0 && playback_pending_seek_ms=0 && genshin_resume_array.Length()=0, "F8 resets position and held-note resume state")
assert(score_output_muted, "F8 preserves user's F5 preference")
assert(chord_humanize_pending_array.Length()=0 && human_play_pending_array.Length()=0, "F8 clears all generated pending events")
assert(score_output_suppressed_until_ms=0, "F8 clears per-play muted end guard")

; Independent owners preserve overlapping notes, including modifier aliases.
test_phase("key ownership")
score_output_muted := 0, voice_active_mode := "full", sink := []
firstOwnerInput := {delay:0,time:1200,note:"a",pitch:60,voiceMask:1}
secondOwnerInput := {delay:400,time:1200,note:"a",pitch:60,voiceMask:2}
note_play(firstOwnerInput), note_play(secondOwnerInput)
assert(genshin_pressed_array.Length()=2 && genshin_pressed_array[1].holdOwner!=genshin_pressed_array[2].holdOwner, "overlapping same-key notes own independent intervals")
assert(!firstOwnerInput.HasKey("holdOwner") && !secondOwnerInput.HasKey("holdOwner"), "holding never mutates original event cache")
assert(sink_count("down")=2 && sink_count("up")=1, "later overlap attack rearticulates once")
note_release({delay:900,time:300,note:"a",pitch:60,voiceMask:4})
assert(genshin_pressed_array.Length()=2 && sink_count("up")=1, "pre-attack release does not release an unrelated owner")
ownerOne := genshin_pressed_array[1], ownerTwo := genshin_pressed_array[2]
note_release(ownerOne)
assert(genshin_pressed_array.Length()=1 && sink_count("up")=1, "first owner ending leaves shared key held")
note_release(ownerTwo)
assert(genshin_pressed_array.Length()=0 && sink_count("up")=2, "last owner ending releases shared key")
sink := []
note_play({delay:0,time:500,note:"z",pitch:48,voiceMask:1})
note_play({delay:0,time:700,note:"z",pitch:48,voiceMask:2})
assert(sink_count("down")=1 && genshin_pressed_array.Length()=2, "same-onset duplicate voices share one physical attack")
ownerOne := genshin_pressed_array[1], ownerTwo := genshin_pressed_array[2]
note_release(ownerOne), note_release(ownerTwo)
assert(sink_count("up")=1, "duplicate voices release after final owner")
sink := []
note_play({delay:0,time:1000,note:"z",pitch:48,voiceMask:1})
note_play({delay:200,time:1000,note:"Shift+z",pitch:49,voiceMask:2})
ownerOne := genshin_pressed_array[1], ownerTwo := genshin_pressed_array[2]
note_release(ownerOne)
assert(sink_count("up")=1 && genshin_pressed_array.Length()=1, "modifier aliases share physical-key ownership")
note_release(ownerTwo)
assert(sink_count("up")=2, "final modifier alias releases key")
sink := []
note_play({delay:0,time:1000,note:"a",pitch:60,voiceMask:1})
note_play({delay:400,time:25,note:"a",pitch:60,voiceMask:2})
shortOwner := genshin_pressed_array[2]
note_release(shortOwner)
assert(genshin_pressed_array.Length()=1 && sink_count("up")=1, "short overlapping tap does not cancel older long hold")
genshin_release_all_notes()
sink := []
note_play({delay:0,time:300,note:"a",pitch:60,voiceMask:1})
note_play({delay:0,time:300,note:"d",pitch:64,voiceMask:2})
isBtn1Playing := 1, genshin_pressed_p := genshin_play_array.Length()+1
live_playhead_ms := 1500, live_last_tick_ms := genshin_now_ms()+100000
Gosub, genshin_main
assert(genshin_pressed_array.Length()=0 && sink_count("up")=2, "same-tick expiry releases every owner without array skipping")
live_playhead_ms := 3300
Gosub, genshin_main
assert(isBtn1Playing, "native scheduler preserves trailing MIDI rests")
live_playhead_ms := playback_total_ms
Gosub, genshin_main
assert(!isBtn1Playing && playback_seek_ms=playback_total_ms, "native scheduler completes after full MIDI duration")
playback_stop_all()

; F7 also pauses/resumes the original local preview; no MIDI hardware is opened.
isBtn2Playing := 1, Notes.position := 321
playback_toggle_pause()
assert(isBtn2Paused && !isBtn2Playing && playback_seek_ms=321, "F7 pauses MIDI Listen")
playback_toggle_pause()
assert(isBtn2Playing && !isBtn2Paused && Notes.position=321, "F7 resumes MIDI Listen at saved position")
playback_stop_all()
assert(!isBtn2Playing && !isBtn2Paused && playback_seek_ms=0, "F8 stops paused or active local preview")

; Actual Music.ahk with a constructor-injected output sink, never MIDI hardware.
test_phase("native MIDI timer")
midiSink := new NativeDeviceSink()
nativePlayer := new NotePlayer(midiSink)
nativePlayer.Offset := 0, nativePlayer.Note(60,1000,90)
nativePlayer.Offset := 500, nativePlayer.Note(60,1000,80)
nativePlayer.Offset := 1500
nativePlayer.BuildSequence(), nativePlayer.ApplyStateAt(750)
assert(nativePlayer.ActiveNotes[60].count=2 && midiSink.Count("on",60)=1, "native MIDI seek reconstructs both overlapping owners: count=" nativePlayer.ActiveNotes[60].count " on=" midiSink.Count("on",60) " sequence=" nativePlayer.Sequence.Length())
nativePlayer.CurrentActionOffset := 1000
nativePlayer.ApplyAction({Type:"NoteOff",Index:60,Velocity:60})
assert(nativePlayer.ActiveNotes[60].count=1 && midiSink.Count("off",60)=0, "native MIDI first note-off preserves later owner")
nativePlayer.CurrentActionOffset := 1500
nativePlayer.ApplyAction({Type:"NoteOff",Index:60,Velocity:60})
assert(!nativePlayer.ActiveNotes.HasKey(60) && midiSink.Count("off",60)=1, "native MIDI final note-off releases pitch")
nativePlayer.Reset(), midiSink.Clear()
nativePlayer.Offset := 100, nativePlayer.Note(60,100,70)
nativePlayer.Offset := 0, nativePlayer.Note(60,100,90)
nativePlayer.Offset := 200
nativePlayer.BuildSequence()
boundaryIndex := 0
for index, timestamp in nativePlayer.SequenceOffsets
	if(timestamp=100)
		boundaryIndex := index
assert(nativePlayer.Sequence[boundaryIndex][2].Type="NoteOff" && nativePlayer.Sequence[boundaryIndex][3].Type="NoteOn", "equal-tick native MIDI releases precede new attacks")
nativePlayer.ApplyStateAt(100)
assert(nativePlayer.ActiveNotes[60].count=1 && nativePlayer.ActiveNotes[60].velocity=70, "seek at attack boundary keeps the new note")
nativePlayer.Stop(), nativePlayer.Stop()
assert(!nativePlayer.ActiveNotes.Count(), "native MIDI stop is idempotent and releases reconstructed owners")
nativePlayer.Reset(), midiSink.Clear()
nativePlayer.Offset := 0, nativePlayer.Note(60,14000.625,90)
nativePlayer.Offset := 14000.625
nativePlayer.BuildSequence()
monotonic := 1, previousOffset := -1
for index, timestamp in nativePlayer.SequenceOffsets
{
	if(timestamp<previousOffset || nativePlayer.Sequence[index][1]<0)
		monotonic := 0
	previousOffset := timestamp
}
assert(monotonic && nativePlayer.Duration=14001 && previousOffset=14001, "fractional terminal duration cannot sort behind its rounded note-off")
nativePlayer.BuildSequence()
assert(nativePlayer.Duration=14001 && nativePlayer.SequenceOffsets.Length()=2, "rebuilding fractional duration introduces no stale string key")
nativePlayer.Reset(), midiSink.Clear()
nativePlayer.Offset := 0, nativePlayer.Note(60,40,90)
nativePlayer.Offset := 20, nativePlayer.Note(60,60,80)
nativePlayer.Offset := 40, nativePlayer.Note(64,20,70)
nativePlayer.Offset := 80
nativePlayer.Start(0)
Sleep, 180
assert(!nativePlayer.Playing && !nativePlayer.ActiveNotes.Count() && !nativePlayer.hTimer, "actual native MIDI timer completes with all owners released")
assert(midiSink.Count("on",60)=2 && midiSink.Count("off",60)=2 && midiSink.Count("off",64)=1, "actual callback protects overlap and rearticulates repeated pitch: on60=" midiSink.Count("on",60) " off60=" midiSink.Count("off",60) " off64=" midiSink.Count("off",64))
nativePlayer.Stop()
nativePlayer.Reset(), midiSink.Clear()
nativePlayer.Offset := 0, nativePlayer.Note(60,100,90)
nativePlayer.Offset := 10, nativePlayer.Note(64,100,80)
nativePlayer.Offset := 110
nativePlayer.Start(0)
nativePlayer.Stop()
stopEventCount := midiSink.events.Length()
Sleep, 80
assert(midiSink.events.Length()=stopEventCount && !nativePlayer.Playing && !nativePlayer.hTimer, "stopped native MIDI callback cannot emit later queued notes")
nativePlayer := ""

; Completed stale worker results must never replace the selected MIDI or leak handles.
test_phase("stale worker and cancellation")
FileAppend, % "[prepare]`nstatus=ready`n", stale.status, UTF-16
handle := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", DllCall("GetCurrentProcessId"), "Ptr")
midi_direct_generation := 8
midi_direct_job := {generation:7, source:"old.mid", game:"sky", recipe:"sky_melodylock"
	, handle:handle, pid:0, output:"valid.events", status:"stale.status", cancel:"stale.cancel", export:""}
; Current process stays live: a changed generation must be noticed before waiting for it.
midi_direct_poll()
assert(!IsObject(midi_direct_job), "stale generation discarded even if worker is still live")
assert(!DllCall("GetHandleInformation", "Ptr", handle, "UIntP", flags), "stale process observation handle closed")
if(IsObject(midi_direct_job))
{
	; Do not let cleanup terminate this test process when exposing an unfixed stale-job bug.
	DllCall("CloseHandle", "Ptr", handle)
	midi_direct_job := ""
}

; Actual CreateProcess and cancellation: terminate one owned worker, preserve the other.
workerCommand := midi_q(test_python) " -c " midi_q("import time; time.sleep(8)")
workerOne := midi_worker_launch(workerCommand, A_ScriptDir)
workerTwo := midi_worker_launch(workerCommand, A_ScriptDir)
assert(IsObject(workerOne) && IsObject(workerTwo), "CreateProcess launches independent hidden test workers")
if(IsObject(workerOne) && IsObject(workerTwo))
{
	selfHandle := DllCall("GetCurrentProcess", "Ptr")
	DllCall("DuplicateHandle", "Ptr", selfHandle, "Ptr", workerOne.handle, "Ptr", selfHandle, "PtrP", observer, "UInt", 0, "Int", 0, "UInt", 2)
	priorGeneration := midi_direct_generation
	midi_direct_job := {generation:priorGeneration, source:current_score_path, game:current_game, recipe:midi_direct_current_recipe
		, handle:workerOne.handle, pid:workerOne.pid, output:"owned.events", status:"owned.status", cancel:"owned.cancel", export:""}
	midi_direct_cancel()
	assert(!IsObject(midi_direct_job) && midi_direct_generation=priorGeneration+1 && midi_direct_status="cancelled", "cancel invalidates generation and clears only current job")
	assert(DllCall("WaitForSingleObject", "Ptr", observer, "UInt", 2000)=0, "cancel terminates exact owned worker")
	DllCall("GetExitCodeProcess", "Ptr", workerTwo.handle, "UIntP", secondExit)
	assert(secondExit=259, "cancellation leaves unrelated live worker untouched")
	DllCall("CloseHandle", "Ptr", observer)
	midi_worker_close(workerTwo,1)
}
else
{
	midi_worker_close(workerOne,1), midi_worker_close(workerTwo,1)
}

; Cancel/reselect while an old worker's final status is being parsed.
test_phase("poll cancellation interleave")
oldWorker := midi_worker_launch(midi_q(test_python) " -c " midi_q("pass"), A_ScriptDir)
newWorker := midi_worker_launch(workerCommand, A_ScriptDir)
if(IsObject(oldWorker) && IsObject(newWorker))
{
	DllCall("WaitForSingleObject","Ptr",oldWorker.handle,"UInt",2000)
	file := FileOpen("race.status","w","UTF-16")
	file.Write("[prepare]`nstatus=ready`nrecipe=" midi_direct_current_recipe "`noutput=race.events`n")
	Loop, 150000
		file.Write("ignored=1`n")
	file.Close()
	midi_direct_job := {generation:midi_direct_generation,source:current_score_path,game:current_game,recipe:midi_direct_current_recipe
		,handle:oldWorker.handle,pid:oldWorker.pid,status:"race.status",output:"race.events",cancel:"race.cancel",export:"",cache:"race.cache"}
	raceNewJob := {generation:midi_direct_generation+1,source:current_score_path,game:current_game,recipe:midi_direct_current_recipe
		,handle:newWorker.handle,pid:newWorker.pid,status:"new-race.status",output:"new-race.events",cancel:"new-race.cancel",export:"",cache:"new-race.cache"}
	raceSwapped := 0
	raceTimer := Func("test_poll_job_swap")
	Thread, NoTimers, false
	SetTimer, %raceTimer%, -15
	midi_direct_poll()
	Thread, NoTimers
	SetTimer, %raceTimer%, Off
	assert(raceSwapped && midi_direct_job=raceNewJob && midi_direct_job.handle=newWorker.handle && midi_direct_status="preparing", "old poll cannot clear or notify over a newer job after cancellation")
	DllCall("GetExitCodeProcess","Ptr",newWorker.handle,"UIntP",newExit)
	assert(newExit=259, "new worker remains alive after old result discarded")
	midi_worker_close(raceNewJob,1)
	midi_direct_job := ""
}
else
{
	assert(0,"poll race fixture workers launch")
	midi_worker_close(oldWorker,1), midi_worker_close(newWorker,1)
}

if(test_engine!="")
{
	test_phase("packaged recipe artifacts")
	FileRead, caseText, %test_cases%
	caseTotal := 0
	Loop, Parse, caseText, `n, `r
	{
		if(A_LoopField="")
			continue
		parts := StrSplit(A_LoopField,"`t")
		midi_direct_source_hash := parts[2], midi_direct_current_recipe := parts[3], current_game := parts[4]
		accepted := midi_direct_read_events(parts[1])
		assert(accepted, "packaged protocol: " current_game "/" midi_direct_current_recipe)
		if(accepted)
		{
			assert(midi_direct_notes.Length()=parts[5], "packaged note count retained: " midi_direct_current_recipe)
			if(current_game!="other")
			{
				midi_direct_apply_events()
				assert(genshin_play_array.Length()+genshin_play_report.merged=parts[5], "packaged mapped events retained: " midi_direct_current_recipe)
				assert(preview_events(Notes).Length()=parts[5], "packaged native preview count retained: " midi_direct_current_recipe)
			}
		}
		caseTotal += 1
	}
	assert(caseTotal>=34, "all registered recipes and three original game variants covered: " caseTotal)

	; Full production launch -> status -> parse -> cache -> application lifecycle.
	test_phase("packaged process lifecycle")
	current_game := "genshin", midi_direct_current_recipe := "original", current_score_path := test_source
	midi_direct_source_hash := midi_direct_hash(current_score_path)
	midi_direct_cache_dir := A_ScriptDir "\midi-cache"
	FileCreateDir, %midi_direct_cache_dir%
	assert(midi_direct_start(), "native bridge launches actual packaged engine")
	firstCache := midi_direct_job.cache, firstOutput := midi_direct_job.output
	wait_native_job()
	assert(midi_direct_status="ready" && FileExist(firstCache) && !FileExist(firstOutput), "completed worker validates and promotes cache, cleans private output")
	assert(preview_events(Notes).Length()>0 && genshin_play_array.Length()>0, "packaged worker events installed in both playback modes")
	assert(midi_direct_start() && !IsObject(midi_direct_job) && midi_direct_status="ready", "same source/game/recipe reuses validated cache without worker")
	midi_direct_current_recipe := "basic"
	test_phase("recipe switch lifecycle")
	assert(midi_direct_start() && IsObject(midi_direct_job) && midi_direct_job.cache!=firstCache, "recipe switch uses separate native cache")
	wait_native_job()
	assert(midi_direct_status="ready", "switched recipe completes")
	current_game := "sky", midi_direct_current_recipe := "sky_melodylock"
	test_phase("game switch lifecycle")
	assert(midi_direct_start() && IsObject(midi_direct_job) && midi_direct_job.cache!=firstCache, "game switch uses separate native cache")
	wait_native_job()
	assert(midi_direct_status="ready", "switched game completes and validates")
	current_game := "genshin", midi_direct_current_recipe := "original"
	test_phase("corrupt cache lifecycle")
	file := FileOpen(firstCache,"w","UTF-8"), file.Write("LYRIO_EVENTS`t1`n"), file.Close()
	assert(midi_direct_start() && IsObject(midi_direct_job), "corrupt cached artifact triggers preparation")
	wait_native_job()
	assert(midi_direct_status="ready" && midi_direct_read_events(firstCache), "corrupt cache rebuilt from actual MIDI")
	assert(midi_direct_start(1) && IsObject(midi_direct_job), "forced reprepare starts private worker")
	cancelOutput := midi_direct_job.output
	midi_direct_cancel()
	assert(!IsObject(midi_direct_job) && midi_direct_status="cancelled" && FileExist(firstCache) && !FileExist(cancelOutput), "cancel private job preserves prior validated cache")
	midi_direct_set_default_recipe("basic")
	assert(midi_direct_default_recipe("genshin")="basic" && midi_direct_default_recipe("sky")="sky_melodylock", "per-game default recipe setting remains independent")

	; A source edit after process completion must not install an old rendering.
	test_phase("source mutation lifecycle")
	mutableSource := A_ScriptDir "\mutable.mid"
	FileCopy, %test_source%, %mutableSource%, 1
	current_score_path := mutableSource, midi_direct_source_hash := midi_direct_hash(mutableSource)
	midi_direct_current_recipe := "original"
	assert(midi_direct_start(1) && IsObject(midi_direct_job), "source mutation test starts owned worker")
	DllCall("WaitForSingleObject","Ptr",midi_direct_job.handle,"UInt",15000)
	priorTimeline := Notes.Timeline
	file := FileOpen(mutableSource,"a"), file.WriteUChar(0), file.Close()
	midi_direct_poll()
	assert(!IsObject(midi_direct_job) && midi_direct_status="failed" && Notes.Timeline=priorTimeline, "changed source bytes reject completed worker before commit")
}

for _, failure in failures
	FileAppend, % "FAIL: " failure "`n", *
FileAppend, % (failures.Length() ? "FAIL" : "PASS") ": native MIDI bridge " assertions " assertions, " failures.Length() " failures`n", *
ExitApp, % failures.Length() ? 1 : 0

assert(value, label)
{
	global failures, assertions
	assertions += 1
	if(!value)
		failures.Push(label)
}
test_phase(label)
{
	FileAppend, % "PHASE: " label "`n", *
	FileAppend, % label "`n", % A_ScriptDir "\progress.log", UTF-8
}
test_poll_job_swap()
{
	global midi_direct_job, midi_direct_generation, raceNewJob, raceSwapped
	midi_direct_cancel()
	raceNewJob.generation := midi_direct_generation
	midi_direct_job := raceNewJob
	midi_direct_notify("preparing", "isolated replacement job")
	raceSwapped := 1
}
test_unhandled_error(problem)
{
	FileAppend, % "ERROR: " problem.Message " | " problem.What " | " problem.Extra " | " problem.File ":" problem.Line "`n", *
	ExitApp, 2
}
wait_native_job()
{
	global midi_direct_job
	deadline := A_TickCount+15000
	while(IsObject(midi_direct_job) && A_TickCount<deadline)
	{
		Sleep, 25
		midi_direct_poll()
	}
	assert(!IsObject(midi_direct_job), "native worker reaches terminal state")
	if(IsObject(midi_direct_job))
		midi_direct_cancel()
}
assert_rejected(text, label)
{
	global midi_direct_notes
	before := midi_direct_notes
	file := FileOpen("bad.events", "w", "UTF-8")
	file.Write(text), file.Close()
	result := midi_direct_read_events("bad.events")
	assert(!result, label)
	assert(result || midi_direct_notes=before, "failed parse preserves prior notes: " label)
}
sink_count(action)
{
	global sink
	count := 0
	for _, event in sink
		if(event.action=action)
			count += 1
	return count
}
preview_events(player)
{
	events := []
	for timestamp, actions in player.Timeline
		for _, action in actions
			if(action.Type="NoteOn")
				events.Push({start:timestamp,pitch:action.Index,velocity:action.Velocity})
	return events
}
class MidiTestSink
{
	__New() {
		this.Reset()
	}
	Reset() {
		this.events := [], this.Timeline := [], this.Offset := 0, this.position := 0
	}
	Instrument(number) {
		this.instrument := number
	}
	Note(pitch,duration,velocity) {
		this.events.Push({start:Round(this.Offset),end:Round(this.Offset+duration),pitch:pitch,velocity:velocity})
		start := Round(this.Offset), end := Round(this.Offset+duration)
		if(!this.Timeline.HasKey(start))
			this.Timeline[start] := []
		if(!this.Timeline.HasKey(end))
			this.Timeline[end] := []
		this.Timeline[start].Push({Type:"NoteOn",Index:pitch,Velocity:velocity})
		this.Timeline[end].Push({Type:"NoteOff",Index:pitch,Velocity:60})
	}
	Stop() {
		this.Playing := 0
	}
	Start(position:=0) {
		this.position := position, this.Playing := 1
	}
	GetPosition() {
		return this.position
	}
}
class NativeDeviceSink
{
	__New() {
		this.events := [], this.Sound := 0
	}
	SetVolume(value) {
	}
	NoteOn(pitch,velocity) {
		this.events.Push({type:"on",pitch:pitch,velocity:velocity})
	}
	NoteOff(pitch,velocity) {
		this.events.Push({type:"off",pitch:pitch,velocity:velocity})
	}
	Count(type,pitch) {
		count := 0
		for _, event in this.events
			if(event.type=type && event.pitch=pitch)
				count += 1
		return count
	}
	Clear() {
		this.events := []
	}
}
game_note_send(note, action) {
	global sink
	sink.Push({note:note,action:action})
}
game_note_send_fast(note, action) {
	game_note_send(note,action)
}
test_WinActive(spec:="") {
	return 1
}
test_WinExist(spec:="") {
	return 1
}
genshin_window_exist() {
	return 0
}
genshin_window_active(hwnd) {
	throw Exception("Test must not activate a window")
}
game_profile_window_exist() {
	return 0
}
game_profile_not_running_message() {
	return "Test has no game"
}
statubar_txt(text) {
	global statuses
	statuses.Push(text)
}
analyseNotes(value,preparedCounts:="") {
}
playback_update_labels(position:="",force:=0) {
	global playback_seek_ms
	if(position!="")
		playback_seek_ms := position
}
playback_start_progress(mode:="") {
}
playback_stop_progress() {
}
btn1update() {
}
btn2update() {
}
score_output_mute_update_button() {
}
voice_switch_update_button() {
}
voice_target_update_control() {
}
struggle_update_button() {
}
chord_humanize_update_button() {
}
ensemble_score_follow_reset(now) {
}
game_hud_set_song(name) {
}
live_control_status(kind, announce:=1) {
}
midi_q(value) {
	return Chr(34) value Chr(34)
}

resolve:
score_resolve_ok := midi_direct_apply_events()
Return
live_phase_hold_tick:
midi_playing_check:
playback_progress_tick:
Return

__ACTUAL_FUNCTIONS__
__ACTUAL_LABELS__
#Include __BRIDGE__
#Include __MUSIC__
