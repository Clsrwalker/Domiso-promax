; Local WebView2 presentation; existing native controls remain the playback model.
#Include WebState.ahk

web_ui_available()
{
    global domiso_ui_test
    if(domiso_ui_test)
    {
        requested := 0
        for _,arg in A_Args
            if(arg="--web-ui-test")
                requested := 1
        if(!requested)
            return 0
    }
    return FileExist(A_ScriptDir "\ui_runtime\DomisoWebHost.exe") && FileExist(A_ScriptDir "\web\index.html")
}

web_ui_start()
{
    global web_ui,gui_id,domiso_ui_test,desktop
    if(IsObject(web_ui) && web_ui.active)
    {
        web_ui_show()
        return 1
    }
    DllCall("QueryPerformanceCounter","Int64P",nonce)
    directory := A_Temp "\DomisoWeb\" DllCall("GetCurrentProcessId") "_" nonce
    FileCreateDir,% directory "\commands"
    if(ErrorLevel)
        return 0
    web_ui := {active:1,dir:directory,page:"play",mode:"game",lastState:"",inTick:0,hwnd:0,preferences:web_ui_preferences()}
    Gui,main:Hide
    midi_convert_show(0)
    Gui,main:Default
    web_ui_publish()
    cmd := midi_q(A_ScriptDir "\ui_runtime\DomisoWebHost.exe") " --bridge " midi_q(directory)
        . " --parent " DllCall("GetCurrentProcessId") " --assets " midi_q(A_ScriptDir "\web")
        . (domiso_ui_test ? " --test" : "")
    web_ui.job := midi_worker_launch(cmd,A_ScriptDir)
    if(!IsObject(web_ui.job))
    {
        web_ui.active := 0
        Gui,main:Show
        statubar_txt("界面组件启动失败，请检查 ui_runtime 文件夹是否完整。")
        return 0
    }
    web_ui.started := A_TickCount
    if(domiso_ui_test)
        FileAppend,% directory,% A_WorkingDir "\web-bridge-path.txt",UTF-8-RAW
    SetTimer,web_ui_tick,80
    return 1
}

web_ui_show()
{
    global web_ui
    if(!web_ui.hwnd)
    {
        FileRead,hwnd,% web_ui.dir "\window.txt"
        web_ui.hwnd := Trim(hwnd)+0
    }
    if(web_ui.hwnd)
    {
        WinShow,% "ahk_id " web_ui.hwnd
        WinRestore,% "ahk_id " web_ui.hwnd
        WinActivate,% "ahk_id " web_ui.hwnd
    }
}

web_ui_tick()
{
    global web_ui,domiso_ui_test
    if(!IsObject(web_ui) || !web_ui.active || web_ui.inTick)
        return
    web_ui.inTick := 1
    ; Keep legacy actions outside a caller try: AHK v1 otherwise turns normal
    ; EOF/ErrorLevel results in the existing player into exceptions.
        if(!web_ui.hwnd && FileExist(web_ui.dir "\window.txt"))
        {
            FileRead,hwnd,% web_ui.dir "\window.txt"
            web_ui.hwnd := Trim(hwnd)+0
        }
        if(IsObject(web_ui.job) && DllCall("WaitForSingleObject","Ptr",web_ui.job.handle,"UInt",0)=0)
        {
            midi_worker_close(web_ui.job)
            web_ui.active := 0
            SetTimer,web_ui_tick,Off
            Gui,main:Show
            statubar_txt("现代界面已关闭。请检查 ui_runtime 组件与 WebView2 Runtime。")
            return
        }
        commands := ""
        Loop,Files,% web_ui.dir "\commands\*.cmd",F
            commands .= A_LoopFileName "`n"
        Sort,commands
        processed := 0
        Loop,Parse,commands,`n,`r
        {
            if(A_LoopField="" || ++processed>16)
                continue
            path := web_ui.dir "\commands\" A_LoopField
            FileGetSize,size,%path%
            if(size>2097152)
            {
                FileDelete,%path%
                continue
            }
            FileRead,raw,*P65001 %path%
            if(ErrorLevel)
                continue
            FileDelete,%path%
            if(ErrorLevel)
                continue
            command := web_ui_parse_command(raw)
            if(IsObject(command) && RegExMatch(command.action,"^[A-Za-z][A-Za-z0-9.]*$"))
            {
                web_ui_dispatch(command.action,command.value,command.extra)
                ; Acknowledge after dispatch, so a stale snapshot cannot undo
                ; a newer click or switch change in the asynchronous frontend.
                if(RegExMatch(command.extra,"^ui:([a-z0-9]+):(\d+)$",receipt))
                    web_ui.uiClient := receipt1, web_ui.uiSequence := receipt2+0
            }
        }
        web_ui_publish()
    web_ui.inTick := 0
}

web_ui_parse_command(raw)
{
    command := {}
    try
    {
        Loop,Parse,raw,`n,`r
        {
            split := InStr(A_LoopField,"`t")
            key := SubStr(A_LoopField,1,split-1)
            if(split && (key="action" || key="value" || key="extra"))
                command[key] := web_ui_decode(SubStr(A_LoopField,split+1))
        }
    }
    catch error
        return ""
    return command
}

web_ui_publish()
{
    global web_ui
    if(!web_ui.active)
        return
    state := web_ui_json(web_ui_state())
    if(state=web_ui.lastState)
        return
    file := FileOpen(web_ui.dir "\state.tmp","w","UTF-8-RAW")
    if(!IsObject(file))
        return
    file.Write(state),file.Close()
    FileMove,% web_ui.dir "\state.tmp",% web_ui.dir "\state.json",1
    if(!ErrorLevel)
        web_ui.lastState := state
}

web_ui_decode(encoded)
{
    if(encoded="")
        return ""
    size := 0
    if(!DllCall("Crypt32\CryptStringToBinaryW","WStr",encoded,"UInt",0,"UInt",1,"Ptr",0,"UIntP",size,"Ptr",0,"Ptr",0))
        throw Exception("无效的界面数据")
    VarSetCapacity(bytes,size+1,0)
    if(!DllCall("Crypt32\CryptStringToBinaryW","WStr",encoded,"UInt",0,"UInt",1,"Ptr",&bytes,"UIntP",size,"Ptr",0,"Ptr",0))
        throw Exception("无法读取界面数据")
    return StrGet(&bytes,size,"UTF-8")
}

web_ui_preferences()
{
    global startup_music,autoUpdate,global_mode,nonAdmin,logLevel
    return {startup:startup_music+0,updates:autoUpdate+0,global:global_mode+0,nonadmin:nonAdmin+0,log:logLevel+0}
}

web_ui_ensure_midi()
{
    global hMidiConvertGui
    if(!hMidiConvertGui || !DllCall("IsWindow","Ptr",hMidiConvertGui))
        midi_convert_show(0)
    Gui,main:Default
}

web_ui_dispatch(action,value := "",extra := "")
{
    global
    local row,idx,control,target,selected,result,output,parts,item,added,settingKey,recipeList,wasPaused
    Gui,main:Default
    if(action="requestState" || action="ready")
        web_ui.lastState := ""
    else if(action="page")
    {
        if(value="encryption")
            desktop_open_encryption()
        else if(value="play" || value="library" || value="settings" || value="file" || value="midi")
        {
            web_ui.page := value
            if(value="midi")
                web_ui_ensure_midi()
        }
    }
    else if(action="close")
        return
    else if(action="quit")
        ExitApp
    else if(action="loadFile")
    {
        if(!desktop_busy())
            score_load_file(value)
    }
    else if(action="game" && game_profile_valid(value) && !desktop_busy())
    {
        GuiControl,main:Choose,game_select,% value="genshin" ? 2 : value="sky" ? 3 : 1
        Gosub,func_game_select
    }
    else if(action="recipe" && !desktop_busy())
        midi_direct_select_recipe(value)
    else if(action="recipeDefault" && !desktop_busy())
        midi_direct_set_default_recipe(desktop.selectedRecipe)
    else if(action="retry" && !desktop_busy())
        midi_direct_retry()
    else if(action="editor" && sheet_mode!="cipher" && sheet_mode!="midi" && !desktop_busy())
        GuiControl,main:,editer,% SubStr(value,1,262144)
    else if(action="speed" && !playback_resolving && midi_direct_status!="preparing" && RegExMatch(value,"^\d+(\.\d+)?$") && value>=50 && value<=150)
    {
        GuiControl,main:,score_speed_input,%value%
        score_speed_apply(value)
    }
    else if(action="instrument" && !isBtn2Playing && !isBtn2Paused && !playback_resolving && midi_direct_status!="preparing" && RegExMatch(value,"^\d+$") && value<=127)
    {
        GuiControl,main:Choose,instrument_select,% value+1
        _Instrument := value+0
    }
    else if(action="voiceTarget" && (value="melody" || value="harmony" || value="bass" || value="accompaniment"))
        voice_set_target(value,"web-ui")
    else if(action="followInstrument" && RegExMatch(value,"^[1-5]$"))
    {
        GuiControl,main:Choose,ensemble_select,%value%
        Gosub,func_ensemble_select
    }
    else if(action="f4OwnInstrument" || action="f4Joint" || action="f4Calibrate" || action="f4Verify"
        || action="f4CalibrationImport" || action="f4Diagnostics" || action="f4CalibrationCancel")
    {
        if(IsFunc("f4_calibration_action"))
            Func("f4_calibration_action").Call(action,value)
    }
    else if(action="f4MemoryEnabled" || action="f4MemorySync")
        f4_memory_action(action,value)
    else if(action="mute" && (value="0" || value="1") && !!score_output_muted!=value+0)
        score_output_mute_toggle("web-ui")
    else if(action="voice" && (value="0" || value="1"))
    {
        target := voice_pending_mode!="" ? voice_pending_mode : voice_active_mode
        if((target!="full")!=value+0)
            voice_toggle("web-ui")
    }
    else if(action="human" && (value="0" || value="1") && !!struggle_enabled!=value+0)
        struggle_toggle("web-ui")
    else if(action="chord" && (value="0" || value="1") && !!chord_humanize_enabled!=value+0)
        chord_humanize_toggle("web-ui")
    else if(action="hud" && (value="0" || value="1"))
        game_hud_setenabled(value+0)
    else if(action="follow" && (value="0" || value="1") && !!ensemble_active!=value+0)
    {
        if(!domiso_ui_test)
            ensemble_toggle()
    }
    else if(action="mode" && !desktop_busy() && (value="game" || value="listen"))
        web_ui.mode := value
    else if(action="play")
    {
        if(isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused)
            playback_toggle_pause()
        else if(!domiso_ui_test)
        {
            if(web_ui.mode="listen")
                Gosub,func_btn_listen
            else
                Gosub,func_btn_play
        }
        else
            statubar_txt("界面测试：播放输出已隔离。")
    }
    else if(action="pause")
        playback_toggle_pause()
    else if(action="stop")
        playback_stop_all()
    else if(action="seek" && RegExMatch(value,"^\d+(\.\d+)?$") && !playback_resolving && midi_direct_status!="preparing")
        playback_apply_seek(Min(playback_total_ms,Max(0,Round(value))))
    else if(action="previous")
        desktop_step_song(-1)
    else if(action="next")
        desktop_step_song(1)
    else if(action="library.loadPath" && !desktop_busy())
    {
        for _,row in desktop.rows
            if(row.path=value)
            {
                desktop_load_row(row)
                break
            }
    }
    else if(action="library.removePath" && !desktop_busy())
    {
        for _,row in desktop.rows
            if(row.path=value)
            {
                desktop_remove_rows([row])
                break
            }
    }
    else if(action="library.clear" && !desktop_busy())
        desktop_remove_rows(desktop.visible.Clone())
    else if(action="library.addFiles")
    {
        added := 0
        Loop,Parse,value,`n,`r
            added += desktop_library_add_path(A_LoopField,txt_list_guess_game(A_LoopField,current_game))
        desktop_library_refresh(),desktop_build_queue()
        statubar_txt("已添加 " added " 首曲目。")
    }
    else if(action="library.addFolder" && InStr(FileExist(value),"D"))
    {
        added := 0
        Loop,Files,% value "\*.*",FR
            if(RegExMatch(A_LoopFileExt,"i)^(mid|midi|txt|dms)$"))
                added += desktop_library_add_path(A_LoopFileFullPath,txt_list_guess_game(A_LoopFileFullPath,current_game))
        txt_list_set_last_dir(value)
        desktop_library_refresh(),desktop_build_queue()
        statubar_txt("已添加 " added " 首曲目。")
    }
    else if(action="library.query" || action="library.game" || action="library.sort")
    {
        if(action="library.query")
            desktop.query := SubStr(value,1,500)
        else if(action="library.game")
            desktop.gameFilter := value="genshin" ? 2 : value="sky" ? 3 : value="yihuan" ? 4 : 1
        else
            desktop.sort := value="name" ? 2 : value="type" ? 3 : 1
        desktop.pageNo := 1
        desktop_library_refresh(),desktop_build_queue()
    }
    else if(action="library.page" && RegExMatch(value,"^\d+$"))
    {
        desktop.pageNo := Max(1,value+0)
        desktop_library_refresh()
    }
    else if(SubStr(action,1,5)="midi.")
    {
        web_ui_ensure_midi()
        if(action="midi.cancel")
            midi_convert_cancel()
        else if(!midi_convert_running)
        {
            if(action="midi.file" && midi_direct_is_file(value) && FileExist(value))
                GuiControl,midi:,midi_convert_file,%value%
            else if(action="midi.target")
            {
                idx := value="genshin" ? 1 : value="sky" ? 2 : value="yihuan" ? 3 : value="all" ? 4 : value="other" ? 5 : 0
                if(idx)
                {
                    GuiControl,midi:Choose,midi_convert_target_index,%idx%
                    midi_convert_refresh_recipes()
                }
            }
            else if(action="midi.recipe")
                GuiControl,midi:ChooseString,midi_convert_recipe,%value%
            else if(action="midi.outDir")
                GuiControl,midi:,midi_convert_out_dir,%value%
            else if(action="midi.start")
                midi_convert_start()
            else if(action="midi.load" && !desktop_busy())
            {
                GuiControlGet,control,midi:Hwnd,midi_convert_results
                ControlGet,result,List,,,% "ahk_id " control
                Loop,Parse,result,`n
                    if(A_LoopField=value)
                    {
                        score_load_file(value)
                        break
                    }
            }
            else if(action="midi.openFolder")
            {
                GuiControlGet,output,midi:,midi_convert_out_dir
                if(InStr(FileExist(output),"D"))
                    Run,% midi_q(output)
            }
        }
    }
    else if(action="encryption.public")
        GuiControl,main:,encryptionPublic,% SubStr(value,1,262144)
    else if(action="encryption.score")
        GuiControl,main:,encryptionScore,% SubStr(value,1,262144)
    else if(action="encryption.export" && !desktop_busy() && value!="")
    {
        GuiControlGet,parts,main:,encryptionPublic
        GuiControlGet,item,main:,encryptionScore
        if(Trim(item)="")
            statubar_txt("请先填写乐谱正文。")
        else
        {
            if(!RegExMatch(value,"i)\.dms$"))
                value .= ".dms"
            result := Encrypt_dms_enc(parts "`r`n======`r`n" item,value)
            if(result!="")
                statubar_txt("已导出：" result)
        }
    }
    else if(action="preferences.cancel")
    {
        web_ui.preferences := web_ui_preferences()
        if(web_ui.HasKey("savedNonadmin"))
            web_ui.preferences.nonadmin := web_ui.savedNonadmin
    }
    else if(action="preferences.save" && !desktop_busy())
    {
        startup_music := web_ui.preferences.startup,autoUpdate := web_ui.preferences.updates
        global_mode := web_ui.preferences.global,logLevel := web_ui.preferences.log
        IniWrite,% web_ui.preferences.nonadmin,setting.ini,update,nonAdminMode
        IniWrite,%startup_music%,setting.ini,update,startupMusic
        IniWrite,%autoUpdate%,setting.ini,update,autoupdate
        IniWrite,%global_mode%,setting.ini,setup,globalMode
        IniWrite,%logLevel%,setting.ini,update,log
        web_ui.savedNonadmin := web_ui.preferences.nonadmin
        statubar_txt("设置已保存。权限模式在下次启动时生效。")
    }
    else if(SubStr(action,1,12)="preferences.")
    {
        settingKey := SubStr(action,13)
        if(web_ui.preferences.HasKey(settingKey) && RegExMatch(value,"^\d$") && (settingKey="log" ? value<=3 : value<=1))
            web_ui.preferences[settingKey] := value+0
    }
    else if(action="utility.gameFolder")
    {
        game_profile_open_folder()
    }
    else if(action="utility.appFolder")
    {
        Run,% midi_q(A_ScriptDir)
    }
    else if(action="utility.changes")
    {
        Run,% "notepad.exe " midi_q(A_Temp "\domiso\changes.md")
    }
    else if(action="utility.reload" && !A_IsCompiled && !desktop_busy())
        Reload
    else if(action="utility.keyTest" && !domiso_ui_test)
        ensemble_piano_output_test()
    desktop_refresh_state(1)
}

web_ui_shutdown()
{
    global web_ui
    if(!IsObject(web_ui))
        return
    SetTimer,web_ui_tick,Off
    web_ui.active := 0
    if(IsObject(web_ui.job))
    {
        FileAppend,1,% web_ui.dir "\shutdown",UTF-8-RAW
        DllCall("WaitForSingleObject","Ptr",web_ui.job.handle,"UInt",500)
        midi_worker_close(web_ui.job,1)
    }
}
