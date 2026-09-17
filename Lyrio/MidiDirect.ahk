; Native MIDI import. The worker returns numeric events, never a TXT score.
midi_direct_init()
{
    global current_score_path, midi_direct_status, midi_direct_detail, midi_direct_current_recipe
    global midi_direct_notes, midi_direct_tempos, midi_direct_meta, midi_direct_job, midi_direct_generation
    global midi_direct_cache_dir, midi_direct_source_hash, midi_direct_recipes
    current_score_path := ""
    midi_direct_status := "idle"
    midi_direct_detail := ""
    midi_direct_current_recipe := ""
    midi_direct_notes := [], midi_direct_tempos := [], midi_direct_meta := {}
    midi_direct_job := "", midi_direct_generation := 0, midi_direct_source_hash := ""
    EnvGet, localData, LOCALAPPDATA
    midi_direct_cache_dir := (localData!="" ? localData : A_Temp) "\Lyrio\midi-cache-v1"
    FileCreateDir, %midi_direct_cache_dir%
    midi_direct_recipes := midi_direct_recipe_list()
}

midi_direct_is_file(path)
{
    return RegExMatch(path, "i)\.(mid|midi)$")
}

midi_direct_recipe_list(game := "")
{
    global current_game
    if(game="")
        game := current_game
    if(game="genshin")
        return "literal_melodylock|original|dense3layer|basic|longnote|longnote_human|longnote_human_v2|restore|literal|literal_melodylock_ensemble|literal_transcription|literal_human|highlight"
    if(game="sky")
        return "sky_melodylock|original|sky_duet|sky_melodylock_human|sky_literal|sky_handpan_melodylock|sky_violin_piano|sky_violin_piano_smooth|sky_violin_piano_interpreted"
    return "yihuan_melodylock|original|yihuan_restore36|yihuan_noki_like|yihuan_midlead36|yihuan_ballad36|yihuan_lowlead36"
}

midi_direct_valid_recipe(recipe, game := "")
{
    return InStr("|" midi_direct_recipe_list(game) "|", "|" recipe "|") > 0
}

midi_direct_default_recipe(game := "")
{
    global current_game
    if(game="")
        game := current_game
    fallback := game="genshin" ? "literal_melodylock" : game="sky" ? "sky_melodylock" : "yihuan_melodylock"
    IniRead, recipe, setting.ini, midi_defaults, %game%, %fallback%
    return midi_direct_valid_recipe(recipe, game) ? recipe : fallback
}

midi_direct_notify(status, detail := "")
{
    global midi_direct_status, midi_direct_detail, midi_direct_recipes, midi_direct_current_recipe
    midi_direct_status := status, midi_direct_detail := detail
    midi_direct_recipes := midi_direct_recipe_list()
    if(IsFunc("desktop_midi_state"))
        Func("desktop_midi_state").Call(status, detail, midi_direct_recipes, midi_direct_current_recipe)
    if(detail!="")
        statubar_txt(detail)
}

midi_direct_hash(path, text := "", isText := 0)
{
    hProvider := 0, hHash := 0, result := ""
    if(!DllCall("advapi32\CryptAcquireContextW", "PtrP", hProvider, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000))
        return ""
    if(DllCall("advapi32\CryptCreateHash", "Ptr", hProvider, "UInt", 0x800c, "Ptr", 0, "UInt", 0, "PtrP", hHash))
    {
        ok := 1
        if(isText)
        {
            size := StrPut(text, "UTF-8") - 1
            VarSetCapacity(buffer, size + 1, 0)
            StrPut(text, &buffer, size + 1, "UTF-8")
            ok := DllCall("advapi32\CryptHashData", "Ptr", hHash, "Ptr", &buffer, "UInt", size, "UInt", 0)
        }
        else
        {
            file := FileOpen(path, "r")
            if(!IsObject(file))
                ok := 0
            else
            {
                VarSetCapacity(buffer, 65536, 0)
                while(bytes := file.RawRead(buffer, 65536))
                    if(!DllCall("advapi32\CryptHashData", "Ptr", hHash, "Ptr", &buffer, "UInt", bytes, "UInt", 0))
                    {
                        ok := 0
                        break
                    }
                file.Close()
            }
        }
        size := 32
        VarSetCapacity(digest, size, 0)
        if(ok && DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", 2, "Ptr", &digest, "UIntP", size, "UInt", 0))
            Loop, %size%
                result .= Format("{:02x}", NumGet(digest, A_Index-1, "UChar"))
        DllCall("advapi32\CryptDestroyHash", "Ptr", hHash)
    }
    DllCall("advapi32\CryptReleaseContext", "Ptr", hProvider, "UInt", 0)
    return result
}

midi_direct_engine()
{
    for _, engine in [A_ScriptDir "\midi_runtime\LyrioMidiEngine.exe", A_ScriptDir "\LyrioMidiEngine.exe"]
        if(FileExist(engine))
            return {"command":midi_q(engine), "path":engine}
    for _, script in [A_ScriptDir "\tools\lyrio_midi_prepare.py", A_ScriptDir "\..\tools\lyrio_midi_prepare.py"]
        if(FileExist(script))
            return {"command":"python -X utf8 " midi_q(script), "path":script}
    return ""
}

midi_worker_launch(command, workdir := "")
{
    if(workdir="")
        workdir := A_ScriptDir
    siSize := A_PtrSize=8 ? 104 : 68
    VarSetCapacity(si,siSize,0), NumPut(siSize,si,0,"UInt")
    VarSetCapacity(pi,A_PtrSize=8 ? 24 : 16,0)
    VarSetCapacity(commandLine,(StrLen(command)+1)*2,0)
    StrPut(command,&commandLine,"UTF-16")
    if(!DllCall("CreateProcessW","Ptr",0,"Ptr",&commandLine,"Ptr",0,"Ptr",0,"Int",0
        ,"UInt",0x08000000,"Ptr",0,"WStr",workdir,"Ptr",&si,"Ptr",&pi))
        return ""
    DllCall("CloseHandle","Ptr",NumGet(pi,A_PtrSize,"Ptr"))
    return {pid:NumGet(pi,A_PtrSize*2,"UInt"),handle:NumGet(pi,0,"Ptr")}
}

midi_worker_close(job, terminate := 0)
{
    if(!IsObject(job) || !job.handle)
        return
    handle := job.handle, job.handle := 0
    if(terminate)
    {
        if(!DllCall("GetExitCodeProcess","Ptr",handle,"UIntP",exitCode) || exitCode=259)
        {
            DllCall("TerminateProcess","Ptr",handle,"UInt",3)
            DllCall("WaitForSingleObject","Ptr",handle,"UInt",250)
        }
    }
    DllCall("CloseHandle","Ptr",handle)
}

midi_direct_cleanup(job)
{
    if(!IsObject(job))
        return
    for _,key in ["status","cancel","export","output"]
    {
        path := job[key]
        if(path!="")
        {
            try
            FileDelete, %path%
            catch cleanupError
                continue
        }
    }
}

midi_direct_cancel(clearSource := 0)
{
    global midi_direct_job, midi_direct_generation, midi_direct_status
    global midi_direct_notes, midi_direct_tempos, midi_direct_meta, midi_direct_source_hash
    previousCritical := A_IsCritical
    Critical, On
    try
    {
    ++midi_direct_generation
    SetTimer, midi_direct_tick, Off
    if(IsObject(midi_direct_job))
    {
        job := midi_direct_job, midi_direct_job := ""
        cancelPath := job.cancel
        try
        FileAppend, cancel, %cancelPath%, UTF-8
        catch cancelSignalError
        {
            ; The exact process handle still provides cancellation if IO failed.
        }
        midi_worker_close(job,1)
        midi_direct_cleanup(job)
        midi_direct_notify("cancelled", "MIDI 准备已取消，可重新准备。")
    }
    if(clearSource)
    {
        midi_direct_notes := [], midi_direct_tempos := [], midi_direct_meta := {}
        midi_direct_source_hash := ""
        midi_direct_notify("idle")
    }
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
}

midi_direct_open(path)
{
    global current_score_path, sheet_mode, sheet_content, plain_content, hEdit1, current_game
    global midi_direct_source_hash, midi_direct_current_recipe, genshin_play_array, Notes
    global playback_seek_ms, playback_pending_seek_ms, playback_total_ms
    FileGetSize, bytes, %path%
    if(bytes>67108864 || bytes<14)
    {
        statubar_txt("MIDI 文件为空、损坏或超过 64 MB。")
        return 0
    }
    sourceHash := midi_direct_hash(path)
    if(sourceHash="")
    {
        statubar_txt("无法读取 MIDI 文件。")
        return 0
    }
    midi_direct_cancel(1)
    current_score_path := path, sheet_mode := "midi", sheet_content := "", plain_content := ""
    midi_direct_source_hash := sourceHash
    choiceKey := sourceHash "_" current_game
    fallback := midi_direct_default_recipe()
    IniRead, recipe, setting.ini, midi_choices, %choiceKey%, %fallback%
    midi_direct_current_recipe := midi_direct_valid_recipe(recipe) ? recipe : fallback
    genshin_play_array := []
    Notes.Reset()
    playback_seek_ms := 0, playback_pending_seek_ms := 0, playback_total_ms := 0
    score_speed_reset()
    voice_reset_for_new_score()
    GuiControl, main:+ReadOnly, editer
    ControlSetText,,, ahk_id %hEdit1%
    if(IsFunc("desktop_song_loaded"))
        Func("desktop_song_loaded").Call(path)
    SplitPath, path,,,, title
    game_hud_set_song(title)
    return midi_direct_start()
}

midi_direct_start(force := 0, exportScore := 0)
{
    global current_score_path, current_game, midi_direct_source_hash, midi_direct_current_recipe
    global midi_direct_job, midi_direct_generation, midi_direct_cache_dir
    midi_direct_cancel()
    generation := midi_direct_generation
    ; A cache hit still needs time to build its detached playback structures.
    ; Block F9 while that work runs, just as during an external preparation.
    midi_direct_notify("preparing", exportScore ? "正在准备加密导出内容…" : "正在载入 MIDI 演奏数据…")
    latestHash := midi_direct_hash(current_score_path)
    if(generation!=midi_direct_generation)
        return 0
    if(latestHash="" || latestHash!=midi_direct_source_hash)
    {
        midi_direct_notify("failed", "MIDI 文件已改变或无法读取，请使用 File 重新打开。")
        return 0
    }
    engine := midi_direct_engine()
    if(!IsObject(engine))
    {
        midi_direct_notify("failed", "找不到 MIDI 播放引擎，请使用完整软件包。")
        return 0
    }
    FileGetTime, engineTime, % engine.path, M
    FileGetSize, engineSize, % engine.path
    stamp := "events-v1|" engineTime "|" engineSize
    SplitPath, % engine.path,, engineDir, engineExt
    if(engineExt="py")
    {
        Loop, Files, %engineDir%\*.py, F
            stamp .= "|" A_LoopFileName ":" A_LoopFileTimeModified ":" A_LoopFileSize
    }
    key := midi_direct_hash("", midi_direct_source_hash "|" current_game "|" midi_direct_current_recipe "|" stamp, 1)
    cachePath := midi_direct_cache_dir "\" key ".events"
    if(generation!=midi_direct_generation)
        return 0
    if(!force && !exportScore && FileExist(cachePath) && midi_direct_read_events(cachePath,generation))
    {
        applied := midi_direct_apply_events(generation,1)
        if(!applied)
        {
            previousCritical := A_IsCritical
            Critical, On
            try
            {
                if(generation=midi_direct_generation)
                    midi_direct_notify("failed","演奏参数已改变，请重新准备。")
            }
            finally
                Critical, % previousCritical ? previousCritical : "Off"
        }
        return applied
    }
    if(generation!=midi_direct_generation)
        return 0
    token := key "_" DllCall("GetCurrentProcessId") "_" midi_direct_generation "_" A_TickCount
    outputPath := midi_direct_cache_dir "\" token ".events"
    statusPath := midi_direct_cache_dir "\" token ".status"
    cancelPath := midi_direct_cache_dir "\" token ".cancel"
    exportPath := exportScore ? midi_direct_cache_dir "\" token ".txt" : ""
    command := engine.command " " midi_q(current_score_path) " --target " current_game
        . " --recipe " midi_direct_current_recipe " --output " midi_q(outputPath)
        . " --status-file " midi_q(statusPath) " --cancel-file " midi_q(cancelPath)
    if(exportScore)
        command .= " --export-txt " midi_q(exportPath)
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        if(generation!=midi_direct_generation)
            return 0
        worker := midi_worker_launch(command)
        if(!IsObject(worker))
        {
            midi_direct_notify("failed", "无法启动 MIDI 引擎，请检查完整软件包。")
            return 0
        }
        ; Cancellation must never fall between process creation and publishing
        ; its owned handle, or a new worker could overwrite an untracked one.
        midi_direct_job := {"generation":generation, "pid":worker.pid, "handle":worker.handle
            , "output":outputPath, "status":statusPath, "cancel":cancelPath, "export":exportPath
            , "cache":cachePath, "source":current_score_path, "game":current_game, "recipe":midi_direct_current_recipe}
        midi_direct_notify("preparing", exportScore ? "正在准备加密导出内容…" : "正在读取 MIDI 并应用演奏方案…")
        SetTimer, midi_direct_tick, 150
        return 1
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
}

midi_direct_poll()
{
    global midi_direct_job, midi_direct_generation, current_score_path, current_game, midi_direct_current_recipe
    global midi_direct_source_hash
    if(!IsObject(midi_direct_job))
        return
    job := midi_direct_job
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        if(job!=midi_direct_job)
            return
        if(job.generation!=midi_direct_generation)
        {
            SetTimer, midi_direct_tick, Off
            midi_direct_job := ""
            midi_worker_close(job,1)
            midi_direct_cleanup(job)
            return
        }
        ; Read final status only after the worker has exited. Otherwise it can
        ; finish between the status read and exit check, leaving a working row.
        if(job.handle && DllCall("GetExitCodeProcess","Ptr",job.handle,"UIntP",exitCode) && exitCode=259)
            return
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
    ; File reads may yield to File/cancel/new-job events. Inspect them before
    ; entering the short section that owns and releases this exact handle.
    values := {}
    FileRead, statusText, % job.status
    Loop, Parse, statusText, `n, `r
    {
        position := InStr(A_LoopField, "=")
        if(position)
            values[Trim(SubStr(A_LoopField,1,position-1))] := Trim(SubStr(A_LoopField,position+1))
    }
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        if(job!=midi_direct_job)
            return
        stale := job.generation!=midi_direct_generation || job.source!=current_score_path
            || job.game!=current_game || job.recipe!=midi_direct_current_recipe
        failed := !job.handle || !DllCall("GetExitCodeProcess","Ptr",job.handle,"UIntP",exitCode)
        if(!stale && !failed && exitCode=259)
            return
        SetTimer, midi_direct_tick, Off
        midi_direct_job := ""
        midi_worker_close(job,stale || failed)
        if(failed && !stale)
            midi_direct_notify("failed","无法确认 MIDI 引擎状态，请重试。")
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
    if(stale || failed || job.generation!=midi_direct_generation)
    {
        midi_direct_cleanup(job)
        return
    }
    accepted := exitCode=0 && values.status="ready" && values.recipe=job.recipe && values.output=job.output
        && midi_direct_hash(current_score_path)=midi_direct_source_hash && midi_direct_read_events(job.output,job.generation)
    if(job.generation!=midi_direct_generation)
    {
        midi_direct_cleanup(job)
        return
    }
    if(accepted)
    {
        FileCopy, % job.output, % job.cache, 1
        if(!midi_direct_apply_events(job.generation,1))
        {
            previousCritical := A_IsCritical
            Critical, On
            try
            {
                if(job.generation=midi_direct_generation)
                    midi_direct_notify("failed","演奏参数已改变，请重新准备。")
            }
            finally
                Critical, % previousCritical ? previousCritical : "Off"
            midi_direct_cleanup(job)
            return
        }
        if(job.export!="")
        {
            FileRead, exportText, % job.export
            exportReadFailed := ErrorLevel
            previousCritical := A_IsCritical
            Critical, On
            try
            {
                if(job.generation=midi_direct_generation)
                {
                    if(!exportReadFailed && exportText!="" && IsFunc("desktop_midi_export_ready"))
                        Func("desktop_midi_export_ready").Call(exportText)
                    else
                        statubar_txt("导出内容读取失败，请重试。")
                }
            }
            finally
                Critical, % previousCritical ? previousCritical : "Off"
        }
    }
    else
    {
        previousCritical := A_IsCritical
        Critical, On
        try
        {
            if(job.generation=midi_direct_generation)
                midi_direct_notify(values.status="cancelled" ? "cancelled" : "failed", values.error!="" ? values.error : "MIDI 准备失败，请重试或选择其他方案。")
        }
        finally
            Critical, % previousCritical ? previousCritical : "Off"
    }
    midi_direct_cleanup(job)
}

midi_direct_number(value, integer := 0)
{
    return RegExMatch(value, integer ? "^\d+$" : "^\d+(?:\.\d+)?(?:[eE][+-]?\d+)?$")
}

midi_direct_pitch_allowed(pitch, target, layout)
{
    if(target="other")
        return pitch>=0 && pitch<=127
    if(target="yihuan")
        return pitch>=48 && pitch<=83
    low := target="genshin" ? 48 : 60
    high := target="genshin" ? 83 : layout="sky_handpan8" ? 72 : 84
    return pitch>=low && pitch<=high && InStr("|0|2|4|5|7|9|11|","|" Mod(pitch,12) "|")
}

midi_direct_read_events(path, expectedGeneration := -1)
{
    global midi_direct_notes, midi_direct_tempos, midi_direct_meta, midi_direct_source_hash
    global midi_direct_current_recipe, current_game, midi_direct_generation
    generation := midi_direct_generation
    if(expectedGeneration>=0 && expectedGeneration!=generation)
        return 0
    FileGetSize, size, %path%
    if(ErrorLevel || size>67108864 || size<16)
        return 0
    FileRead, text, %path%
    if(ErrorLevel)
        return 0
    notes := [], tempos := [], meta := {}, maxEnd := 0, lastStart := -1, lastTempo := -1, phase := 0
    Loop, Parse, text, `n, `r
    {
        if(A_Index=1)
        {
            if(A_LoopField!="LYRIO_EVENTS`t1" && A_LoopField!="DOMISO_EVENTS`t1")
                return 0
            continue
        }
        if(A_LoopField="" && A_Index>1)
            continue
        columns := StrSplit(A_LoopField, "`t")
        if(columns[1]="META" && columns.Length()=3)
        {
            if(phase || meta.HasKey(columns[2]) || columns[2]="" || columns[3]="")
                return 0
            meta[columns[2]] := columns[3]
        }
        else if(columns[1]="NOTE" && columns.Length()=6)
        {
            phase := 2
            if(!midi_direct_number(columns[2]) || !midi_direct_number(columns[3]) || !midi_direct_number(columns[4],1) || !midi_direct_number(columns[5],1))
                return 0
            start := columns[2]+0, end := columns[3]+0, pitch := columns[4]+0, velocity := columns[5]+0
            if(start<0 || start<lastStart || end<=start || end>86400000 || pitch<0 || pitch>127 || velocity<1 || velocity>127 || !RegExMatch(columns[6], "^[ABC]$"))
                return 0
            if(!midi_direct_pitch_allowed(pitch,meta.target,meta.layout))
                return 0
            notes.Push({"start":start,"end":end,"pitch":pitch,"velocity":velocity,"voice":columns[6]})
            if(notes.Length()>500000)
                return 0
            lastStart := start, maxEnd := Max(maxEnd,end)
        }
        else if(columns[1]="TEMPO" && columns.Length()=3)
        {
            if(phase>1 || !midi_direct_number(columns[2]) || !midi_direct_number(columns[3]))
                return 0
            phase := 1
            if(columns[2]+0<0 || columns[2]+0<=lastTempo || columns[2]+0>86400000 || columns[3]+0<=0 || columns[3]+0>60000000)
                return 0
            lastTempo := columns[2]+0
            tempos.Push({"delay":columns[2]+0,"beatMs":60000/(columns[3]+0)})
        }
        else
            return 0
    }
    for _,key in ["duration_ms","bpm","note_count","event_count","recipe","profile","target","layout","source","source_path","source_hash","engine_version"]
        if(!meta.HasKey(key))
            return 0
    if(!notes.Length() || !tempos.Length() || tempos[1].delay!=0 || meta.source_hash!=midi_direct_source_hash || meta.recipe!=midi_direct_current_recipe || meta.target!=current_game || meta.engine_version!="1.0.0")
        return 0
    if(!midi_direct_number(meta.duration_ms) || meta.duration_ms+0<maxEnd || meta.duration_ms+0>86400000 || lastTempo>meta.duration_ms+0
        || !midi_direct_number(meta.bpm) || meta.bpm+0<=0 || meta.bpm+0>60000000
        || !midi_direct_number(meta.note_count,1) || meta.note_count+0!=notes.Length()
        || !midi_direct_number(meta.event_count,1) || meta.event_count+0!=notes.Length())
        return 0
    if(meta.layout!=current_game && !(current_game="sky" && meta.recipe="sky_handpan_melodylock" && meta.layout="sky_handpan8"))
        return 0
    if(generation!=midi_direct_generation)
        return 0
    midi_direct_notes := notes, midi_direct_tempos := tempos, midi_direct_meta := meta
    return 1
}

midi_direct_ready_text()
{
    global midi_direct_meta
    return midi_direct_meta.layout="sky_handpan8" ? "MIDI 已就绪，请在光遇选择手碟，按 F9 演奏。" : "MIDI 已就绪，按 F9 开始演奏。"
}

midi_direct_apply_events(expectedGeneration := -1, notifyReady := 0)
{
    global Notes, genshin_play_array, genshin_play_report, genshin_note_map, beat_time_markers
    global midi_direct_notes, midi_direct_tempos, midi_direct_meta, voice_marker_present
    global yihuan_play_time_scale, instrument_select, _Instrument, total_beats, genshin_delay
    global playback_total_ms, playback_seek_ms, playback_pending_seek_ms, current_game
    global midi_direct_generation, current_score_path, midi_direct_current_recipe
    global voice_count_a, voice_count_b, voice_count_c, voice_count_u, voice_current_mask
    global midi_direct_apply_stage_ms, midi_direct_apply_commit_ms
    global ensemble_score_events, ensemble_score_groups, ensemble_score_anchors, ensemble_score_frames
    global ensemble_score_tempo_markers, ensemble_score_prediction_groups, ensemble_score_prediction_role
    global ensemble_score_ready, ensemble_score_duration_ms, ensemble_score_total_beats, ensemble_score_snapshot_version
    generation := expectedGeneration<0 ? midi_direct_generation : expectedGeneration
    if(generation!=midi_direct_generation)
        return 0
    ; Build detached structures while File/recipe/cancel events stay responsive.
    started := A_TickCount, source := current_score_path, game := current_game
    recipe := midi_direct_current_recipe, sourceNotes := midi_direct_notes, sourceMeta := midi_direct_meta
    sourceTempos := midi_direct_tempos.Clone()
    noteMap := sourceMeta.layout="sky_handpan8" ? load_sky_handpan_note_map() : game_profile_note_map(game)
    instrument := Max(0,Min(127,instrument_select-1))
    scale := yihuan_play_time_scale>0 ? yihuan_play_time_scale : 1
    timeline := {}, timeline[0] := [{"Type":"Instrument","Sound":instrument}]
    gameEvents := [], counts := {"A":0,"B":0,"C":0}, maximum := 0
    for index,note in sourceNotes
    {
        if(Mod(index,256)=0 && generation!=midi_direct_generation)
            return 0
        mask := note.voice="A" ? 1 : note.voice="B" ? 2 : 4
        counts[note.voice] += 1
        start := Round(note.start*scale), finish := Max(start+1,Round(note.end*scale))
        if(!timeline.HasKey(start))
            timeline[start] := []
        if(!timeline.HasKey(finish))
            timeline[finish] := []
        timeline[start].Push({"Type":"NoteOn","Index":note.pitch,"Velocity":note.velocity})
        timeline[finish].Push({"Type":"NoteOff","Index":note.pitch,"Velocity":60})
        maximum := Max(maximum,finish)
        if(noteMap.HasKey(note.pitch))
            gameEvents.Push({"delay":Round(note.start),"time":Max(1,Round(note.end)-Round(note.start))
                ,"note":noteMap[note.pitch],"pitch":note.pitch,"voiceMask":mask})
    }
    ; Validated source rows are already sorted by start. Rounding keeps order.
    preparedCounts := {"notes":sourceNotes.Length(),"playable":gameEvents.Length()}
    report := optimize_genshin_play_array(gameEvents)
    duration := Max(maximum,Round((sourceMeta.duration_ms+0)*scale))
    playbackDuration := duration
    for _,event in gameEvents
        playbackDuration := Max(playbackDuration,Round(event.delay+event.time))
    if(!sourceTempos.Length())
        sourceTempos.Push({"delay":0,"beatMs":500})
    midi_direct_apply_stage_ms := A_TickCount-started
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        if(generation!=midi_direct_generation || source!=current_score_path || game!=current_game
            || recipe!=midi_direct_current_recipe || scale!=(yihuan_play_time_scale>0 ? yihuan_play_time_scale : 1)
            || instrument!=Max(0,Min(127,instrument_select-1)))
            return 0
        committed := A_TickCount
        ; Retain old objects until after Critical ends, so their release stays interruptible.
        retired := [Notes.Timeline,Notes.Sequence,Notes.SequenceOffsets,genshin_play_array
            ,ensemble_score_events,ensemble_score_groups,ensemble_score_anchors,ensemble_score_frames
            ,ensemble_score_tempo_markers,ensemble_score_prediction_groups]
        ; Preserve the real device and timer callback; replace only score data.
        Notes.Reset()
        Notes.Timeline := timeline, Notes.Offset := duration, Notes.total_beats := 0
        genshin_note_map := noteMap, _Instrument := instrument
        genshin_play_array := gameEvents, genshin_play_report := report, beat_time_markers := sourceTempos
        voice_current_mask := 8, voice_marker_present := 1, voice_count_u := 0
        voice_count_a := counts.A, voice_count_b := counts.B, voice_count_c := counts.C
        voice_resolve_finalize()
        struggle_reset_runtime(1)
        ; F4 piano always refreshes its guide before starting. Defer this costly
        ; work until then, and invalidate every guide derived from the old song.
        ensemble_score_ready := 0, ensemble_score_prediction_role := ""
        ensemble_score_events := [], ensemble_score_groups := [], ensemble_score_anchors := []
        ensemble_score_frames := [], ensemble_score_tempo_markers := [], ensemble_score_prediction_groups := []
        ensemble_score_duration_ms := 0, ensemble_score_total_beats := 0
        ensemble_score_snapshot_version += 1
        playback_total_ms := playbackDuration
        playback_seek_ms := Min(playback_seek_ms,playback_total_ms)
        playback_pending_seek_ms := playback_seek_ms
        playback_update_labels(playback_seek_ms,1)
        analyseNotes(Notes,preparedCounts)
        if(notifyReady)
            midi_direct_notify("ready",midi_direct_ready_text())
        midi_direct_apply_commit_ms := A_TickCount-committed
        return 1
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
}

midi_direct_select_recipe(recipe)
{
    global sheet_mode, midi_direct_current_recipe, midi_direct_source_hash, current_game
    if(sheet_mode!="midi" || !midi_direct_valid_recipe(recipe) || score_busy_for_load())
        return 0
    midi_direct_current_recipe := recipe
    choiceKey := midi_direct_source_hash "_" current_game
    IniWrite, %recipe%, setting.ini, midi_choices, %choiceKey%
    return midi_direct_start()
}

midi_direct_set_default_recipe(recipe := "")
{
    global midi_direct_current_recipe, current_game
    if(recipe="")
        recipe := midi_direct_current_recipe
    if(!midi_direct_valid_recipe(recipe))
        return 0
    IniWrite, %recipe%, setting.ini, midi_defaults, %current_game%
    return 1
}

midi_direct_game_changed()
{
    global current_game, midi_direct_source_hash, midi_direct_current_recipe, sheet_mode
    if(sheet_mode!="midi")
        return
    fallback := midi_direct_default_recipe()
    choiceKey := midi_direct_source_hash "_" current_game
    IniRead, recipe, setting.ini, midi_choices, %choiceKey%, %fallback%
    midi_direct_current_recipe := midi_direct_valid_recipe(recipe) ? recipe : fallback
    midi_direct_start()
}

midi_direct_retry()
{
    global sheet_mode
    if(sheet_mode="midi" && !score_busy_for_load())
        return midi_direct_start(1)
}

midi_direct_export_for_encryption()
{
    global sheet_mode, midi_direct_status, midi_direct_current_recipe
    if(midi_direct_current_recipe="original")
    {
        statubar_txt("原始 MIDI 方案无法无损导出 TXT / DMS，请先选择一个编排方案。")
        return 0
    }
    if(sheet_mode="midi" && midi_direct_status="ready" && !score_busy_for_load())
        return midi_direct_start(0,1)
}

midi_direct_tick:
midi_direct_poll()
Return
