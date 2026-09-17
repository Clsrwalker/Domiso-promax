; Web frontend snapshot. Reads the existing native model; never resolves a score.
; Scalars serialize as strings so the frontend explicitly converts numbers/bools.
web_ui_state()
{
    global web_ui, desktop, version, current_game, sheet_mode, current_score_path
    global isBtn1Playing, isBtn1Paused, isBtn2Playing, isBtn2Paused, ensemble_active, playback_resolving
    global score_output_muted, voice_active_mode, voice_pending_mode, voice_target_mode
    global struggle_enabled, chord_humanize_enabled, game_hud, yihuan_play_speed_percent, _Instrument
    global playback_total_ms, playback_seek_ms, live_playhead_ms, genshin_pause_offset, Notes
    global midi_direct_status, midi_direct_detail, midi_direct_current_recipe, midi_direct_recipes
    global midi_convert_running, hMidiConvertGui, startup_music, autoUpdate, global_mode, nonAdmin, logLevel
    global Instruments

    busy := !!(isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused || ensemble_active)
    preparing := !!(playback_resolving || (sheet_mode="midi" && midi_direct_status="preparing"))
    path := current_score_path!="" ? current_score_path : desktop.currentPath
    SplitPath, path, filename,,, title
    format := ""
    SplitPath, path,,, extension
    StringUpper, format, extension
    if(format="MID" || format="MIDI" || sheet_mode="midi")
        format := "MIDI"
    else if(sheet_mode="cipher")
        format := "DMS"
    else if(format="")
        format := "TXT"
    if(title="")
        title := "当前演奏"
    ; editer contains only public text for DMS. Never inspect sheet_content.
    editorText := web_ui_control("main","editer")
    duration := Max(0,playback_total_ms+0), elapsed := playback_seek_ms+0
    if(isBtn1Playing)
        elapsed := live_playhead_ms+0
    else if(isBtn1Paused)
        elapsed := genshin_pause_offset+0
    else if(isBtn2Playing && IsObject(Notes))
        elapsed := Notes.GetPosition()
    elapsed := Max(0,Min(duration,Round(elapsed)))
    voice := voice_pending_mode!="" ? voice_pending_mode : voice_active_mode
    instrument := web_ui_control("main","instrument_select",_Instrument+1)+0
    instrument := Max(0,Min(127,instrument-1))
    speed := web_ui_control("main","score_speed_input",yihuan_play_speed_percent)
    followInstrument := web_ui_control("main","ensemble_select",1)+0
    if(followInstrument<1 || followInstrument>5)
        followInstrument := 1
    status := web_ui_status_text(web_ui_control("main","desktopStatus"))

    state := {version:version,compiled:!!A_IsCompiled,page:web_ui.page,game:current_game
        ,busy:busy,preparing:preparing,status:status,uiClient:web_ui.uiClient,uiSequence:web_ui.uiSequence+0}
    state.song := {path:path,title:title,format:format,text:editorText,readOnly:sheet_mode!="normal"
        ,duration:duration,elapsed:elapsed,status:web_ui_control("main","playerState")}
    playbackMode := isBtn1Playing || isBtn1Paused ? "game" : isBtn2Playing || isBtn2Paused ? "listen" : web_ui.mode
    state.playback := {playing:!!(isBtn1Playing || isBtn2Playing),paused:!!(isBtn1Paused || isBtn2Paused),mode:playbackMode}
    state.options := {mute:!!score_output_muted,voiceEnabled:voice!="" && voice!="full",voiceTarget:voice_target_mode
        ,human:!!struggle_enabled,chord:!!chord_humanize_enabled,hud:!!game_hud.enabled,follow:!!ensemble_active
        ,speed:speed,instrument:instrument,followInstrument:followInstrument}
    state.f4Calibration := IsFunc("f4_calibration_state") ? Func("f4_calibration_state").Call()
        : {ownInstrument:"HarmonicKey",jointEnabled:0,jointAvailable:0,status:"当前组件不支持声音校准。"
            ,busy:0,progress:"",profileName:"",canVerify:0,reportPath:""}
    state.busy := busy || !!state.f4Calibration.busy
    state.f4Memory := f4_memory_state()
    state.instruments := web_ui_instruments()
    state.midi := {status:midi_direct_status,detail:midi_direct_detail,recipe:midi_direct_current_recipe
        ,recipes:web_ui_split_array(midi_direct_recipes,"|")}

    rows := web_ui_array(), recent := web_ui_array()
    total := IsObject(desktop.visible) ? desktop.visible.Length() : 0
    pages := Max(1,Ceil(total/10)), page := Max(1,Min(pages,desktop.pageNo+0)), offset := (page-1)*10
    Loop, % Min(10,Max(0,total-offset))
    {
        row := desktop.visible[offset+A_Index]
        rows.Push({path:row.path,name:row.name,ext:row.ext,game:row.game,midi:!!row.midi
            ,exists:web_ui_file_exists(row.path),key:row.key})
    }
    if(IsObject(desktop.recent))
        for index,row in desktop.recent
        {
            if(index>4)
                break
            SplitPath, % row.path,,,, recentName
            recent.Push({path:row.path,name:recentName})
        }
    filter := ["all","genshin","sky","yihuan"][desktop.gameFilter]
    sort := ["recent","name","type"][desktop.sort]
    state.library := {rows:rows,recent:recent,page:page,pages:pages,total:total,query:desktop.query
        ,gameFilter:filter!="" ? filter : "all",sort:sort!="" ? sort : "recent"}

    targetIndex := hMidiConvertGui ? web_ui_control("midi","midi_convert_target_index",1)+0 : 1
    target := ["genshin","sky","yihuan","all","other"][targetIndex]
    exportFile := hMidiConvertGui ? web_ui_control("midi","midi_convert_file") : ""
    outDir := hMidiConvertGui ? web_ui_control("midi","midi_convert_out_dir") : ""
    ; Missing legacy INI values use AHK's ERROR sentinel; never display it as a path.
    if(exportFile="ERROR")
        exportFile := ""
    if(outDir="ERROR")
        outDir := ""
    state.export := {file:exportFile,target:target!="" ? target : "genshin"
        ,recipe:hMidiConvertGui ? web_ui_control("midi","midi_convert_recipe") : ""
        ,recipes:hMidiConvertGui ? web_ui_control_items("midi","midi_convert_recipe") : web_ui_array()
        ,outDir:outDir,running:!!midi_convert_running
        ,status:hMidiConvertGui ? web_ui_control("midi","midi_convert_status") : ""
        ,results:hMidiConvertGui ? web_ui_control_items("midi","midi_convert_results") : web_ui_array()
        ,log:hMidiConvertGui ? web_ui_control("midi","midi_convert_log") : ""
        ,selected:hMidiConvertGui ? web_ui_control("midi","midi_convert_results") : ""}
    state.encryption := {publicText:web_ui_control("main","encryptionPublic")
        ,score:sheet_mode="cipher" ? "" : web_ui_control("main","encryptionScore")}
    draft := IsObject(web_ui.preferences) ? web_ui.preferences : {}
    state.preferences := {startup:draft.HasKey("startup") ? draft.startup : startup_music
        ,updates:draft.HasKey("updates") ? draft.updates : autoUpdate
        ,global:draft.HasKey("global") ? draft.global : global_mode
        ,nonadmin:draft.HasKey("nonadmin") ? draft.nonadmin : nonAdmin
        ,log:draft.HasKey("log") ? draft.log : logLevel}
    return state
}

web_ui_status_text(text)
{
    global voice_active_mode,voice_pending_mode,voice_target_mode,score_output_muted
    global struggle_enabled,chord_humanize_enabled,current_game
    mode := voice_pending_mode!="" ? voice_pending_mode : voice_active_mode
    target := voice_target_mode="melody" ? "主旋律 A" : voice_target_mode="harmony" ? "和声 B" : voice_target_mode="bass" ? "低音 C" : "伴奏 B+C"
    if(SubStr(text,1,7)="Voice: ")
        return mode="full" ? "分声部已关闭 · 完整演奏" : "分声部已开启 · " target
    if(SubStr(text,1,14)="Voice target: ")
        return "目标声部 · " target
    if(SubStr(text,1,7)="Output ")
        return score_output_muted ? "输出已静音 · 播放进度继续" : "游戏输出已开启"
    if(SubStr(text,1,11)="Human Play:")
        return struggle_enabled ? "真人演奏已开启" : "真人演奏已关闭"
    if(SubStr(text,1,11)="Human Chord")
        return chord_humanize_enabled ? "和弦人性化已开启" : "和弦人性化已关闭"
    if(SubStr(text,1,6)="Game: ")
        return "当前游戏 · " (current_game="genshin" ? "原神" : current_game="sky" ? "光遇" : "异环")
    return text
}

web_ui_control(guiName,name,fallback := "")
{
    ; GuiControlGet throws instead of setting ErrorLevel inside the caller's
    ; try block. A closing hidden dialog must not abort the whole snapshot.
    try
    {
        GuiControlGet, handle, % guiName ":Hwnd", %name%
        if(ErrorLevel || !handle)
            return fallback
        GuiControlGet, value, % guiName ":", %name%
        return ErrorLevel ? fallback : value
    }
    catch missingControl
        return fallback
}

web_ui_control_items(guiName,name)
{
    result := web_ui_array()
    try
    {
        GuiControlGet, handle, % guiName ":Hwnd", %name%
        if(ErrorLevel || !handle)
            return result
        ControlGet, items, List,,, ahk_id %handle%
        if(!ErrorLevel)
            Loop, Parse, items, `n, `r
                result.Push(A_LoopField)
    }
    catch missingControl
        return result
    return result
}

web_ui_file_exists(path)
{
    static cache := {}
    now := A_TickCount, item := cache[path]
    if(!IsObject(item) || now-item.tick>1000 || now<item.tick)
    {
        item := {tick:now,exists:!!FileExist(path)}
        cache[path] := item
    }
    return item.exists
}

web_ui_instruments()
{
    global Instruments
    static cached := ""
    if(IsObject(cached))
        return cached
    cached := web_ui_array()
    Loop, Parse, Instruments, `n, `r
    {
        name := Trim(StrReplace(A_LoopField,"|"," · "))
        if(name!="")
            cached.Push(name)
        if(cached.Length()=128)
            break
    }
    ; The production source provides all 128 names; keep the schema complete
    ; during the short initialization interval if state is requested earlier.
    while(cached.Length()<128)
        cached.Push("音色 " cached.Length()+1)
    return cached
}

web_ui_split_array(value,delimiter := "|")
{
    result := web_ui_array()
    if(IsObject(value))
    {
        for _,item in value
            result.Push(item)
        return result
    }
    if(value="")
        return result
    for _,item in StrSplit(value,delimiter)
        if(item!="")
            result.Push(item)
    return result
}

web_ui_array()
{
    static arrayBase := {__web_state_array:1}
    result := []
    result.base := arrayBase
    return result
}

web_ui_json(value)
{
    if(!IsObject(value))
        return web_ui_json_string(value)
    count := value.Count(), isArray := !!value.base.__web_state_array
    ; AHK v1 has one object type. Mark our arrays explicitly; ordinary dense
    ; integer-key arrays are also supported, with empty collections as [].
    if(!isArray && (count=0 || value.MaxIndex()=count))
    {
        isArray := 1
        for key,_ in value
            if(key<1 || key>count || key!=Round(key))
            {
                isArray := 0
                break
            }
    }
    result := isArray ? "[" : "{", separator := ""
    for key,item in value
    {
        result .= separator (isArray ? "" : web_ui_json_string(key) ":") web_ui_json(item)
        separator := ","
    }
    return result (isArray ? "]" : "}")
}

web_ui_json_string(value)
{
    ; Bulk native replacements keep 256 KB editor snapshots inexpensive.
    value := StrReplace(value,Chr(92),Chr(92) Chr(92))
    value := StrReplace(value,Chr(34),Chr(92) Chr(34))
    Loop, 31
        value := StrReplace(value,Chr(A_Index),Format("\u{:04X}",A_Index))
    value := StrReplace(value,Chr(0x2028),"\u2028")
    value := StrReplace(value,Chr(0x2029),"\u2029")
    return Chr(34) value Chr(34)
}

