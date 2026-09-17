#Requires AutoHotkey v1.1.34
#NoEnv
#NoTrayIcon
#SingleInstance Off
SetBatchLines, -1
FileEncoding, UTF-8
OnError(Func("test_unhandled"))

checks := 0, failures := [], plans := [], traces := []
payloadPath := A_Args[1], planPath := A_Args[2]
FileRead, payloadText, %payloadPath%
payloads := StrSplit(Trim(payloadText, "`r`n"), "`n", "`r")
test_reset()
expectedKeys := StrSplit("z,x,c,v,b,n,m,a,s,d,f,g,h,j,q,w,e,r,t,y,u", ",")

; A continuous, score-free Lyre phrase, serialized by the real Python reporter.
Loop, 21
{
    row := A_Index
    fields := StrSplit(payloads[row], "|")
    test_now := fields[5]+10.0
    test_assert(fields[1]="DML1" && fields[3]="EVENT" && fields[6]=2, "real Lyre EVENT header " row)
    test_assert(ensemble_model_receive_event(fields,test_now)=1, "Lyre receiver accepts note " (row-1))
    item := ensemble_follow_pending[1]
    test_assert(item.modelMatch.instrument="Lyre" && item.modelMatch.modelSequence=row, "receiver preserves instrument and sequence " row)
    test_assert(item.onsetMs=fields[5]-20.0, "receiver retains onset correction " row)
    test_assert(ensemble_follow_analyze(test_now)=1, "real follower creates an output plan " row)
    plan := plans[plans.Length()]
    test_assert(plan.noteIndices.Length()=1 && plan.noteIndices[1]=row-1 && plan.keys[1]=expectedKeys[row], "physical key mapping " expectedKeys[row])
    test_assert(plan.durationMs=188 && plan.followExact && plan.melodyShadow && plan.replaceMelody && plan.modelSequence=row, "model output-plan articulation and identity " row)
}
test_assert(plans.Length()=21 && ensemble_model_event_count=21 && ensemble_follow_match_count=21, "continuous 21-note phrase reaches 21 plans")
test_assert(ensemble_follow_pending.Length()=0, "successful plans consume pending observations")
test_assert(ensemble_model_receive_event(fields,test_now)=0 && plans.Length()=21, "duplicate wire sequence cannot create another plan")

; A new sequence for the same pitch is a real repeat, not a duplicate packet.
fields := StrSplit(payloads[22], "|"), test_now := fields[5]+10.0
test_assert(ensemble_model_receive_event(fields,test_now)=1 && ensemble_follow_analyze(test_now)=1, "new same-note EVENT at 120ms survives")
test_assert(plans.Length()=22 && plans[22].keys[1]="u" && plans[22].modelSequence=22, "repeat retains fresh sequence and actual key")

; Confidence/attack are not inflated. A soft accepted event needs the real
; bounded second analysis tick before it can reach the physical-output boundary.
fields := StrSplit(payloads[23], "|"), test_now := fields[5]+10.0
test_assert(ensemble_model_receive_event(fields,test_now)=1, "soft EVENT enters confirmation path")
item := ensemble_follow_pending[1]
test_assert(!item.modelTrusted && Abs(item.modelMatch.modelConfidence-0.50)<0.000001 && Abs(item.modelMatch.modelAttack-0.55)<0.000001, "wire confidence and attack remain calibrated")
test_assert(ensemble_follow_analyze(test_now)=0 && plans.Length()=22, "soft event is not emitted on first analysis")
test_now += 8
test_assert(ensemble_follow_analyze(test_now)=1 && plans.Length()=23 && plans[23].keys[1]="d", "soft event emits correct Lyre key after eight milliseconds")

fields := StrSplit(payloads[24], "|"), test_now := fields[5]+10.0
before := plans.Length()
test_assert(ensemble_model_receive_event(fields,test_now)=0 && ensemble_follow_pending.Length()=0, "insufficient attack is rejected by production gate")
test_assert(ensemble_follow_analyze(test_now)=0 && plans.Length()=before && ensemble_model_gate_drop_count=1, "rejected event never becomes output plan")

fields := StrSplit(payloads[25], "|"), test_now := fields[5]+10.0
ensemble_io_focus_ok := 0
test_assert(ensemble_model_receive_event(fields,test_now)=0 && ensemble_follow_pending.Length()=0, "unfocused receiver cannot enqueue a follow plan")
ensemble_io_focus_ok := 1
test_assert(ensemble_model_receive_event(fields,test_now)=0 && plans.Length()=before, "focus return cannot replay discarded sequence")

fields := StrSplit(payloads[26], "|"), test_now := fields[5]+10.0
ensemble_follow_active := 0
test_assert(ensemble_model_receive_event(fields,test_now)=0 && plans.Length()=before, "stopped follow mode cannot create output")
ensemble_follow_active := 1
fields := StrSplit(payloads[27], "|"), test_now := fields[5]+10.0
test_assert(ensemble_model_receive_event(fields,test_now)=1 && ensemble_follow_analyze(test_now)=1, "fresh event after returning focus and starting follows again")
test_assert(plans.Length()=24 && plans[24].keys[1]="a", "final fresh Lyre event reaches its A key plan")

; New attempts can be scheduled, but no event means no autonomous note output.
before := plans.Length()
test_now += 800
test_assert(ensemble_follow_analyze(test_now)=0 && plans.Length()=before, "no model event produces no autonomous key plan")
test_assert(test_forbidden_audio_calls=0, "model path never invokes legacy capture or timbre analysis")

ensemble_follow_score_guided := 1
ensemble_follow_init()
test_assert(!ensemble_follow_score_guided, "init clears a stale score-guidance flag")
ensemble_follow_score_guided := 1
ensemble_follow_start(test_now)
test_assert(!ensemble_follow_score_guided, "start clears a stale score-guidance flag")

; Replay identical serialized observations with no score, an acquiring loaded
; score, and a stale locked unrelated score. All must preserve the heard note.
for _, row in [28,29]
{
    fields := StrSplit(payloads[row], "|")
    heard := fields[8]+0
    test_reset()
    before := plans.Length()
    plain := test_process_wire(fields)
    plainPlan := plans[plans.Length()]
    test_assert(plain && plans.Length()=before+1 && plainPlan.noteIndices[1]=heard, "unscored regression reference note " heard)
    for _, phase in ["acquiring","locked"]
    {
        test_reset()
        test_unrelated_score(heard=20 ? 1 : 2, fields[5]-20.0, phase)
        before := plans.Length()
        loaded := test_process_wire(fields)
        loadedPlan := plans[plans.Length()]
        test_assert(loaded && plans.Length()=before+1, "loaded " phase " score cannot suppress heard note " heard)
        test_assert(loadedPlan.noteIndices[1]=plainPlan.noteIndices[1] && loadedPlan.keys[1]=plainPlan.keys[1], "loaded " phase " score cannot rewrite " (heard=20 ? "U20 to J13" : "N5 to Q14"))
        test_assert(loadedPlan.durationMs=plainPlan.durationMs, "unrelated " phase " score cannot change live articulation")
    }
}

; Seven independent octave leaps after successful but SILENT output attempts.
; The real event handler establishes last-emit history; no sound is generated.
Loop, 7
{
    row := 30+(A_Index-1)*2
    test_reset()
    firstFields := StrSplit(payloads[row], "|"), peerFields := StrSplit(payloads[row+1], "|")
    before := plans.Length()
    test_assert(test_process_wire(firstFields) && plans.Length()=before+1, "silent output attempt establishes history " A_Index)
    test_assert(ensemble_follow_last_emit_note=firstFields[8], "silent attempt has normal successful-output metadata " A_Index)
    before := plans.Length()
    survived := test_process_wire(peerFields)
    test_assert(survived && plans.Length()=before+1, "unconfirmed silent output cannot drop live octave " A_Index)
    test_assert(plans[plans.Length()].noteIndices[1]=peerFields[8], "octave peer keeps correct acoustic pitch " A_Index)
    test_assert(ensemble_follow_octave_echo_drop_count=0, "no metadata-only octaveEcho veto " A_Index)
}

FileDelete, %planPath%
for _, plan in plans
    FileAppend, % plan.modelSequence "`t" plan.noteIndices[1] "`t" plan.keys[1] "`t" plan.durationMs "`t" plan.atMs "`n", %planPath%
for _, failure in failures
    FileAppend, % "FAIL: " failure "`n", *
FileAppend, % (failures.Length() ? "FAIL" : "PASS") ": serialized F4 EVENT to output plan, " checks " assertions, " plans.Length() " plans, " failures.Length() " failures`n", *
ExitApp, % failures.Length() ? 1 : 0

test_reset()
{
    global
    ensemble_follow_init()
    ensemble_model_reset_session_metrics()
    ensemble_follow_active := 1
    ensemble_io_focus_ok := 1
    ensemble_follow_instrument := "lyre"
    ensemble_score_ready := 0
    ensemble_follow_state := "acquiring"
    ensemble_score_prediction_groups := [], ensemble_score_anchors := []
    ensemble_follow_hypotheses := []
    ensemble_pitch_buffer := []
    ensemble_io_evidence_ema := 0.0
    ensemble_io_signal_packet_count := 0
    test_forbidden_audio_calls := 0
}

test_process_wire(fields)
{
    global test_now
    test_now := fields[5]+10.0
    if(!ensemble_model_receive_event(fields,test_now))
        return 0
    if(ensemble_follow_analyze(test_now))
        return 1
    test_now += 8
    return ensemble_follow_analyze(test_now)
}

test_unrelated_score(anchorIndex, onsetMs, phase)
{
    global
    ; Prepare a real Voice-A score snapshot through production code, rather
    ; than replacing guidance/decision functions with fixture implementations.
    genshin_play_array := [{delay:0,time:450,note:"j",voiceMask:1}
        , {delay:1000,time:450,note:"q",voiceMask:1}
        , {delay:2000,time:450,note:"d",voiceMask:1}
        , {delay:3000,time:450,note:"v",voiceMask:1}]
    beat_time_markers := [{delay:0,beatMs:500}]
    yihuan_play_time_scale := 1
    ensemble_active := 0
    test_assert(ensemble_score_snapshot_refresh(), "real unrelated score snapshot is ready")
    ensemble_follow_state := phase
    ensemble_follow_confidence := .92
    ensemble_follow_anchor_index := anchorIndex
    ensemble_follow_anchor_live_ms := onsetMs
    ensemble_follow_anchor_score_ms := (anchorIndex-1)*1000.0
    ensemble_follow_tempo_ratio := 1.0
    ensemble_follow_last_observation_score := .95
    ensemble_follow_transpose_steps := 0
    ensemble_follow_last_voice_a_group_time := -1
}

test_assert(condition, label)
{
    global checks, failures
    checks += 1
    if(!condition)
        failures.Push(label)
}

; Terminal physical-output dependency only. Never invoke the production emitter.
ensemble_live_io_emit(plan, nowMs)
{
    global plans
    recorded := plan.Clone()
    recorded.keys := []
    for _, note in plan.noteIndices
        recorded.keys.Push(ensemble_piano_key_for_note(note))
    recorded.atMs := nowMs
    plans.Push(recorded)
    return 1
}

ensemble_clock_now_ms()
{
    global test_now
    return test_now
}

log_write(message)
{
    global traces
    traces.Push(message)
}

; Fail closed if this model-only path unexpectedly tries to consume audio.
ensemble_live_extract_energies(args*)
{
    global test_forbidden_audio_calls
    test_forbidden_audio_calls += 1
    throw Exception("Unexpected legacy audio analysis")
}

ensemble_timbre_match(args*)
{
    global test_forbidden_audio_calls
    test_forbidden_audio_calls += 1
    throw Exception("Unexpected legacy timbre analysis")
}

test_unhandled(problem)
{
    FileAppend, % "ERROR: " problem.Message " | " problem.File ":" problem.Line "`n", *
    ExitApp, 2
}

; __PRODUCTION_FUNCTIONS__
