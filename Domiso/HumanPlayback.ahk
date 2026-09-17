; F11 performs the F6-selected notes. Every generated note retains its source
; voice and passes through the normal owned-key scheduler (never a raw tap).

human_play_selected_group(startIndex, count)
{
    global genshin_play_array
    group := []
    Loop, %count%
    {
        note := genshin_play_array[startIndex+A_Index-1]
        if(IsObject(note) && note.note && voice_event_allowed(note))
            group.Push(note)
    }
    return group
}

human_play_group_mask(group)
{
    mask := 0
    for _,note in group
        mask |= voice_event_mask(note)
    return mask
}

human_play_lead_event(metrics)
{
    lead := ""
    for _,note in metrics.group
        if(!IsObject(lead) || note.pitch>lead.pitch)
            lead := note
    return lead
}

human_play_lead_mask(metrics)
{
    return voice_event_mask(human_play_lead_event(metrics))
}

human_play_next_selected(startIndex, limitMs := 0)
{
    global genshin_play_array
    index := startIndex
    while(index<=genshin_play_array.Length())
    {
        note := genshin_play_array[index]
        if(limitMs && note.delay>limitMs)
            break
        count := chord_humanize_group_count(index)
        group := human_play_selected_group(index,count)
        if(group.Length())
        {
            lead := human_play_lead_event({group:group})
            return {index:index,count:count,group:group,delay:note.delay,lead:lead.pitch}
        }
        index += Max(1,count)
    }
    return ""
}

human_play_score_key()
{
    global genshin_play_array,current_score_path,current_game
    static cachedPointer := 0, cachedCount := -1, cachedPath := "", cachedHash := ""
    if(!IsObject(genshin_play_array))
        return current_game "|empty"
    pointer := &genshin_play_array, count := genshin_play_array.Length()
    if(pointer!=cachedPointer || count!=cachedCount || cachedPath!=current_score_path)
    {
        hash := 2166136261
        for _,note in genshin_play_array
            hash := Mod((hash ^ (Round(note.pitch*17+note.delay+note.time*3)+voice_event_mask(note)*7919))*16777619,2147483647)
        cachedPointer := pointer, cachedCount := count, cachedPath := current_score_path, cachedHash := hash
    }
    return current_game "|" current_score_path "|" count "|" cachedHash
}

human_play_runtime_reset()
{
    global human_player,voice_active_mode
    human_player := {context:"",pendingError:"",groupSerial:0,lastBase:-1
        ,ratio:1,targetRatio:1,retryRatio:1,retryUntil:-1,nextError:-1
        ,handState:{left:{lag:0,groups:0},right:{lag:0,groups:0}}
        ,lastAction:"",trace:[],scoreKey:human_play_score_key()}
    human_model_reset(human_player.scoreKey,voice_active_mode,1)
}

human_play_voice_changed()
{
    global human_player,voice_active_mode,human_play_pending_array,chord_humanize_pending_array
    global genshin_pressed_array,genshin_resume_array,struggle_pause_until_ms,struggle_replay_active
    global struggle_handled_index,struggle_stumble_step,struggle_stumble_offsets
    ; Finish shared originals; discard old generated ideas and rejected voices.
    for _,queueName in ["human_play_pending_array","chord_humanize_pending_array","genshin_resume_array"]
    {
        kept := []
        for _,note in %queueName%
            if(voice_event_allowed(note) && (!note.HasKey("humanOriginal") || note.humanOriginal))
                kept.Push(note)
        %queueName% := kept
    }
    if(IsObject(genshin_pressed_array))
        for _,owner in genshin_pressed_array.Clone()
            if(!voice_event_allowed(owner) || (owner.HasKey("humanOriginal") && !owner.humanOriginal))
                note_release(owner)
    struggle_pause_until_ms := 0, struggle_replay_active := 0, struggle_handled_index := 0
    struggle_stumble_step := 0, struggle_stumble_offsets := []
    if(IsObject(human_player))
    {
        human_player.pendingError := "", human_player.context := "", human_player.lastBase := -1
        human_player.retryUntil := -1, human_player.retryRatio := 1, human_player.targetRatio := 1
        human_player.handState := {left:{lag:0,groups:0},right:{lag:0,groups:0}}
    }
    human_model_switch_voice(voice_active_mode)
}

human_play_clock_ratio(dtMs)
{
    global human_player,struggle_enabled
    if(!struggle_enabled || !IsObject(human_player))
        return 1
    target := human_model_clamp(human_player.targetRatio*human_player.retryRatio,0.62,1.12)
    alpha := 1-Exp(-Max(0,dtMs)/420.0)
    human_player.ratio += (target-human_player.ratio)*alpha
    return human_model_clamp(human_player.ratio,0.62,1.12)
}

human_play_trace(action, metrics, detail := "")
{
    global human_player
    if(!IsObject(human_player))
        return
    human_player.lastAction := action
    human_player.trace.Push({action:action,at:metrics.baseDelay,voiceMask:metrics.voiceMask,detail:detail})
    if(human_player.trace.Length()>96)
        human_player.trace.RemoveAt(1)
}

human_play_preview_difficulty(metrics)
{
    next := human_play_next_selected(metrics.sourceIndex+metrics.sourceCount,metrics.baseDelay+metrics.beatMs*2.5)
    if(!IsObject(next))
        return 0
    low := next.lead
    for _,note in next.group
        low := Min(low,note.pitch)
    gap := Max(30,next.delay-metrics.baseDelay)
    return Min(100,Abs(next.lead-metrics.lead)*4+(next.group.Length()-1)*12
        +Max(0,next.lead-low-7)*2+(gap<metrics.beatMs*0.4 ? 20 : 0))
}

human_play_hand_of(note, metrics := "")
{
    mask := voice_event_mask(note)
    if((mask & 4) && !(mask & 1))
        return "left"
    if((mask & 1) && !(mask & 4))
        return "right"
    if(IsObject(metrics) && IsObject(metrics.hands) && metrics.hands.twoHand)
        for _,candidate in metrics.hands.left
            if(candidate.note=note.note && candidate.pitch=note.pitch)
                return "left"
    return note.pitch<60 ? "left" : "right"
}

human_play_shape_event(note)
{
    global human_player,struggle_enabled
    if(!struggle_enabled || !IsObject(human_player) || !IsObject(human_player.context)
        || note.humanShaped || !note.note)
        return note
    context := human_player.context
    ; Generated fills already respect a rest window. Do not push them past it.
    offset := note.humanOriginal ? Max(0,context.timingOffset)+context.anticipationMs : 0
    hand := human_play_hand_of(note,human_player.metrics)
    recovery := human_player.handState[hand]
    if(note.humanOriginal && recovery.groups>0)
        offset += recovery.lag
    offset := Round(Min(220,offset))
    note.delay += offset
    if(note.HasKey("releaseAt"))
        note.releaseAt += offset
    note.humanShaped := 1, note.humanHand := hand
    return note
}

human_play_chord_offsets(group, kind, baseDelay)
{
    global chord_humanize_enabled
    offsets := [], count := group.Length()
    ; Explicit late/uneven chords already have a finger order of their own.
    shaped := kind="lateChord" || kind="handLag" || kind="handSlip" || kind="repair"
    span := chord_humanize_enabled && !shaped ? Min(45,live_current_beat_ms(baseDelay)*0.08) : 0
    Loop, %count%
        offsets.Push(count>1 ? Round(span*(A_Index-1)/(count-1)) : 0)
    return offsets
}

human_play_queue_generated(source, key, pitch, onset, duration, kind)
{
    if(!IsObject(source) || !voice_event_allowed(source) || key="")
        return 0
    note := {delay:Round(onset),time:Max(35,Round(duration)),note:key,pitch:pitch
        ,voiceMask:voice_event_mask(source)}
    human_play_pending_push(human_play_make_event(note,onset,1,kind,0))
    return 1
}

human_play_set_hand_recovery(metrics, plan)
{
    global human_player
    hand := plan.hand="left" ? "left" : "right"
    state := human_player.handState[hand]
    state.groups := Max(state.groups,3+Floor(human_model_random(0,3)))
    state.lag := Max(state.lag,Min(160,Max(35,plan.pauseMs*0.30)))
    if(!plan.otherHandContinues && human_model_value(plan,"severity",0)>68)
    {
        other := human_player.handState[hand="left" ? "right" : "left"]
        other.groups := 2, other.lag := state.lag*0.40
    }
    human_play_trace("handRecovery",metrics,hand)
}

human_play_pick_error(metrics)
{
    global human_player
    available := ["wrong","miss","repeatedKey","hesitation"]
    source := human_play_lead_event(metrics)
    global genshin_note_map
    if(genshin_note_map.HasKey(source.pitch+12) || genshin_note_map.HasKey(source.pitch-12))
        available.Push("octave")
    future := human_play_next_selected(metrics.sourceIndex+metrics.sourceCount,metrics.baseDelay+metrics.beatMs*3)
    if(IsObject(future) && future.delay-metrics.baseDelay>=metrics.beatMs*0.6)
        available.Push("anticipation")
    if(IsObject(human_player.context.rememberedGroup) && human_player.context.rememberedGroup.pitches.Length())
        available.Push("phraseConfusion")
    if(metrics.hands.twoHand)
        available.Push("handSlip")
    if(metrics.restBefore>=metrics.beatMs*0.3)
        available.Push("falseStart")
    return available[Min(available.Length(),1+Floor(human_model_random(0,available.Length())))]
}

human_play_trigger_error(metrics, kind := "", plan := "")
{
    global human_player,genshin_note_map,struggle_last_action
    if(!IsObject(human_player))
        human_play_runtime_reset()
    if(!metrics.group.Length())
        return 0
    if(kind="")
        kind := human_play_pick_error(metrics)
    if(!IsObject(plan))
        plan := human_model_error_plan(metrics,kind)
    if(!plan.HasKey("otherHandContinues"))
        plan.otherHandContinues := 1
    source := human_play_lead_event(metrics)
    if(plan.hand="left")
        for _,candidate in metrics.group
            if(human_play_hand_of(candidate,metrics)="left")
            {
                source := candidate
                break
            }
    plan.hand := human_play_hand_of(source,metrics)
    replacement := source.pitch, onset := metrics.baseDelay, skip := 0
    if(kind="octave")
        replacement := genshin_note_map.HasKey(source.pitch+12) ? source.pitch+12 : source.pitch-12
    else if(kind="wrong")
    {
        distance := 9999
        for pitch,key in genshin_note_map
            if(pitch!=source.pitch && Abs(pitch-source.pitch)<distance)
                replacement := pitch, distance := Abs(pitch-source.pitch)
    }
    else if(kind="anticipation")
    {
        future := human_play_next_selected(metrics.sourceIndex+metrics.sourceCount,metrics.baseDelay+metrics.beatMs*3)
        if(!IsObject(future))
            return 0
        replacement := future.lead
    }
    else if(kind="phraseConfusion")
    {
        remembered := human_model_remembered_group(metrics,1)
        if(!IsObject(remembered.pitches) || !remembered.pitches.Length())
            remembered := human_model_remembered_group(metrics)
        if(!IsObject(remembered.pitches) || !remembered.pitches.Length())
            return 0
        replacement := remembered.pitches[remembered.pitches.Length()]
        if(replacement=source.pitch)
            return 0
    }
    if(kind="wrong" || kind="octave" || kind="anticipation" || kind="phraseConfusion")
    {
        if(!genshin_note_map.HasKey(replacement) || replacement=source.pitch)
            return 0
        human_play_queue_generated(source,genshin_note_map[replacement],replacement,onset,65,kind)
        skip := 1
    }
    else if(kind="miss")
        skip := 1
    else if(kind="repeatedKey")
    {
        human_play_queue_generated(source,source.note,source.pitch,onset,40,kind)
        human_play_queue_generated(source,source.note,source.pitch,onset+Max(70,metrics.beatMs*0.16),50,kind)
        skip := 1
    }
    else if(kind="falseStart")
    {
        human_play_queue_generated(source,source.note,source.pitch,onset,45,kind)
        plan.noticeGroups := 0, plan.repair := "correct"
        plan.pauseMs := Max(170,plan.pauseMs), plan.otherHandContinues := 0
        skip := 1
    }
    else if(kind="handSlip")
        human_play_set_hand_recovery(metrics,plan)
    else if(kind="hesitation")
    {
        ; A local stall leaves the other hand moving; severe hesitation stops both.
        if(metrics.hands.twoHand && plan.otherHandContinues)
            human_play_set_hand_recovery(metrics,plan)
        else
            struggle_hold(Max(55,plan.pauseMs),plan.pauseMs>=180)
    }
    else
        return 0
    for _,note in metrics.group
    {
        if(kind="falseStart" || (skip && note=source))
            continue
        human_play_pending_push(human_play_make_event(note,onset,1,"errorContext",1))
    }
    human_model_record_result(metrics,kind="miss" ? "miss" : "wrong")
    human_play_set_hand_recovery(metrics,plan)
    human_player.pendingError := {metrics:metrics,source:source,plan:plan,kind:kind
        ,remaining:plan.noticeGroups,created:human_player.groupSerial
        ,phraseStart:human_player.context.phraseStart
        ,due:metrics.baseDelay+(plan.noticeGroups=0 ? human_model_clamp(metrics.beatMs*0.20,80,140) : Max(1,plan.noticeGroups)*metrics.beatMs*0.6)}
    if(plan.noticeGroups<0 || plan.repair="ignore")
    {
        human_model_record_result(metrics,"ignored")
        human_player.pendingError := ""
        human_play_trace("unnoticed",metrics,kind)
    }
    struggle_last_action := kind
    human_play_trace(kind,metrics,plan.repair)
    return 2
}

human_play_replay_target(failureMs, beatMs, requestedTarget := "")
{
    global genshin_pressed_p,live_playhead_ms
    first := human_play_next_selected(1)
    if(!IsObject(first) || beatMs<=0)
        return ""
    ; Rehearse nearby music only. A missing/stale phrase anchor must never mean
    ; restarting the song, including a selected voice that enters much later.
    position := Max(failureMs,live_playhead_ms)
    earliest := Max(first.delay+1,position-Min(6000,beatMs*6))
    target := requestedTarget!="" ? requestedTarget : struggle_find_phrase_anchor(failureMs,beatMs)
    if(target<earliest || target>=failureMs)
        target := Max(earliest,failureMs-Min(3000,beatMs*2))
    candidate := human_play_next_selected(struggle_find_event_index(target),failureMs-1)
    if(!IsObject(candidate) || candidate.index=first.index
        || candidate.index>=genshin_pressed_p || candidate.delay<earliest)
        return ""
    return {index:candidate.index,delay:candidate.delay}
}

human_play_repair_pending(metrics, force := 0)
{
    global human_player,struggle_replay_active
    error := human_player.pendingError
    if(!IsObject(error))
        return 0
    if(!force && (error.created=human_player.groupSerial
        || (error.plan.noticeGroups=0 && metrics.baseDelay<error.due)))
        return 0
    if(error.remaining>0 && !force)
    {
        error.remaining -= 1
        if(error.remaining>0 && metrics.baseDelay<error.due)
            return 0
    }
    human_player.pendingError := ""
    plan := error.plan, previous := error.metrics
    human_play_trace("noticed",metrics,error.kind)
    if(plan.repair="ignore")
    {
        human_model_record_result(previous,"ignored")
        return 0
    }
    if((plan.repair="local" || plan.repair="phrase") && !struggle_replay_active)
    {
        rewind := plan.repair="local" ? metrics.beatMs*1.75 : metrics.beatMs*4
        target := Max(0,previous.baseDelay-rewind)
        if(plan.repair="phrase")
        {
            anchor := error.phraseStart
            ; The error can be the first group of a new phrase: equality is valid.
            if(anchor="" || anchor<0 || anchor>previous.baseDelay)
                anchor := struggle_find_phrase_anchor(previous.baseDelay,metrics.beatMs)
            if(anchor>=0)
                target := Min(previous.baseDelay,anchor)
        }
        if(struggle_begin_replay(metrics.baseDelay,metrics.beatMs,target))
        {
            human_model_record_result(previous,"retry")
            human_player.retryRatio := human_model_clamp(plan.retrySlowdown,0.70,0.98)
            human_player.retryUntil := Max(previous.baseDelay+metrics.beatMs,metrics.baseDelay)
            human_player.lastBase := -1
            human_play_trace(plan.repair="local" ? "localReplay" : "phraseReplay",metrics,target)
            statubar_txt("真人演奏：回到刚才的乐句，放慢重弹")
            return 1
        }
    }
    delay := Max(0,plan.pauseMs)
    if(!plan.otherHandContinues || !previous.hands.twoHand)
        struggle_hold(delay,delay>=180)
    else
        human_play_set_hand_recovery(metrics,plan)
    if(error.kind="falseStart")
    {
        for _,note in previous.group
            human_play_pending_push(human_play_make_event(note,metrics.baseDelay+1,1,"phraseReentry",1))
    }
    else
        human_play_queue_generated(error.source,error.source.note,error.source.pitch
            ,metrics.baseDelay+Max(1,Min(160,delay*0.25)),Max(70,error.source.time*0.6),"repair")
    human_model_record_result(previous,"recovered")
    human_play_trace("corrected",metrics,error.kind)
    statubar_txt("真人演奏：察觉错音，补弹后继续")
    return 0
}

human_play_perform_group(startIndex, count, nextDelay := 0)
{
    global human_player,struggle_replay_active,struggle_last_action,struggle_state,struggle_confidence
    global struggle_next_event_ms,human_play_forced_action,voice_active_mode
    global struggle_replay_end_ms,struggle_replay_start_ms,struggle_replay_pass,struggle_replay_max_passes
    global struggle_simplify_until_ms,struggle_stumble_step
    if(!IsObject(human_player))
        human_play_runtime_reset()
    next := human_play_next_selected(startIndex+count)
    nextDelay := IsObject(next) ? next.delay : 0
    metrics := struggle_group_metrics(startIndex,count,nextDelay)
    if(!metrics.group.Length())
        return 0
    metrics.voiceMode := voice_active_mode
    fresh := human_player.lastBase!=metrics.baseDelay
    if(fresh)
    {
        human_player.groupSerial += 1, human_player.lastBase := metrics.baseDelay
        human_player.metrics := metrics
        human_player.context := human_model_observe(metrics,human_play_preview_difficulty(metrics))
        human_player.targetRatio := human_player.context.tempoIntent
        struggle_confidence := human_player.context.confidence
        struggle_state := struggle_confidence>=74 ? "confident" : human_player.context.pressure>55 ? "nervous" : "steady"
        for hand,state in human_player.handState
            if(state.groups>0)
                state.groups -= 1, state.lag *= 0.74
        if(struggle_replay_active && metrics.baseDelay>=struggle_replay_end_ms)
        {
            if(struggle_replay_pass<struggle_replay_max_passes
                && struggle_begin_replay(struggle_replay_end_ms,metrics.beatMs,struggle_replay_start_ms))
            {
                human_player.lastBase := -1
                human_play_trace("repeatPractice",metrics)
                return 1
            }
            struggle_replay_active := 0
            struggle_simplify_until_ms := metrics.baseDelay+metrics.beatMs*1.5
            human_player.retryUntil := -1, human_player.retryRatio := 1
            human_model_record_result(metrics,"recovered")
            struggle_arm(metrics.baseDelay)
            human_play_trace("phraseRecovered",metrics)
        }
        if(human_play_repair_pending(metrics)=1)
            return 1
    }
    if(human_player.context.anticipationMs>8)
        human_play_trace("anticipatoryHesitation",metrics,human_player.context.anticipationMs)
    if(IsObject(human_play_forced_action))
    {
        forced := human_play_forced_action, human_play_forced_action := ""
        action := human_play_trigger_error(metrics,forced.kind,forced.plan)
        if(action)
            return action
    }
    if(human_player.context.approachingMistake)
        human_play_trace("preparingRememberedMistake",metrics,human_player.context.mistakeAt)
    if(human_player.context.targetedRepair)
    {
        human_play_schedule_group(startIndex,count,0,"deliberateCorrection",1)
        human_model_record_result(metrics,"recovered")
        human_play_trace("deliberateCorrection",metrics)
        return 2
    }
    if(struggle_simplify_until_ms>metrics.baseDelay && metrics.group.Length()>=2)
    {
        human_play_schedule_group(startIndex,count,0,"simplify",0.96,"melody")
        return 2
    }
    if(struggle_simplify_until_ms>0 && metrics.baseDelay>=struggle_simplify_until_ms)
        struggle_simplify_until_ms := 0
    if(struggle_stumble_step>0 && human_play_apply_stumble(startIndex,count,nextDelay,metrics))
        return 2
    if(human_play_apply_catchup(startIndex,count,nextDelay,metrics))
        return 2
    if(!IsObject(human_player.pendingError) && !struggle_replay_active && metrics.baseDelay>=struggle_next_event_ms)
    {
        risk := human_player.context.risk
        if(human_model_random(0,100)<18+risk*0.9)
        {
            struggle_arm(metrics.baseDelay)
            action := human_play_trigger_error(metrics)
            if(action)
                return action
        }
        else
            struggle_next_event_ms := metrics.baseDelay+metrics.beatMs*1.5
    }
    if(!IsObject(human_player.pendingError))
    {
        if(!human_play_schedule_scale_fill(startIndex,count,nextDelay,metrics))
            human_play_schedule_neighbor_fill(startIndex,count,nextDelay,metrics)
    }
    mild := human_play_apply_mild(startIndex,count,nextDelay,metrics)
    if(!mild)
        human_play_schedule_group(startIndex,count,0,"phraseTiming",human_model_random(0.88,1.08))
    if(!IsObject(human_player.pendingError))
        human_model_record_result(metrics,"clean")
    return 2
}

human_play_finish_pending(deltaMs := "")
{
    global human_player,genshin_pressed_p,genshin_play_array,isBtn1Playing,struggle_enabled,live_playhead_ms
    if(!isBtn1Playing || !struggle_enabled || !IsObject(human_player)
        || !IsObject(human_player.pendingError))
        return 0
    error := human_player.pendingError
    if(deltaMs="")
        deltaMs := live_playhead_ms
    ; Immediate awareness has its own reaction time, even inside a long rest.
    ; At the tail, allow the last mistake to sound before any repair or rewind.
    if(deltaMs<error.due || (error.plan.noticeGroups>0 && genshin_pressed_p<=genshin_play_array.Length()))
        return 0
    metrics := error.metrics.Clone()
    metrics.baseDelay := deltaMs
    return human_play_repair_pending(metrics,1)
}
