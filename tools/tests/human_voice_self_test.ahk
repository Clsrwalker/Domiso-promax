#Requires AutoHotkey v1.1.34
#NoEnv
#NoTrayIcon
#SingleInstance Off
SetBatchLines, -1
SetWorkingDir, %A_ScriptDir%
FileEncoding, UTF-8
OnError(Func("test_unhandled_error"))
Thread, NoTimers
failures := [], assertions := 0, sink := [], statuses := [], physicalHeld := {}
test_virtual_clock_enabled := 0, test_virtual_now_ms := 1000000, test_observe_output := 0, test_current_output_event := ""
Notes := new SilentNotes()
current_game := "genshin", current_score_path := "fixture.txt", sheet_mode := "txt"
genshin_play_array := [], genshin_pressed_array := [], genshin_resume_array := []
genshin_pressed_p := 1, chord_humanize_pending_array := [], human_play_pending_array := []
voice_active_mode := "full", voice_pending_mode := "", voice_target_mode := "melody"
struggle_enabled := 0, chord_humanize_enabled := 0, ensemble_active := 0
chord_humanize_min_hold_ms := 30, chord_humanize_min_gap_ms := 14, chord_humanize_max_gap_ms := 22
chord_humanize_min_spread_ms := 32, chord_humanize_max_spread_ms := 55
isBtn1Playing := 0, isBtn1Paused := 0, isBtn2Playing := 0, isBtn2Paused := 0
score_output_muted := 0, score_output_suppressed_until_ms := 0
yihuan_play_time_scale := 1, yihuan_play_speed_percent := 100, instrument_select := 1
yihuan_play_hold_min_ms := 150, yihuan_play_same_key_gap_ms := 30
yihuan_play_key_delay_ms := -1, yihuan_play_press_ms := -1
playback_total_ms := 0, playback_seek_ms := 0, playback_pending_seek_ms := 0
global_mode := 1, gui_id := -1, gDebug := 0, nonAdmin := 0, midi_device := 1
lyrio_active_hwnd := 1, live_speed_smoothing_ms := 120
live_phase_smoothing_ms := 60, live_phase_kp := 0.45, live_phase_max_rate := 0.05
live_phase_held_max_rate := 0.1, live_phase_deadband_ms := 1.5
human_play_test_force := 0, human_play_forced_action := ""
DllCall("QueryPerformanceFrequency", "Int64P", freq)
live_speed_reset(), live_phase_reset()
Random,, 902731

test_phase("TXT and MIDI import boundaries, bidirectional F6 plus F11")
for _, format in ["txt", "midi"]
{
    test_fixture(format)
    struggle_enabled := 0
    assert(genshin_play_array.Length()=36, format " actual event builder installs all voices")
    assert(voice_count_a=12 && voice_count_b=12 && voice_count_c=12, format " actual builder retains A/B/C counts")
    voice_toggle("F6")
    assert(voice_active_mode="melody", format " F6 selects A while idle")
    struggle_toggle("F11")
    assert(struggle_enabled && voice_active_mode="melody", format " F11 enables after F6 without replacing voice")
    struggle_toggle("F11"), voice_toggle("F6")
    struggle_toggle("F11")
    assert(voice_toggle("F6") && struggle_enabled && voice_active_mode="melody", format " F6 enables after F11")
    test_stop()
}

test_phase("filtered metrics and original scheduling")
for _, format in ["txt", "midi"]
{
    for _, mode in ["melody", "harmony", "bass", "accompaniment"]
    {
        test_fixture(format, mode)
        metrics := struggle_group_metrics(1,3,500)
        expectedCount := mode="accompaniment" ? 2 : 1
        assert(metrics.group.Length()=expectedCount, format "/" mode " difficulty uses only selected voice notes")
        test_assert_allowed(metrics.group, format "/" mode " metrics")
        assert(human_play_schedule_group(1,3,30,"timing"), format "/" mode " schedules selected originals")
        assert(human_play_pending_array.Length()=expectedCount, format "/" mode " no hidden-voice originals queued")
        test_assert_allowed(human_play_pending_array, format "/" mode " timing queue")
        human_play_play_pending(100)
        assert(sink_count("down")=expectedCount, format "/" mode " selected originals reach real note_play via fake keys")
        test_assert_allowed(genshin_pressed_array, format "/" mode " active owners")
        test_stop()
    }
}

test_phase("improvised ornaments preserve source voice")
for _, mode in ["melody", "harmony", "bass", "accompaniment"]
{
    for _, kind in ["scale", "neighbor"]
    {
        test_fixture("txt",mode)
        ; A long rest makes the real fill planner eligible without changing it.
        Loop, % genshin_play_array.Length()-3
            genshin_play_array[A_Index+3].delay += 1300
        struggle_confidence := 95, struggle_state := "confident", struggle_improv_next_ms := 0
        human_play_test_force := 1
        metrics := struggle_group_metrics(1,3,1800)
        filled := kind="scale" ? human_play_schedule_scale_fill(1,3,1800,metrics)
            : human_play_schedule_neighbor_fill(1,3,1800,metrics)
        assert(filled && human_play_pending_array.Length()>0, mode "/" kind " real ornament planner schedules notes")
        test_assert_allowed(human_play_pending_array, mode "/" kind " ornament source ownership")
        for _, event in human_play_pending_array
            assert(event.voiceMask!=8 && !event.humanOriginal, mode "/" kind " generated ornament is attributed, not unknown voice")
        human_play_play_pending(1800)
        assert(sink_count("down")>0, mode "/" kind " ornaments actually reach output when voice filtered")
        test_stop(), human_play_test_force := 0
    }
}

test_phase("F12 coexistence and unmarked TXT fallback")
test_fixture("txt","accompaniment")
chord_humanize_toggle("F12")
assert(chord_humanize_enabled && struggle_enabled && voice_active_mode="accompaniment","F6, F11 and F12 remain enabled together")
assert(chord_humanize_schedule_group(1,3,500),"F12 schedules selected B+C chord")
assert(chord_humanize_pending_array.Length()=2,"F12 does not restore excluded melody or duplicate originals")
test_assert_allowed(chord_humanize_pending_array,"F12 source ownership")
chord_humanize_play_pending(100)
assert(sink_count("down")=2,"F12 B+C output uses exactly two physical attacks")
test_stop()
test_fixture("txt","bass")
voice_marker_present := 0
metrics := struggle_group_metrics(1,3,500)
assert(metrics.group.Length()=3,"unmarked TXT retains legacy full-score fallback with F11 enabled")
assert(human_play_schedule_group(1,3,0,"timing") && human_play_pending_array.Length()=3,"unmarked TXT remains audible through filtered human scheduling")
test_stop()

test_phase("actual strong-human error paths and voice isolation")
for _, mode in ["melody", "harmony", "bass", "accompaniment"]
{
    for _, kind in ["wrong", "repeatedKey", "octave", "anticipation", "phraseConfusion", "miss", "falseStart", "handSlip", "hesitation"]
    {
        test_fixture("midi",mode)
        metrics := struggle_group_metrics(7,3,1500)
        human_model_observe(struggle_group_metrics(1,3,500))
        human_model_record_result(struggle_group_metrics(1,3,500),"clean")
        human_model_observe(struggle_group_metrics(4,3,1000))
        human_model_record_result(struggle_group_metrics(4,3,1000),"retry")
        human_model_finish_phrase()
        human_player.metrics := metrics, human_player.context := human_model_observe(metrics)
        plan := {noticeGroups:2,repair:"correct",pauseMs:100,retrySlowdown:0.8,hand:"right",otherHandContinues:1,errorKind:kind}
        result := human_play_trigger_error(metrics,kind,plan)
        assert(result=2, mode "/" kind " actual error planner handles onset")
        test_error_semantics(kind,metrics)
        test_assert_allowed(human_play_pending_array, mode "/" kind " generated/error queue")
        human_play_play_pending(1600)
        test_assert_allowed(genshin_pressed_array, mode "/" kind " generated/error active owners")
        trace_state(mode "/" kind)
        test_stop()
    }
}

test_phase("immediate awareness and deliberate unnoticed mistakes")
for _, awareness in ["immediate","unnoticed"]
{
    test_fixture("midi","melody")
    genshin_play(0,1)
    plan := {noticeGroups:awareness="immediate" ? 0 : -1,repair:awareness="immediate" ? "correct" : "ignore"
        ,pauseMs:90,retrySlowdown:0.85,hand:"right",errorKind:"wrong"}
    human_play_forced_action := {kind:"wrong",plan:plan}
    test_tick(0)
    if(awareness="immediate")
    {
        test_tick(150)
        assert(!IsObject(human_player.pendingError),"immediate awareness repairs before the next 500ms score group")
        assert(test_trace_has("corrected") && test_kind_count("repair")=1,"immediate awareness schedules correction within mistaken onset")
    }
    else
    {
        assert(!IsObject(human_player.pendingError),"unnoticed mistake does not retain a pending correction")
        assert(test_trace_has("unnoticed") && !test_pending_kind_count("repair"),"unnoticed wrong note continues without fake correction")
    }
    trace_state(awareness)
    test_stop()
}

test_phase("stumble spans groups and replay resets onset guard")
test_fixture("txt","accompaniment")
metrics := struggle_group_metrics(1,3,500)
assert(human_play_start_stumble(metrics),"existing uneven stumble is still reachable")
steps := struggle_stumble_offsets.Length(), distinctOffsets := {}, scheduledGroups := 0
struggle_next_event_ms := 100000, struggle_mild_next_ms := 100000, struggle_improv_next_ms := 100000
Loop, %steps%
{
    index := (A_Index-1)*3+1
    metrics := struggle_group_metrics(index,3,A_Index*500)
    beforeStumbles := test_pending_kind_count("stumble")
    assert(human_play_perform_group(index,3,A_Index*500)=2 && test_pending_kind_count("stumble")=beforeStumbles+2,"actual performer preserves stumble group " A_Index)
    scheduledGroups += 1
}
for _,event in human_play_pending_array
{
    test_assert_allowed([event],"stumble voice ownership")
    distinctOffsets[Mod(event.delay,500)] := 1
}
assert(scheduledGroups>=4 && distinctOffsets.Count()>=3,"stumble causes uneven timing over several consecutive groups")
assert(!struggle_stumble_offsets.Length() && !struggle_stumble_step,"multi-group stumble finishes recovery")
genshin_pressed_p := 31, struggle_last_scheduled_onset := 5000
assert(struggle_begin_replay(5000,500,3000),"explicit replay returns to a nearby played group")
human_play_schedule_group(19,3,0,"replayOriginal")
assert(human_play_pending_array.Length()>0 && human_play_pending_array[1].delay>=3000 && human_play_pending_array[1].delay<3500,"old monotonic onset guard cannot delay replay notes into the failed passage")
test_stop()

test_phase("false start pauses and re-enters the full selected chord")
test_fixture("midi","accompaniment")
genshin_play(0,1)
human_play_forced_action := {kind:"falseStart",plan:{noticeGroups:2,repair:"correct",pauseMs:170,retrySlowdown:0.8,hand:"right",otherHandContinues:0,errorKind:"falseStart"}}
test_tick(0)
assert(sink_count("down")=1,"false start begins with one hesitant key")
test_tick(150)
assert(struggle_pause_until_ms>genshin_now_ms() && test_kind_count("phraseReentry")=2,"false start pauses and prepares both selected notes again")
test_tick(450)
assert(sink_count("down")=3,"after false start the complete selected chord re-enters")
test_assert_allowed(genshin_pressed_array,"false-start re-entry voice ownership")
test_stop()

test_phase("delayed last note survives score end and releases")
test_fixture("midi","melody")
genshin_play(0,1)
genshin_pressed_p := genshin_play_array.Length()+1
source := human_play_lead_event(struggle_group_metrics(34,3,0))
human_play_pending_push(human_play_make_event(source,6200,1,"lateEnding",1))
test_tick(6250)
assert(sink_count("down")=1 && genshin_pressed_array.Length()=1,"late original beyond displayed duration actually plays")
test_tick(6550), test_tick(6650)
assert(!isBtn1Playing && !physicalHeld.Count() && !genshin_pressed_array.Length() && !human_play_pending_array.Length(),"last delayed note releases and playback completes beyond nominal score end")
test_stop()

test_phase("one hand stalls while the other continues and gradually recovers")
test_fixture("midi","accompaniment")
metrics := struggle_group_metrics(1,3,500)
human_player.metrics := metrics, human_player.context := human_model_observe(metrics)
plan := {noticeGroups:3,repair:"correct",pauseMs:300,retrySlowdown:0.8,hand:"left",otherHandContinues:1,errorKind:"handSlip"}
assert(human_play_trigger_error(metrics,"handSlip",plan)=2,"two-hand slip schedules original group")
leftDelay := -1, rightDelay := -1
for _,event in human_play_pending_array
    if(event.humanHand="left")
        leftDelay := event.delay
    else if(event.humanHand="right")
        rightDelay := event.delay
assert(leftDelay>rightDelay+30 && rightDelay>=0,"left hand stalls while right hand keeps its onset")
initialLag := human_player.handState.left.lag
struggle_next_event_ms := 100000, struggle_mild_next_ms := 100000, struggle_improv_next_ms := 100000
human_play_perform_group(4,3,1000)
assert(human_player.handState.left.lag<initialLag && human_player.handState.left.lag>0,"affected hand returns gradually across later groups")
assert(human_player.handState.right.lag=0,"continuing hand avoids unrelated recovery delay")
test_stop()

test_phase("actual local and phrase replay, slower retry, learned passage")
for _, repair in ["local","phrase"]
{
    test_fixture("midi","accompaniment")
    genshin_play(0,1)
    struggle_next_event_ms := 100000, struggle_mild_next_ms := 100000, struggle_improv_next_ms := 100000
    for _,position in [0,500,1000,1500,2000,2500]
        test_tick(position)
    human_play_forced_action := {kind:"wrong",plan:{noticeGroups:1,repair:repair,pauseMs:250,retrySlowdown:0.78,hand:"left",otherHandContinues:0,errorKind:"wrong"}}
    test_tick(3000)
    errorPosition := live_playhead_ms
    test_tick(3500)
    struggle_replay_max_passes := 1
    assert(struggle_replay_active && live_playhead_ms<errorPosition,repair " recovery actually rewinds score position")
    assert(human_player.retryRatio<0.9 && human_player.retryUntil>=3000,repair " replay uses slower rate through failed area")
    assert(!physicalHeld.Count(),repair " replay releases all held keys before rewind")
    assert(test_trace_has(repair="local" ? "localReplay" : "phraseReplay"),repair " replay is observable in actual player trace")
    assert(human_performance_model.scope.phrases.Length()>0,repair " commits practiced phrase memory")
    observedLearned := 0
    replayStart := live_playhead_ms
    Loop, 8
    {
        position := replayStart+(A_Index-1)*500
        test_tick(position)
        if(IsObject(human_player.context) && human_player.context.familiarity>0)
            observedLearned := 1
    }
    assert(observedLearned,repair " actual second pass recognizes learned notes")
    assert(!struggle_replay_active && human_player.retryRatio=1,repair " returns to ordinary pace after failed passage")
    trace_state(repair "/replay")
    test_stop()
}

test_phase("regression: replay targets stay near the selected performed passage")
replayOnsets := []
Loop, 70
    replayOnsets.Push((A_Index-1)*500)
; The first note of a new phrase is a valid phrase anchor. Previously equality
; fell back to the no-rest search's zero sentinel and rewound the entire song.
test_replay_fixture(replayOnsets,"accompaniment")
test_replay_fault(20000,20500,20000)
assert(struggle_replay_active && live_playhead_ms=20000,"new phrase first-note error replays that phrase rather than the entire song")
test_assert_replay_bound(20500,500,"new phrase first note")
test_stop()
for _,badAnchor in [0,500,""]
{
    test_replay_fixture(replayOnsets,"accompaniment")
    test_replay_fault(20000,20500,badAnchor)
    test_assert_replay_bound(20500,500,"continuous mid-song invalid anchor " badAnchor)
    assert(struggle_replay_active || test_trace_has("corrected"),"invalid phrase anchor produces bounded replay or audible correction")
    test_stop()
}
; With no other played onset, a delayed recognition of the opening mistake
; must repair in place, never restart the score's first group.
test_replay_fixture([0,2500,3000,3500],"accompaniment")
test_replay_fault(0,2500,0)
assert(!struggle_replay_active && live_playhead_ms=2500,"opening error with no safe earlier group corrects in place")
assert(test_trace_has("corrected") && test_kind_count("repair")=1,"opening error keeps the wrong-note and correction performance")
test_stop()
; The score has music before C enters. A rewind for F6 C must not jump into
; the intro belonging only to excluded voices.
test_replay_fixture(replayOnsets,"bass",10000)
test_replay_fault(11000,11500,0)
test_assert_replay_bound(11500,500,"late-entry selected bass")
assert(!struggle_replay_active || live_playhead_ms>=10000,"late-entry bass never replays excluded intro")
test_stop()
test_replay_fixture(replayOnsets,"bass",10000)
test_replay_fault(10000,10500,10000)
assert(!struggle_replay_active && live_playhead_ms=10500,"first late-entry selected group corrects in place instead of restarting its part")
assert(test_trace_has("corrected"),"first selected-group mistake retains audible correction")
test_stop()
; After a long silence even a genuine old phrase boundary is too distant.
restOnsets := [0,500,1000,1500,2000,10000,10500]
test_replay_fixture(restOnsets,"accompaniment")
test_replay_fault(2000,10000,1500)
assert(!struggle_replay_active && live_playhead_ms=10000,"long-rest delayed awareness does not jump to an expired phrase")
assert(test_trace_has("corrected") && test_kind_count("repair")=1,"expired phrase uses local correction and continues")
test_stop()
; Both beat count and wall-score duration constrain the rewind. A very slow
; beat must still not allow a 12-second jump through a sustained passage.
slowOnsets := []
Loop, 24
    slowOnsets.Push((A_Index-1)*1000)
test_replay_fixture(slowOnsets,"accompaniment",0,2000)
test_replay_fault(16000,17000,0)
test_assert_replay_bound(17000,2000,"slow-tempo six-second maximum")
test_stop()

test_phase("regression: late scheduler ticks bound replay from actual playhead")
for _,beatMs in [500,2000]
{
    test_replay_fixture(replayOnsets,"accompaniment",0,beatMs)
    Loop, 40
        test_tick((A_Index-1)*500)
    live_playhead_ms := 20500
    requestedTarget := 20000-Min(beatMs*6,6000)
    assert(struggle_begin_replay(20000,beatMs,requestedTarget),"late tick still permits a nearby performed replay at beat " beatMs)
    assert(live_playhead_ms>=20500-Min(beatMs*6,6000),"late tick uses actual playhead rather than older error timestamp at beat " beatMs)
    test_assert_replay_bound(20500,beatMs,"late scheduler tick " beatMs)
    test_tick(live_playhead_ms)
    test_assert_allowed(genshin_pressed_array,"late tick replay actual output")
    test_assert_allowed(human_play_pending_array,"late tick replay pending output")
    test_stop()
}

test_phase("two replay passes and recovery simplification")
test_fixture("midi","accompaniment")
genshin_play(0,1), genshin_pressed_p := 25
struggle_last_scheduled_onset := 3500
assert(struggle_begin_replay(3500,500,1500),"multi-pass fixture enters actual first replay")
struggle_replay_max_passes := 2
human_player.retryRatio := 0.8, human_player.retryUntil := 3500
human_player.lastBase := -1
struggle_next_event_ms := 100000, struggle_mild_next_ms := 100000, struggle_improv_next_ms := 100000
for _,position in [1500,2000,2500,3000,3500]
    test_tick(position)
assert(struggle_replay_active && struggle_replay_pass=2 && live_playhead_ms<3500,"first retry failure starts a second actual replay pass")
test_assert_replay_bound(3500,500,"second local retry")
for _,position in [1500,2000,2500,3000,3500,4000]
    test_tick(position)
assert(!struggle_replay_active && human_player.retryRatio=1,"second retry eventually resumes normal forward playback")
test_stop()
test_fixture("midi","accompaniment")
struggle_simplify_until_ms := 1500
struggle_next_event_ms := 100000, struggle_mild_next_ms := 100000, struggle_improv_next_ms := 100000
assert(human_play_perform_group(1,3,500)=2 && human_play_pending_array.Length()=1,"recovery briefly simplifies B+C to its selected lead")
test_assert_allowed(human_play_pending_array,"recovery simplified voice")
assert(human_play_pending_array[1].pitch=60,"simplification retains selected harmony lead rather than excluded A")
human_play_clear_pending(0)
assert(human_play_perform_group(13,3,2500)=2 && human_play_pending_array.Length()=2,"after recovery both selected voices return")
test_stop()
test_fixture("midi","melody")
metrics := struggle_group_metrics(1,3,500)
human_player.metrics := metrics, human_player.context := human_model_observe(metrics)
plan := {noticeGroups:2,repair:"correct",pauseMs:200,retrySlowdown:0.8,hand:"left",otherHandContinues:1,errorKind:"wrong"}
human_play_trigger_error(metrics,"wrong",plan)
assert(human_player.handState.right.groups>0 && human_player.handState.left.groups=0,"F6 A-only mistake recovers the actual right hand even if initial plan chose absent left hand")
test_stop()

test_phase("scheduler integration, switches, pause, seek, stop")
for _, format in ["txt", "midi"]
{
    test_fixture(format,"accompaniment")
    genshin_play(0,1)
    human_play_forced_action := {kind:"wrong",plan:{noticeGroups:2,repair:"correct",pauseMs:90,retrySlowdown:0.85,hand:"left",errorKind:"wrong"}}
    test_tick(0)
    assert(genshin_pressed_p>1, format " actual genshin_main consumes forced strong-human group")
    assert(IsObject(human_player.pendingError), format " actual scheduler retains delayed awareness")
    test_assert_allowed(genshin_pressed_array, format " actual scheduler source ownership")
    firstError := human_player.pendingError
    test_tick(500)
    assert(IsObject(human_player.pendingError), format " mistake can persist into following group")
    test_tick(1000)
    assert(!IsObject(human_player.pendingError) || human_player.pendingError!=firstError, format " delayed mistake reaches repair after later notes")
    trace_state(format "/scheduler-delayed-repair")

    ; Old held and queued voices must not survive a committed switch.
    human_play_pending_push(human_play_make_event({delay:1100,time:500,note:"q",pitch:72,voiceMask:1},1100,1,"wrong",0))
    voice_request_mode("bass","test"), voice_commit_pending()
    assert(struggle_enabled && voice_active_mode="bass", format " F6 live switch preserves F11")
    test_assert_allowed(human_play_pending_array, format " switch pending ownership")
    test_assert_allowed(genshin_pressed_array, format " switch held ownership")
    assert(!IsObject(human_player.pendingError), format " switching voice cancels old pending awareness")

    note_play({delay:1000,time:1800,note:"z",pitch:48,voiceMask:4})
    live_playhead_ms := 1200, live_last_tick_ms := genshin_now_ms()+100000
    playback_toggle_pause()
    assert(isBtn1Paused && !isBtn1Playing && !physicalHeld.Count(), format " F7 releases physical keys during human performance")
    assert(genshin_resume_array.Length()>0, format " F7 keeps original owner resume state")
    playback_toggle_pause(), test_tick(1200)
    assert(isBtn1Playing && !isBtn1Paused, format " F7 resumes filtered human performance")
    test_assert_allowed(genshin_pressed_array, format " resumed voice owners")
    playback_apply_seek(2600)
    assert(!IsObject(human_player.pendingError), format " seek discards stale error repair")
    test_tick(2600)
    test_assert_allowed(genshin_pressed_array, format " seek resumes only allowed voices")
    test_stop()
    assert(!human_play_pending_array.Length() && !chord_humanize_pending_array.Length(), format " stop clears all pending generated notes")
    assert(!IsObject(human_player.pendingError), format " stop clears pending mistake")
}

test_phase("F11 off retains originals and cancels generated actions")
test_fixture("txt","melody")
original := human_play_lead_event(struggle_group_metrics(1,3,500))
human_play_pending_push(human_play_make_event(original,90,1,"timing",1))
human_play_pending_push(human_play_make_event(original,140,0.5,"wrong",0))
struggle_toggle("F11")
assert(!struggle_enabled && human_play_pending_array.Length()=1 && human_play_pending_array[1].humanOriginal, "F11 off preserves delayed original and removes generated wrong notes")
assert(!IsObject(human_player.pendingError), "F11 off cancels delayed recognition")
human_play_play_pending(200)
assert(sink_count("down")=1,"F11 off still plays retained original exactly once")
test_stop()

test_phase("human performance model independent behavioral self-test")
modelResult := human_model_self_test()
assert(IsObject(modelResult), "model self-test returns reviewable result")
assert(modelResult.ok && !modelResult.failures.Length(), "production model behavioral self-test passes " modelResult.checks " checks")
FileAppend, % "MODEL: " modelResult.checks " assertions, " modelResult.failures.Length() " failures`n", *
for _,failure in modelResult.failures
    assert(0,"model: " failure)

test_phase("deterministic awareness, anticipation, fatigue and phrase timing")
test_fixture("txt","accompaniment")
seenAwareness := {}, seenRepairs := {}
metrics := struggle_group_metrics(1,3,500)
Loop, 400
{
    plan := human_model_error_plan(metrics,Mod(A_Index,2) ? "wrong" : "phraseConfusion")
    seenAwareness[plan.noticeGroups<0 ? "unnoticed" : plan.noticeGroups=0 ? "immediate" : "delayed"] := 1
    seenRepairs[plan.repair] := 1
}
assert(seenAwareness.Count()=3,"seeded real model reaches immediate, delayed and unnoticed mistakes")
assert(seenRepairs.HasKey("ignore") && seenRepairs.HasKey("correct") && seenRepairs.HasKey("local") && seenRepairs.HasKey("phrase"),"seeded real model reaches all four recovery choices")
human_model_set_seed(17), human_model_reset("anticipation","accompaniment",0)
ordinary := human_model_observe(metrics,0)
human_model_set_seed(17), human_model_reset("anticipation","accompaniment",0)
prepared := human_model_observe(metrics,95)
assert(prepared.anticipationMs>ordinary.anticipationMs,"upcoming difficulty creates hesitation before difficult group")
assert(prepared.tempoIntent<ordinary.tempoIntent,"anticipation changes continuous tempo intent before difficult group")
human_model_set_seed(19), human_model_reset("fatigue","accompaniment",0)
firstContext := human_model_observe(metrics,95)
lastTempo := firstContext.tempoIntent, sawTempoChange := 0, maxTempoStep := 0
Loop, 120
{
    metrics.baseDelay := A_Index*250, metrics.score := 95, metrics.restBefore := 0
    context := human_model_observe(metrics,95)
    maxTempoStep := Max(maxTempoStep,Abs(context.tempoIntent-lastTempo))
    sawTempoChange := sawTempoChange || Abs(context.tempoIntent-lastTempo)>0.00001
    lastTempo := context.tempoIntent
}
assert(context.fatigue>firstContext.fatigue+10 && context.pressure>firstContext.pressure,"sustained difficulty accumulates persistent fatigue and pressure")
assert(context.leftLoad>0 && context.rightLoad>0,"B+C performance accumulates each hand load independently")
assert(sawTempoChange && maxTempoStep<0.025,"phrase tempo varies continuously with bounded adjacent changes")
beforeRest := context
metrics.baseDelay += 4000, metrics.restBefore := 4000, metrics.score := 0
rested := human_model_observe(metrics)
assert(rested.pressure<beforeRest.pressure && rested.fatigue<beforeRest.fatigue,"rest relieves sustained pressure and fatigue")
test_stop()

test_phase("real scheduler anticipates and repairs its exact remembered mistake")
test_fixture("midi","accompaniment")
genshin_play(0,1)
struggle_next_event_ms := 100000, struggle_mild_next_ms := 100000, struggle_improv_next_ms := 100000
for _,position in [0,500,1000,1500]
    test_tick(position)
human_play_forced_action := {kind:"wrong",plan:{noticeGroups:-1,repair:"ignore",pauseMs:0,retrySlowdown:0.8,hand:"left",otherHandContinues:1,errorKind:"wrong"}}
test_tick(2000)
assert(human_performance_model.scope.hotspots.HasKey("at:2000"),"actual wrong-note execution records exact original onset")
mistakeStrength := human_performance_model.scope.hotspots["at:2000"].strength
playback_apply_seek(1500)
struggle_next_event_ms := 100000, struggle_mild_next_ms := 100000, struggle_improv_next_ms := 100000
test_tick(1500)
assert(human_player.context.approachingMistake && !human_player.context.targetedRepair
    && human_player.context.anticipationMs>0 && test_trace_has("preparingRememberedMistake"),"actual second pass hesitates before the remembered failed onset")
assert(human_performance_model.scope.hotspots["at:2000"].strength=mistakeStrength,"clean approach does not erase a neighboring mistake")
struggle_simplify_until_ms := 4000, struggle_next_event_ms := 0, struggle_improv_next_ms := 0
test_tick(2000)
assert(human_player.context.targetedRepair && test_trace_has("deliberateCorrection"),"actual second pass switches to deliberate repair at the exact failed onset")
assert(test_kind_count("deliberateCorrection")=2 && !IsObject(human_player.pendingError),"deliberate repair plays both selected originals despite simplified mode and available random error")
test_assert_allowed(human_play_pending_array,"precise repair pending voice")
test_assert_allowed(genshin_pressed_array,"precise repair held voice")
assert(human_performance_model.scope.hotspots["at:2000"].strength<mistakeStrength,"successful runtime repair weakens the remembered exact error")
test_tick(2500)
assert(!human_player.context.targetedRepair && !human_player.context.approachingMistake,"later groups return to ordinary performance after precise repair")
trace_state("exact-mistake-runtime")
test_stop()

test_phase("accelerated 500-group mixed-score scheduler stress")
for _,mode in ["melody","harmony","bass","accompaniment"]
    test_long_score(mode)

for _, failure in failures
    FileAppend, % "FAIL: " failure "`n", *
FileAppend, % (failures.Length() ? "FAIL" : "PASS") ": human voice native " assertions " assertions, " failures.Length() " failures`n", *
ExitApp, % failures.Length() ? 1 : 0

test_fixture(format:="txt",mode:="full")
{
    global
    local pitches, groupIndex, voiceIndex, pitch, letter, delay
    genshin_release_all_notes()
    sink := [], physicalHeld := {}, genshin_play_array := [], genshin_resume_array := []
    human_play_pending_array := [], chord_humanize_pending_array := []
    isBtn1Playing := 0, isBtn1Paused := 0, isBtn2Playing := 0, isBtn2Paused := 0
    score_output_muted := 0, score_output_suppressed_until_ms := 0
    genshin_pressed_p := 1, voice_active_mode := mode, voice_pending_mode := "", voice_target_mode := "melody"
    struggle_enabled := 1, chord_humanize_enabled := 0, human_play_forced_action := ""
    struggle_reset_runtime(1)
    genshin_note_map := game_profile_note_map("genshin")
    sheet_mode := format, current_score_path := "fixture." format
    beat_time_markers := [{delay:0,beatMs:500}], midi_direct_notes := []
    voice_parse_begin()
    Loop, 12
    {
        groupIndex := A_Index, delay := (groupIndex-1)*500
        pitches := [72+Mod(groupIndex-1,3)*2,60+Mod(groupIndex-1,3)*2,48+Mod(groupIndex-1,3)*2]
        for voiceIndex,pitch in pitches
        {
            letter := voiceIndex=1 ? "A" : voiceIndex=2 ? "B" : "C"
            if(format="midi")
                midi_direct_notes.Push({start:delay,end:delay+360,pitch:pitch,voice:letter,velocity:90})
            else
            {
                voice_parse_line_marker("; Voice " letter)
                genshin_delay := delay
                queue_game_note(pitch,360)
            }
        }
    }
    if(format="midi")
    {
        midi_direct_tempos := [{delay:0,beatMs:500}], midi_direct_meta := {duration_ms:6000,layout:"genshin"}
        midi_direct_generation := 1, midi_direct_current_recipe := "literal_melodylock"
        midi_direct_apply_events()
    }
    else
    {
        genshin_array_sort(genshin_play_array)
        optimize_genshin_play_array(genshin_play_array)
        voice_resolve_finalize()
    }
    playback_total_ms := 6000, playback_seek_ms := 0, playback_pending_seek_ms := 0
    human_model_set_seed(7309)
    human_model_reset(current_score_path,mode,0)
    human_play_runtime_reset()
    live_speed_reset(), live_phase_reset(), live_clock_start(0,1,0)
    sink := [], physicalHeld := {}
}
test_replay_fixture(onsets,mode:="accompaniment",bassEntry:=0,beatMs:=500)
{
    global
    local at,voiceIndex,letter,pitch,lastOnset
    static fixtureSerial := 0
    test_fixture("midi",mode)
    midi_direct_notes := []
    for _,at in onsets
        for voiceIndex,letter in ["A","B","C"]
        {
            if(letter="C" && at<bassEntry)
                continue
            pitch := voiceIndex=1 ? 72 : voiceIndex=2 ? 60 : 48
            midi_direct_notes.Push({start:at,end:at+Min(500,beatMs),pitch:pitch,voice:letter,velocity:90})
        }
    lastOnset := onsets[onsets.Length()]
    midi_direct_tempos := [{delay:0,beatMs:beatMs}]
    midi_direct_meta := {duration_ms:lastOnset+beatMs*2,layout:"genshin"}
    current_score_path := "replay-boundary-" (++fixtureSerial) ".mid"
    assert(midi_direct_apply_events(),"replay boundary fixture imports real MIDI events")
    human_model_set_seed(41837)
    genshin_play(0,1)
    struggle_next_event_ms := 1000000, struggle_mild_next_ms := 1000000, struggle_improv_next_ms := 1000000
}

test_replay_fault(errorPosition,noticedPosition,phraseStart)
{
    global
    local index,count,at
    index := 1
    while(index<=genshin_play_array.Length())
    {
        at := genshin_play_array[index].delay
        if(at>=errorPosition)
            break
        count := chord_humanize_group_count(index)
        test_tick(at)
        index += count
    }
    human_play_forced_action := {kind:"wrong",plan:{noticeGroups:1,repair:"phrase",pauseMs:250,retrySlowdown:0.78,hand:"left",otherHandContinues:0,errorKind:"wrong"}}
    test_tick(errorPosition)
    assert(IsObject(human_player.pendingError),"regression fixture actually emits wrong note before delayed awareness")
    human_player.pendingError.phraseStart := phraseStart
    test_tick(noticedPosition)
}

test_assert_replay_bound(noticedPosition,beatMs,label)
{
    global
    local target,index,event,firstDelay,firstSelected,selectedGroup
    if(!struggle_replay_active)
    {
        assert(live_playhead_ms>=noticedPosition,label " preserves forward position when no replay is possible")
        return
    }
    target := live_playhead_ms
    assert(target>=Max(0,noticedPosition-Min(beatMs*6,6000)) && target<noticedPosition,label " replay remains within six beats and six seconds")
    firstSelected := human_play_next_selected(1), firstDelay := firstSelected.delay
    assert(target>firstDelay,label " does not automatically restart the first selected score group")
    index := genshin_pressed_p
    event := genshin_play_array[index]
    assert(IsObject(event) && event.delay=target,label " targets an actual already-played onset")
    selectedGroup := human_play_selected_group(index,chord_humanize_group_count(index))
    assert(selectedGroup.Length()>0,label " target group contains selected voice notes")
    assert(index<struggle_find_event_index(noticedPosition),label " target precedes the currently recognized group")
}

test_long_score(initialMode)
{
    global
    local basePitches,position,index,offset,pitch,mask,letter,voiceIndex,noteTime,at,nextMode
    local ticks,pauses,switches,offAt,onAgain,oldPosition,maxQueue,caseDowns,caseErrors,nominalDuration
    local maxRewinds,rewinds,beforePosition,virtualStart,stats,generatedKinds,kind,invalidRewinds,maxRewindDistance
    test_fixture("midi",initialMode)
    midi_direct_notes := [], basePitches := [0,2,4,5,7,9,11,7,5,4,2,0]
    position := 0
    Loop, 500
    {
        index := A_Index, offset := basePitches[Mod(index-1,basePitches.Length())+1]
        for voiceIndex,letter in ["A","B","C"]
        {
            pitch := (voiceIndex=1 ? 72 : voiceIndex=2 ? 60 : 48)+offset
            noteTime := Mod(index,11)=0 ? 680 : Mod(index,5)=0 ? 95 : 230
            midi_direct_notes.Push({start:position,end:position+noteTime,pitch:pitch,voice:letter,velocity:90-voiceIndex*10})
            if(voiceIndex=2 && Mod(index,4)=0)
                midi_direct_notes.Push({start:position,end:position+170,pitch:60+basePitches[Mod(index+2,basePitches.Length())+1],voice:"B",velocity:60})
        }
        position += Mod(index,16)=0 ? 1000 : Mod(index,7)=0 ? 125 : 300
    }
    midi_direct_tempos := [{delay:0,beatMs:500},{delay:position/2,beatMs:400}]
    midi_direct_meta := {duration_ms:position+700,layout:"genshin"}
    current_score_path := "stress-500-" initialMode ".mid"
    assert(midi_direct_apply_events(),initialMode " stress imports real 500-group MIDI event structures")
    nominalDuration := playback_total_ms
    Random,, 713719
    human_model_set_seed(713719)
    test_virtual_clock_enabled := 1, test_virtual_now_ms := 1000000
    test_bad_downs := 0, test_observed_downs := 0, test_bad_examples := [], test_observe_output := 1
    test_stress_kinds := {}, test_stress_voice_modes := {}
    genshin_play(0,1), chord_humanize_toggle("F12")
    assert(struggle_enabled && chord_humanize_enabled,initialMode " long score starts with F11 and F12 enabled")
    pauses := 0, switches := 0, offAt := 0, onAgain := 0, ticks := 0, maxQueue := 0, rewinds := 0
    virtualStart := test_virtual_now_ms, invalidRewinds := 0, maxRewindDistance := 0
    while(isBtn1Playing && ticks<24000)
    {
        ticks += 1, beforePosition := live_playhead_ms
        test_virtual_now_ms += 80
        Gosub, genshin_main
        if(live_playhead_ms<beforePosition-100)
        {
            rewinds += 1
            maxRewindDistance := Max(maxRewindDistance,beforePosition-live_playhead_ms)
            if(live_playhead_ms<=0 || beforePosition-live_playhead_ms>6000)
                invalidRewinds += 1
        }
        maxQueue := Max(maxQueue,human_play_pending_array.Length()+chord_humanize_pending_array.Length())
        if(!pauses && live_playhead_ms>=nominalDuration*0.25 && isBtn1Playing)
        {
            playback_toggle_pause()
            oldPosition := playback_get_current_ms()
            assert(isBtn1Paused && !physicalHeld.Count(),initialMode " stress F7 pause releases every key")
            test_virtual_now_ms += 700
            assert(playback_get_current_ms()=oldPosition,initialMode " stress F7 position remains frozen while paused")
            playback_toggle_pause(), pauses := 1
        }
        if(!switches && live_playhead_ms>=nominalDuration*0.45 && isBtn1Playing)
        {
            nextMode := initialMode="melody" ? "harmony" : initialMode="harmony" ? "bass" : initialMode="bass" ? "accompaniment" : "melody"
            assert(voice_request_mode(nextMode,"stress-F6"),initialMode " stress queues live F6 voice switch")
            switches := 1
        }
        if(!offAt && live_playhead_ms>=nominalDuration*0.65 && isBtn1Playing)
        {
            struggle_toggle("stress-F11"), offAt := test_virtual_now_ms
            assert(!struggle_enabled,initialMode " stress disables F11 during real scheduling")
        }
        if(offAt && !onAgain && test_virtual_now_ms-offAt>=1600 && isBtn1Playing)
        {
            struggle_toggle("stress-F11"), onAgain := 1
            assert(struggle_enabled,initialMode " stress re-enables F11 during real scheduling")
        }
    }
    assert(!isBtn1Playing && ticks<24000,initialMode " 500-group mixed score reaches natural completion without endless replay")
    assert(pauses && switches && offAt && onAgain,initialMode " long score executes all intermediate controls")
    assert(!human_play_pending_array.Length() && !chord_humanize_pending_array.Length() && !genshin_pressed_array.Length() && !physicalHeld.Count(),initialMode " natural completion leaves no queued or held notes")
    assert(test_observed_downs>400,initialMode " stress observes hundreds of actual key down calls")
    assert(!test_bad_downs,initialMode " every actual key down belongs to the current F6 voice")
    assert(test_stress_voice_modes.HasKey(initialMode) && test_stress_voice_modes.HasKey(nextMode),initialMode " real output occurs before and after live F6 switch")
    assert(test_stress_kinds.Count()>=4,initialMode " natural long-score run exercises varied human actions")
    assert(rewinds<150 && maxQueue<100,initialMode " replay count and pending queue remain bounded")
    assert(!invalidRewinds,initialMode " every natural retry avoids song restart and stays within six seconds")
    FileAppend, % "STRESS: " initialMode " | groups=500 ticks=" ticks " down=" test_observed_downs " invalidDown=" test_bad_downs " rewinds=" rewinds " maxQueue=" maxQueue " virtualMs=" (test_virtual_now_ms-virtualStart) "`n", *
    FileAppend, % "stress`t" initialMode "`t" ticks "`t" test_observed_downs "`t" test_bad_downs "`t" rewinds "`t" maxQueue "`n", trace.tsv
    for kind,at in test_stress_kinds
        FileAppend, % "stress-kind`t" initialMode "`t" kind "`t" at "`n", trace.tsv
    test_observe_output := 0, test_virtual_clock_enabled := 0
    test_stop()
}
test_tick(position)
{
    global live_playhead_ms,live_last_tick_ms,struggle_pause_until_ms
    live_playhead_ms := position, live_last_tick_ms := genshin_now_ms()+100000
    struggle_pause_until_ms := 0
    Gosub, genshin_main
}
test_stop()
{
    global physicalHeld,genshin_pressed_array,human_play_pending_array
    playback_stop_all()
    assert(!physicalHeld.Count() && !genshin_pressed_array.Length(), "stop releases all fake physical and logical owners")
}
test_assert_allowed(events,label)
{
    for _,event in events
        assert(voice_event_allowed(event),label " mask=" voice_event_mask(event))
}
test_pending_kind_count(kind)
{
    global human_play_pending_array
    count := 0
    for _,event in human_play_pending_array
        if(event.humanKind=kind)
            count += 1
    return count
}
test_kind_count(kind)
{
    global genshin_pressed_array
    count := test_pending_kind_count(kind)
    for _,event in genshin_pressed_array
        if(event.humanKind=kind)
            count += 1
    return count
}
test_trace_has(action)
{
    global human_player
    for _,event in human_player.trace
        if(event.action=action)
            return 1
    return 0
}
test_error_semantics(kind,metrics)
{
    global human_play_pending_array
    source := human_play_lead_event(metrics), generated := []
    for _,event in human_play_pending_array
        if(!event.humanOriginal)
            generated.Push(event)
    if(kind="wrong" || kind="octave" || kind="anticipation" || kind="phraseConfusion")
    {
        assert(generated.Length()=1 && generated[1].pitch!=source.pitch,kind " substitutes a concrete different note")
        assert(generated[1].voiceMask=source.voiceMask,kind " substitute retains exact source voice mask")
    }
    if(kind="octave")
        assert(Abs(generated[1].pitch-source.pitch)=12,"octave error uses an actual octave difference")
    if(kind="anticipation")
    {
        future := human_play_next_selected(metrics.sourceIndex+metrics.sourceCount)
        assert(generated[1].pitch=future.lead && generated[1].delay<future.delay,"anticipation plays a later selected note early")
    }
    if(kind="phraseConfusion")
    {
        known := human_model_remembered_group(metrics,1)
        assert(generated[1].pitch=known.pitches[known.pitches.Length()],"phrase confusion uses the recalled phrase pitch")
    }
    if(kind="repeatedKey")
        assert(generated.Length()=2 && generated[1].pitch=source.pitch && generated[2].pitch=source.pitch
            && generated[2].delay-generated[1].delay>=70,kind " schedules two separated attacks of the same key")
    if(kind="falseStart")
        assert(generated.Length()=1 && generated[1].pitch=source.pitch && human_play_pending_array.Length()=1,"false start initially attempts one key before phrase re-entry")
    if(kind="miss")
        assert(!generated.Length() && human_play_pending_array.Length()=metrics.group.Length()-1,"miss omits one actual selected original")
}
trace_state(label)
{
    global genshin_pressed_array,human_play_pending_array,voice_active_mode,live_playhead_ms,struggle_last_action
    FileAppend, % label "`t" voice_active_mode "`t" Round(live_playhead_ms) "`t" struggle_last_action "`t" genshin_pressed_array.Length() "`t" human_play_pending_array.Length() "`n", trace.tsv
    for _,event in human_play_pending_array
        FileAppend, % "pending`t" event.humanKind "`t" event.delay "`t" event.pitch "`t" voice_event_mask(event) "`n", trace.tsv
    global human_player,sink
    for _,event in human_player.trace
        FileAppend, % "engine`t" event.action "`t" event.at "`t" event.voiceMask "`t" event.detail "`n", trace.tsv
    for _,event in sink
        FileAppend, % "fake-key`t" event.action "`t" event.note "`t" event.position "`n", trace.tsv
}
assert(value,label)
{
    global failures,assertions
    assertions += 1
    if(!value)
        failures.Push(label)
}
test_phase(label)
{
    FileAppend, % "PHASE: " label "`n", *
}
test_unhandled_error(problem)
{
    FileAppend, % "ERROR: " problem.Message " | " problem.What " | " problem.Extra " | " problem.File ":" problem.Line "`n", *
    ExitApp, 2
}
sink_count(action)
{
    global sink
    count := 0
    for _,event in sink
        if(event.action=action)
            count += 1
    return count
}
class SilentNotes
{
    __New() {
        this.Reset()
    }
    Reset() {
        this.Timeline := {}, this.Sequence := [], this.SequenceOffsets := [], this.position := 0, this.Offset := 0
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
game_note_send(note,action) {
    global sink,physicalHeld,live_playhead_ms,test_observe_output,test_current_output_event
    global test_bad_downs,test_observed_downs,test_bad_examples,test_stress_kinds,test_stress_voice_modes,voice_active_mode
    sink.Push({note:note,action:action,position:live_playhead_ms})
    if(test_observe_output && action="down")
    {
        test_observed_downs += 1
        if(!IsObject(test_current_output_event) || !voice_event_allowed(test_current_output_event))
        {
            test_bad_downs += 1
            if(test_bad_examples.Length()<10)
                test_bad_examples.Push({note:note,mode:voice_active_mode,mask:voice_event_mask(test_current_output_event),at:live_playhead_ms})
        }
        test_stress_voice_modes[voice_active_mode] := 1
        if(IsObject(test_current_output_event) && test_current_output_event.humanKind!="")
            test_stress_kinds[test_current_output_event.humanKind] := live_playhead_ms
    }
    key := game_note_physical_key(note)
    if(action="down")
        physicalHeld[key] := 1
    else if(action="up")
        physicalHeld.Delete(key)
}
note_play(elem) {
    global test_current_output_event
    previous := test_current_output_event
    test_current_output_event := elem
    result := production_note_play(elem)
    test_current_output_event := previous
    return result
}
test_performance_counter() {
    global test_virtual_clock_enabled,test_virtual_now_ms,freq
    if(test_virtual_clock_enabled)
        return test_virtual_now_ms*freq/1000
    DllCall("QueryPerformanceCounter","Int64P",counter)
    return counter
}
game_note_send_fast(note,action) {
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
    throw Exception("Harness cannot activate a real window")
}
game_profile_window_exist() {
    return 0
}
game_profile_not_running_message() {
    return "Harness has no game"
}
statubar_txt(value) {
    global statuses
    statuses.Push(value)
}
analyseNotes(value,counts:="") {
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
live_control_status(kind,announce:=1) {
}
midi_direct_notify(status,message:="") {
}
live_phase_hold_tick:
midi_direct_tick:
midi_playing_check:
playback_progress_tick:
Return

__ACTUAL_FUNCTIONS__
__ACTUAL_LABELS__
