; Persistent heard-melody state, separate from loaded scores and calibration.
f4_memory_init()
{
    global f4_memory, domiso_ui_test, domiso_test_dir
    if(IsObject(f4_memory))
        return
    IniRead, enabled, setting.ini, f4, heardMemory, 1
    IniRead, sync, setting.ini, f4, heardSync, 1
    root := domiso_ui_test ? domiso_test_dir "\f4" : f4_calibration_user_root()
    f4_memory := {enabled:enabled=1,sync:sync=1,root:root
        ,path:root!="" ? root "\heard-melodies.sqlite3" : "",epoch:0,active:0,focused:0
        ,lastCtlMs:0.0,lastCtlSignature:"",forecast:"",ledger:[],lastForecastId:0
        ,phase:"idle",status:"开启 F4 后自动记住现场旋律",storedPhrases:0,learnedNotes:0
        ,matchedPhrase:"",leadMs:0.0,uncertaintyMs:0.0,canSync:0,blockedReason:""
        ,emitted:0,confirmed:0,cancelled:0,accepted:{},anchors:{},memoryRevision:-1,ioiMs:175.0,latestAnchorSequence:0,lastPredictionAnchor:0,lastDiagnostic:""}
}

f4_memory_state()
{
    global f4_memory
    f4_memory_init()
    return {enabled:!!f4_memory.enabled,syncEnabled:!!f4_memory.sync,status:f4_memory.status
        ,phase:f4_memory.phase,storedPhrases:f4_memory.storedPhrases,learnedNotes:f4_memory.learnedNotes
        ,matchedPhrase:f4_memory.matchedPhrase,leadMs:f4_memory.leadMs,uncertaintyMs:f4_memory.uncertaintyMs
        ,canSync:!!f4_memory.canSync,blockedReason:f4_memory.blockedReason}
}

f4_memory_dirty()
{
    global web_ui
    if(IsObject(web_ui))
        web_ui.dirty := 1
}

f4_memory_cli_flags()
{
    global f4_memory
    f4_memory_init()
    if(!f4_calibration_absolute_path(f4_memory.path))
    {
        f4_memory.status := "无法定位现场记忆目录"
        f4_memory.blockedReason := "现场记忆暂不可用；实时跟读仍可使用。"
        return ""
    }
    FileCreateDir, % f4_memory.root
    return " --heard-memory """ f4_memory.path """"
}

f4_memory_reset_live()
{
    global f4_memory
    f4_memory.forecast := ""
    f4_memory.ledger := []
    f4_memory.lastForecastId := 0
    f4_memory.accepted := {}
    f4_memory.anchors := {}
    f4_memory.memoryRevision := -1
    f4_memory.latestAnchorSequence := 0
    f4_memory.lastPredictionAnchor := 0
    f4_memory.matchedPhrase := ""
    f4_memory.canSync := 0
    f4_memory.leadMs := 0.0
    f4_memory.uncertaintyMs := 0.0
}

f4_memory_start(nowMs)
{
    global f4_memory
    f4_memory_init()
    f4_memory.epoch += 1
    f4_memory.active := 1
    f4_memory.focused := 0
    f4_memory.lastCtlMs := 0.0
    f4_memory.lastCtlSignature := ""
    f4_memory_reset_live()
    f4_memory.phase := "learning"
    f4_memory.status := "正在聆听现场旋律"
    log_write("F4 MEMORY start | epoch " f4_memory.epoch " enabled " f4_memory.enabled " sync " f4_memory.sync)
    f4_memory_dirty()
}

f4_memory_stop(nowMs:=0)
{
    global f4_memory
    if(!IsObject(f4_memory) || !f4_memory.active)
        return
    f4_memory.epoch += 1
    f4_memory.active := 0
    f4_memory.focused := 0
    f4_memory_reset_live()
    f4_memory.phase := "idle"
    f4_memory.status := "现场记忆已保留，开启 F4 后继续"
    log_write("F4 MEMORY stop | epoch " f4_memory.epoch " forecastAttempts " f4_memory.emitted
        . " confirmedSlots " f4_memory.confirmed " cancelled " f4_memory.cancelled)
    f4_memory_send_control(nowMs,1)
    f4_memory_dirty()
}

f4_memory_focus(focused, nowMs)
{
    global f4_memory
    if(!IsObject(f4_memory) || !f4_memory.active)
        return 0
    focused := !!focused
    if(f4_memory.focused!=focused)
    {
        f4_memory.epoch += 1
        f4_memory.focused := focused
        f4_memory_reset_live()
        f4_memory.phase := focused ? "learning" : "paused"
        log_write("F4 MEMORY context | epoch " f4_memory.epoch " focused " focused)
        f4_memory.status := focused ? "正在重新聆听和匹配" : "已离开游戏，暂停记忆与同步"
        f4_memory_send_control(nowMs,1)
        f4_memory_dirty()
    }
    return focused
}

f4_memory_send_control(nowMs:=0, force:=0)
{
    global f4_memory, ensemble_model_started, ensemble_model_ready
    if(!IsObject(f4_memory) || !ensemble_model_started || !ensemble_model_ready)
        return 0
    if(nowMs<=0)
        nowMs := ensemble_clock_now_ms()
    focused := f4_memory.active && f4_memory.focused ? 1 : 0
    signature := f4_memory.epoch "|" focused "|" f4_memory.enabled "|" f4_memory.sync
    if(!force && signature=f4_memory.lastCtlSignature && nowMs-f4_memory.lastCtlMs<75.0)
        return 0
    if(!f4_memory_send("MEMORY_CTL|" signature "|" Round(nowMs,3)))
        return 0
    f4_memory.lastCtlMs := nowMs
    f4_memory.lastCtlSignature := signature
    return 1
}

f4_memory_send(message)
{
    global ensemble_model_token, ensemble_model_socket, ensemble_model_remote_addr
    global ensemble_model_started, ensemble_model_ready, ensemble_model_remote_valid
    if(!ensemble_model_started || !ensemble_model_ready || !ensemble_model_socket || !ensemble_model_remote_valid)
        return 0
    payload := "DML1|" ensemble_model_token "|" message
    VarSetCapacity(data,(StrLen(payload)+1)*4,0)
    byteCount := StrPut(payload,&data,"UTF-8")-1
    sent := DllCall("Ws2_32\sendto","Ptr",ensemble_model_socket,"Ptr",&data,"Int",byteCount,"Int",0
        ,"Ptr",&ensemble_model_remote_addr,"Int",16,"Int")
    return sent=byteCount
}

f4_memory_action(action,value:="")
{
    global f4_memory
    f4_memory_init()
    if(value!="0" && value!="1")
        return 0
    if(action="f4MemoryEnabled")
    {
        f4_memory.enabled := value+0
        IniWrite, % f4_memory.enabled, setting.ini, f4, heardMemory
    }
    else if(action="f4MemorySync")
    {
        f4_memory.sync := value+0
        IniWrite, % f4_memory.sync, setting.ini, f4, heardSync
    }
    else
        return 0
    f4_memory.epoch += 1
    log_write("F4 MEMORY preference | epoch " f4_memory.epoch " enabled " f4_memory.enabled " sync " f4_memory.sync)
    f4_memory_reset_live()
    f4_memory.status := !f4_memory.enabled ? "现场记忆已关闭，保持实时跟读" : !f4_memory.sync
        ? "记住现场旋律，保持实时跟读" : "匹配可靠的重复片段后辅助同步"
    f4_memory_send_control(0,1)
    f4_memory_dirty()
    return 1
}

f4_memory_tick(nowMs,focused)
{
    global f4_memory
    if(!IsObject(f4_memory) || !f4_memory.active)
        return 0
    f4_memory_focus(focused,nowMs)
    f4_memory_send_control(nowMs)
    return f4_memory_schedule(nowMs)
}

; Protocol is independent of EVENT and the disabled loaded-score GUIDE path.
; MEMORY: epoch revision status count phrase matched conf error next target IOI canSync compensation reason
; FORECAST: epoch id anchorEventSequence note targetCapture sendAt expires conf error phrase [IOI]
; RENDER: epoch id proofStage note sentMs onsetMs evidenceUntilMs
; CANCEL: epoch id(0=all) reason. Sent ledger entries survive cancellation.
f4_memory_number(value)
{
    return RegExMatch(value,"^-?\d+(?:\.\d+)?$")>0
}

f4_memory_receive(fields,nowMs)
{
    global f4_memory
    if(!IsObject(f4_memory) || !f4_memory.active || !f4_memory.focused
        || fields.Length()<5 || !f4_memory_number(fields[4]) || fields[4]+0!=f4_memory.epoch)
        return 0
    kind := fields[3]
    if(kind="MEMORY")
    {
        if(fields.Length()<17 || !RegExMatch(fields[6],"^(disabled|paused|searching|matching|locked)$"))
            return 0
        for _,index in [5,7,9,10,11,12,13,14,15,16]
            if(!f4_memory_number(fields[index]))
                return 0
        if(fields[5]+0<f4_memory.memoryRevision)
            return 0
        f4_memory.memoryRevision := fields[5]+0
        f4_memory.phase := fields[6]
        f4_memory.storedPhrases := Max(0,fields[7]+0)
        f4_memory.matchedPhrase := fields[8]="-" ? "" : fields[8]
        f4_memory.learnedNotes := Max(0,fields[9]+0)
        f4_memory.uncertaintyMs := Max(0,fields[11]+0)
        f4_memory.ioiMs := fields[14]+0>0 ? fields[14]+0 : 175.0
        f4_memory.canSync := fields[15]+0=1
        f4_memory.leadMs := Max(0,fields[16]+0)
        reasons := {controls:"等待跟读组件连接",disabled:"现场记忆已关闭，保持实时跟读",focus:"已离开游戏，暂停记忆与同步"
            ,no_match:"正在聆听，自动匹配记住的旋律",own_delay:"已匹配，正在确认实际出音延迟"
            ,timing:"正在对齐现场节奏",ready:"已匹配可靠的重复片段",storage:"记忆保存异常，实时跟读"}
        f4_memory.blockedReason := reasons.HasKey(fields[17]) ? reasons[fields[17]] : "正在聆听现场旋律"
        f4_memory.status := f4_memory.blockedReason
        if(f4_memory.canSync && f4_memory.sync)
            f4_memory.status := "已匹配 · 同步补偿 " Round(f4_memory.leadMs) " ms"
        else if(!f4_memory.sync && f4_memory.enabled)
            f4_memory.status := "记住现场旋律，保持实时跟读"
        signature := f4_memory.epoch "|" f4_memory.phase "|" fields[17] "|" f4_memory.canSync "|" f4_memory.storedPhrases
        if(signature!=f4_memory.lastDiagnostic)
        {
            log_write("F4 MEMORY state | epoch " f4_memory.epoch " phase " f4_memory.phase
                . " stored " f4_memory.storedPhrases " matched " f4_memory.learnedNotes
                . " canSync " f4_memory.canSync " compensation " Round(f4_memory.leadMs,1)
                . "ms timingError " Round(f4_memory.uncertaintyMs,1) "ms reason " fields[17])
            f4_memory.lastDiagnostic := signature
        }
        f4_memory_dirty()
        return 1
    }
    if(kind="CANCEL")
    {
        if(!RegExMatch(fields[5],"^\d+$"))
            return 0
        id := fields[5]+0
        reason := fields.Length()>=6 ? RegExReplace(fields[6],"[^A-Za-z0-9_-]","") : "remote"
        log_write("F4 TRACE forecastCancel | epoch " f4_memory.epoch " id " id " reason " reason)
        if(!id && fields.Length()>=6 && (fields[6]="gap" || fields[6]="controls"))
        {
            f4_memory.forecast := ""
            f4_memory.ledger := []
            f4_memory.accepted := {}
            f4_memory.anchors := {}
            f4_memory.canSync := 0
            return 1
        }
        if(IsObject(f4_memory.forecast) && (!id || f4_memory.forecast.id=id))
        {
            f4_memory.forecast := ""
            f4_memory.cancelled += 1
        }
        return 1
    }
    if(kind="FORECAST")
    {
        if(fields.Length()<13 || !f4_memory.sync)
            return 0
        for _,index in [5,6,7,8,9,10,11,12]
            if(!f4_memory_number(fields[index]))
                return 0
        id := fields[5]+0, anchor := fields[6]+0, note := fields[7]+0
        target := fields[8]+0, sendAt := fields[9]+0, expires := fields[10]+0
        if(id<1 || id!=Round(id) || id<=f4_memory.lastForecastId || anchor!=Round(anchor)
            || !f4_memory.accepted.HasKey(anchor) || note<0 || note>20 || note!=Round(note)
            || fields[11]+0<0 || fields[11]+0>1000 || fields[12]+0<0
            || expires<nowMs || target-nowMs>2000 || sendAt>expires || expires>target+20
            || target<f4_memory.accepted[anchor].onsetMs+20)
            return 0
        ioi := fields.Length()>=14 && f4_memory_number(fields[14]) && fields[14]+0>0
            ? fields[14]+0 : f4_memory.ioiMs
        f4_memory.lastForecastId := id
        f4_memory.forecast := {id:id,anchor:anchor,note:note,expectedOnsetMs:target-20.0
            ,sendAtMs:sendAt,expiresMs:expires,ioiMs:ioi,windowMs:Min(35.0,ioi*0.2)
            ,phrase:fields[13],receivedMs:nowMs}
        return 1
    }
    if(kind="RENDER")
    {
        if(fields.Length()<10)
            return 0
        for _,index in [5,6,7,8,9,10]
            if(!f4_memory_number(fields[index]))
                return 0
        for _,entry in f4_memory.ledger
        {
            if(entry.id!=fields[5]+0 || entry.note!=fields[7]+0 || entry.resolved
                || Abs(entry.sentMs-(fields[8]+0))>3.0 || fields[6]+0<1 || fields[6]+0>2
                || fields[6]+0!=Round(fields[6]+0) || fields[9]+0<entry.sentMs-2
                || fields[9]+0>entry.sentMs+500 || fields[10]+0<fields[9]+0
                || fields[9]+0>nowMs+5 || fields[10]+0<nowMs
                || (fields[6]+0=1 && fields[10]+0>nowMs+35)
                || (fields[6]+0=2 && fields[10]+0>entry.expectedOnsetMs+140))
                continue
            if(fields[6]+0>entry.stage)
                log_write("F4 TRACE forecastProof | id " entry.id " stage " fields[6] " note " entry.note
                    . " sent " Round(entry.sentMs,3) " ownOnset " fields[9] " validUntil " fields[10])
            entry.stage := Max(entry.stage,fields[6]+0)
            entry.renderOnsetMs := fields[9]+0
            entry.evidenceUntilMs := fields[10]+0
            return 1
        }
    }
    return 0
}

f4_memory_accept_event(sequence,onsetMs,note,nowMs)
{
    global f4_memory
    if(!IsObject(f4_memory) || !f4_memory.active || !f4_memory.focused)
        return
    f4_memory.accepted[sequence] := {onsetMs:onsetMs,note:note,atMs:nowMs}
    expired := []
    for key,item in f4_memory.accepted
        if(nowMs-item.atMs>2000.0)
            expired.Push(key)
    for _,key in expired
    {
        f4_memory.accepted.Delete(key)
        f4_memory.anchors.Delete(key)
    }
}

f4_memory_anchor(sequence,onsetMs,note,nowMs)
{
    global f4_memory
    if(!IsObject(f4_memory) || !f4_memory.active || !f4_memory.focused
        || !f4_memory.accepted.HasKey(sequence))
        return 0
    f4_memory.anchors[sequence] := {onsetMs:onsetMs,note:note,atMs:nowMs}
    f4_memory.latestAnchorSequence := Max(f4_memory.latestAnchorSequence,sequence)
    return 1
}

f4_memory_schedule(nowMs)
{
    global f4_memory, ensemble_io_focus_ok, ensemble_follow_active, ensemble_model_ready
    global ensemble_follow_pending
    if(!IsObject(f4_memory) || !f4_memory.active || !f4_memory.focused
        || !f4_memory.sync || !ensemble_io_focus_ok || !ensemble_follow_active || !ensemble_model_ready)
        return 0
    kept := []
    for _,entry in f4_memory.ledger
    {
        if(nowMs<=entry.expectedOnsetMs+220.0 && !entry.resolved)
            kept.Push(entry)
        else if(!entry.resolved)
            log_write("F4 TRACE forecastCancel | id " entry.id " reason confirmation_timeout stage " entry.stage)
    }
    f4_memory.ledger := kept
    forecast := f4_memory.forecast
    if(!IsObject(forecast))
        return 0
    if(nowMs>forecast.expiresMs)
    {
        log_write("F4 TRACE forecastCancel | id " forecast.id " reason expired now " Round(nowMs,3)
            . " sendAt " Round(forecast.sendAtMs,3) " expires " Round(forecast.expiresMs,3))
        f4_memory.forecast := ""
        f4_memory.cancelled += 1
        return 0
    }
    ; An unconfirmed prediction cannot earn another predicted note. A real
    ; follow decision must first make the anchor usable; queued/soft/rejected
    ; EVENT packets by themselves are not permission to anticipate.
    if(!f4_memory.canSync || kept.Length()>0 || nowMs<forecast.sendAtMs
        || !f4_memory.anchors.HasKey(forecast.anchor)
        || forecast.anchor!=f4_memory.latestAnchorSequence
        || forecast.anchor<=f4_memory.lastPredictionAnchor)
        return 0
    if(IsObject(ensemble_follow_pending) && ensemble_follow_pending.Length()>0)
        return 0
    f4_memory.forecast := ""
    entry := {id:forecast.id,note:forecast.note,expectedOnsetMs:forecast.expectedOnsetMs
        ,windowMs:forecast.windowMs,sentMs:nowMs,stage:0,resolved:0}
    f4_memory.ledger.Push(entry)
    plan := {noteIndices:[forecast.note],durationMs:Max(75.0,Min(520.0,forecast.ioiMs*0.74))
        ,followExact:1,melodyShadow:1,replaceMelody:1,modelSequence:-1000000-forecast.id}
    if(!ensemble_live_io_emit(plan,nowMs))
    {
        log_write("F4 TRACE forecastCancel | id " entry.id " reason output_rejected")
        entry.resolved := 1
        return 0
    }
    log_write("F4 TRACE forecastEmit | id " forecast.id " anchor " forecast.anchor " note " forecast.note
        . " expectedOnset " Round(forecast.expectedOnsetMs,3) " sendAt " Round(forecast.sendAtMs,3)
        . " sent " Round(entry.sentMs,3) " compensation " Round(f4_memory.leadMs,1) "ms stage 0 output_attempt")
    f4_memory.lastPredictionAnchor := forecast.anchor
    f4_memory.emitted += 1
    return 1
}

f4_memory_output_sent(modelSequence,note,sentMs)
{
    global f4_memory
    if(!IsObject(f4_memory) || modelSequence>=-1000000)
        return
    id := -1000000-modelSequence
    for _,entry in f4_memory.ledger
        if(entry.id=id && entry.note=note && !entry.resolved)
            entry.sentMs := sentMs
}

f4_memory_event_decision(ByRef item,note,nowMs)
{
    global f4_memory
    if(!IsObject(f4_memory) || !f4_memory.active || !f4_memory.focused
        || !item.HasKey("modelEvent") || !item.modelEvent)
        return "pass"
    for _,entry in f4_memory.ledger
    {
        if(entry.resolved || nowMs>entry.expectedOnsetMs+220.0
            || Abs(item.onsetMs-entry.expectedOnsetMs)>entry.windowMs)
            continue
        if(entry.note!=note)
        {
            log_write("F4 TRACE forecastFallback | id " entry.id " stage " entry.stage
                . " reason mismatch predicted " entry.note " live " note " onset " Round(item.onsetMs,3))
            entry.resolved := 1
            f4_memory.forecast := ""
            return "pass"
        }
        proofFresh := entry.stage>0 && nowMs<=entry.evidenceUntilMs
        if(proofFresh && entry.stage>=2)
        {
            log_write("F4 TRACE forecastConfirm | id " entry.id " stage 2 note " note
                . " liveOnset " Round(item.onsetMs,3) " expectedOnset " Round(entry.expectedOnsetMs,3)
                . " delta " Round(item.onsetMs-entry.expectedOnsetMs,3) "ms duplicate_output_skipped")
            entry.resolved := 1
            f4_memory.confirmed += 1
            return "confirmed"
        }
        if(proofFresh && entry.stage=1)
        {
            if(!item.HasKey("memoryWaitUntilMs"))
                item.memoryWaitUntilMs := Min(item.expiresMs,entry.evidenceUntilMs,nowMs+30.0)
            if(nowMs<item.memoryWaitUntilMs)
            {
                item.dueMs := Min(item.memoryWaitUntilMs,nowMs+5.0)
                return "wait"
            }
        }
        ; A sent key or failed/expired probe never silences the real EVENT.
        reason := entry.stage=0 ? "unconfirmed_output" : !proofFresh ? "proof_expired" : "probe_timeout"
        log_write("F4 TRACE forecastFallback | id " entry.id " stage " entry.stage " reason " reason
            . " note " note " liveOnset " Round(item.onsetMs,3) " real_event_retained")
        entry.resolved := 1
        return "pass"
    }
    return "pass"
}
