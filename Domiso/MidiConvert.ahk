func_btn_midi:
if(IsObject(web_ui) && web_ui.active)
{
    web_ui.page := "midi"
    web_ui_ensure_midi()
    web_ui_show()
    Return
}
midi_convert_show()
Return

midi_convert_show(showWindow := 1)
{
    global midi_convert_file, midi_convert_out_dir, midi_convert_target_index, midi_convert_recipe
    global hMidiConvertGui, midi_convert_running, midi_convert_job, midi_convert_logs_visible
    global midi_convert_status, midi_convert_results, midi_convert_log, midi_convert_targets, current_game
    global midi_convert_heading, midi_convert_caption, midi_convert_file_label, midi_convert_file_button
    global midi_convert_target_label, midi_convert_target_hint, midi_convert_recipe_label, midi_convert_out_label
    global midi_convert_out_button, midi_convert_start_button, midi_convert_cancel_button
    global midi_convert_folder_button, midi_convert_load_button, midi_convert_log_button
    if(hMidiConvertGui && DllCall("IsWindow","Ptr",hMidiConvertGui))
    {
        if(showWindow)
        {
            Gui, midi:Show
            WinActivate, ahk_id %hMidiConvertGui%
        }
        return
    }
    midi_convert_cancel(0)
    IniRead, midi_convert_file, setting.ini, midiconvert, lastMidi,
    if(midi_convert_file="ERROR")
        midi_convert_file := ""
    defaultOutDir := A_ScriptDir "\scores"
    IniRead, midi_convert_out_dir, setting.ini, midiconvert, outDir, %defaultOutDir%
    midi_convert_targets := ["genshin", "sky", "yihuan", "all", "other"]
    target := game_profile_midi_target(current_game)
    midi_convert_target_index := target="genshin" ? 1 : target="sky" ? 2 : 3
    midi_convert_running := 0, midi_convert_job := "", midi_convert_logs_visible := 0
    Gui, midi:New, +Resize +MinSize560x350 +HwndhMidiConvertGui, MIDI · 导出乐谱
    Gui, midi:Color, F7F7F9, FFFFFF
    Gui, midi:Font, s16 c202124, Segoe UI
    Gui, midi:Add, Text, x24 y18 w670 h30 vmidi_convert_heading, MIDI 导出
    Gui, midi:Font, s9 c6B7078, Segoe UI
    Gui, midi:Add, Text, x24 y52 w680 h24 vmidi_convert_caption, 选择演奏方案，将 MIDI 保存为可编辑的 TXT 乐谱。
    Gui, midi:Font, s10 c35383E, Segoe UI
    Gui, midi:Add, Text, x24 y94 w82 h24 vmidi_convert_file_label, MIDI 文件
    Gui, midi:Add, Edit, x112 y88 w490 h30 ReadOnly vmidi_convert_file, %midi_convert_file%
    Gui, midi:Add, Button, x614 y88 w100 h30 gmidi_select_file vmidi_convert_file_button, 选择文件
    Gui, midi:Add, Text, x24 y136 w82 h24 vmidi_convert_target_label, 目标游戏
    Gui, midi:Add, DropDownList, x112 y130 w200 AltSubmit vmidi_convert_target_index gmidi_target_changed, 原神|光遇|异环|全部游戏|其他乐器
    GuiControl, midi:Choose, midi_convert_target_index, %midi_convert_target_index%
    Gui, midi:Add, Text, x326 y136 w380 h24 vmidi_convert_target_hint, 默认与主界面选择的游戏一致
    Gui, midi:Add, Text, x24 y178 w82 h24 vmidi_convert_recipe_label, 演奏方案
    Gui, midi:Add, DropDownList, x112 y172 w602 vmidi_convert_recipe
    Gui, midi:Add, Text, x24 y220 w82 h24 vmidi_convert_out_label, 保存位置
    Gui, midi:Add, Edit, x112 y214 w490 h30 vmidi_convert_out_dir, %midi_convert_out_dir%
    Gui, midi:Add, Button, x614 y214 w100 h30 gmidi_select_outdir vmidi_convert_out_button, 选择文件夹
    Gui, midi:Add, Button, x112 y260 w132 h36 gmidi_start vmidi_convert_start_button Default, 导出 TXT
    Gui, midi:Add, Button, x254 y260 w96 h36 gmidi_cancel vmidi_convert_cancel_button Disabled, 取消
    Gui, midi:Add, Button, x360 y260 w126 h36 gmidi_open_out vmidi_convert_folder_button, 打开文件夹
    Gui, midi:Add, Button, x496 y260 w218 h36 gmidi_load_selected vmidi_convert_load_button Disabled, 加入曲库并选中
    Gui, midi:Font, s9 c6B7078, Segoe UI
    Gui, midi:Add, Text, x24 y312 w690 h24 vmidi_convert_status, 选择文件和方案后开始导出；载入后按 F9 播放。
    Gui, midi:Font, s10 c35383E, Segoe UI
    Gui, midi:Add, ListBox, x24 y344 w690 h226 vmidi_convert_results gmidi_result_selected
    Gui, midi:Font, s9 c6B7078, Consolas
    Gui, midi:Add, Edit, x24 y580 w690 h100 ReadOnly -Wrap Hidden vmidi_convert_log
    Gui, midi:Font, s9 c6B7078, Segoe UI
    Gui, midi:Add, Button, x24 y590 w110 h28 gmidi_toggle_logs vmidi_convert_log_button, 显示日志
    midi_convert_refresh_recipes()
    monitor := DllCall("MonitorFromWindow", "Ptr", WinExist("A"), "UInt", 2, "Ptr")
    VarSetCapacity(info,40,0), NumPut(40,info,0,"UInt")
    DllCall("GetMonitorInfo","Ptr",monitor,"Ptr",&info)
    left := NumGet(info,20,"Int"), top := NumGet(info,24,"Int")
    workWidth := NumGet(info,28,"Int")-left, workHeight := NumGet(info,32,"Int")-top
    if(workWidth<=0 || workHeight<=0)
        workWidth := A_ScreenWidth, workHeight := A_ScreenHeight, left := 0, top := 0
    scale := A_ScreenDPI/96
    width := Max(560,Min(760,Floor((workWidth-32)/scale)))
    height := Max(350,Min(700,Floor((workHeight-74)/scale)))
    x := left+Max(0,Floor((workWidth-width*scale)/2)), y := top+Max(0,Floor((workHeight-height*scale-40)/2))
    Gui, midi:Show, % (showWindow ? "" : "Hide ") "x" x " y" y " w" width " h" height
    midi_convert_layout(width,height)
}

midiGuiSize:
if(A_EventInfo!=1)
    midi_convert_layout(A_GuiWidth,A_GuiHeight)
Return

midi_convert_layout(width,height)
{
    global midi_convert_logs_visible, hMidiConvertGui
    right := width-24, contentW := width-48
    top := height<400 ? 68 : height<530 ? 74 : 88, gap := height<400 ? 32 : height<530 ? 36 : 42
    GuiControl, midi:Move, midi_convert_heading, % "x24 y14 w" contentW " h30"
    GuiControl, midi:Move, midi_convert_caption, % "x24 y48 w" contentW " h24"
    for index,row in ["file","target","recipe","out"]
    {
        y := top+(index-1)*gap
        GuiControl, midi:Move, % "midi_convert_" row "_label", % "x24 y" y+5 " w82 h24"
        control := row="target" ? "midi_convert_target_index" : row="out" ? "midi_convert_out_dir" : "midi_convert_" row
        rowWidth := row="target" ? 200 : (row="recipe" ? right-112 : right-224)
        GuiControl, midi:Move, %control%, % "x112 y" y " w" rowWidth (row="target" || row="recipe" ? "" : " h30")
        if(row="file" || row="out")
            GuiControl, midi:Move, % "midi_convert_" row "_button", % "x" right-100 " y" y " w100 h30"
        if(row="target")
            GuiControl, midi:Move, midi_convert_target_hint, % "x326 y" y+5 " w" Max(80,right-326) " h24"
    }
    buttonsY := top+gap*4+4, buttonWidth := Floor((contentW-30)/4)
    for index,button in ["start","cancel","folder","load"]
        GuiControl, midi:Move, % "midi_convert_" button "_button", % "x" 24+(index-1)*(buttonWidth+10) " y" buttonsY " w" buttonWidth " h34"
    statusY := buttonsY+46, resultY := statusY+30, bottom := height-44
    GuiControl, midi:Move, midi_convert_status, % "x24 y" statusY " w" contentW " h24"
    available := Max(24,bottom-resultY), logsReplace := midi_convert_logs_visible && available<140
    logHeight := midi_convert_logs_visible ? (logsReplace ? available : Min(150,Floor(available*0.40))) : 0
    resultHeight := logsReplace ? 0 : Max(24,available-(logHeight ? logHeight+10 : 0))
    GuiControl, midi:Move, midi_convert_results, % "x24 y" resultY " w" contentW " h" resultHeight
    GuiControl, midi:Move, midi_convert_log, % "x24 y" resultY+(logsReplace ? 0 : resultHeight+10) " w" contentW " h" logHeight
    GuiControl, midi:Move, midi_convert_log_button, % "x24 y" height-34 " w110 h26"
    GuiControl, % "midi:" (midi_convert_logs_visible ? "Show" : "Hide"), midi_convert_log
    GuiControl, % "midi:" (logsReplace ? "Hide" : "Show"), midi_convert_results
    if(IsFunc("desktop_style_dialog"))
        Func("desktop_style_dialog").Call("midi",hMidiConvertGui)
}

midi_target_changed:
midi_convert_refresh_recipes()
Return

midi_convert_target()
{
    global midi_convert_targets
    GuiControlGet, index, midi:, midi_convert_target_index
    return midi_convert_targets[index] ? midi_convert_targets[index] : "yihuan"
}

midi_convert_refresh_recipes()
{
    target := midi_convert_target(), other := "horn_literal|guitar_literal|literal_arranged|guitar|horn"
    if(target="all")
        options := midi_direct_recipe_list("genshin") "|" midi_direct_recipe_list("sky") "|" midi_direct_recipe_list("yihuan") "|" other
    else
        options := target="other" ? other : midi_direct_recipe_list(target)
    list := "全部方案", seen := {}
    Loop, Parse, options, |
        if(A_LoopField!="original" && !seen.HasKey(A_LoopField))
            list .= "|" A_LoopField, seen[A_LoopField] := 1
    GuiControl, midi:, midi_convert_recipe, % "|" list
    choice := (target="all" || target="other") ? "全部方案" : midi_direct_default_recipe(target)
    if(choice="original")
        choice := target="genshin" ? "literal_melodylock" : target="sky" ? "sky_melodylock" : "yihuan_melodylock"
    GuiControl, midi:ChooseString, midi_convert_recipe, %choice%
}

midi_select_file:
Gui, midi:+OwnDialogs
IniRead, lastMidi, setting.ini, midiconvert, lastMidi,
SplitPath, lastMidi,, lastDir
FileSelectFile, selectedMidi, 3, %lastDir%, 选择 MIDI 文件, MIDI (*.mid; *.midi)
if(selectedMidi!="")
    GuiControl, midi:, midi_convert_file, %selectedMidi%
Return

midi_select_outdir:
Gui, midi:+OwnDialogs
GuiControlGet, outDir, midi:, midi_convert_out_dir
FileSelectFolder, selectedDir, *%outDir%, 3, 选择 TXT 保存文件夹
if(selectedDir!="")
    GuiControl, midi:, midi_convert_out_dir, %selectedDir%
Return

midi_start:
midi_convert_start()
Return

midi_cancel:
midi_convert_cancel()
Return

midi_open_out:
GuiControlGet, outDir, midi:, midi_convert_out_dir
if(InStr(FileExist(outDir),"D"))
    Run, % midi_q(outDir)
Return

midi_load_selected:
midi_convert_load_selected()
Return

midi_result_selected:
GuiControlGet, selection, midi:, midi_convert_results
GuiControl, % "midi:" (selection!="" ? "Enable" : "Disable"), midi_convert_load_button
Return

midi_toggle_logs:
midi_convert_logs_visible := !midi_convert_logs_visible
GuiControl, midi:, midi_convert_log_button, % midi_convert_logs_visible ? "收起日志" : "显示日志"
VarSetCapacity(client,16,0)
DllCall("GetClientRect","Ptr",hMidiConvertGui,"Ptr",&client)
midi_convert_layout(Round(NumGet(client,8,"Int")*96/A_ScreenDPI),Round(NumGet(client,12,"Int")*96/A_ScreenDPI))
Return

midiGuiClose:
midiGuiEscape:
midi_convert_cancel(0)
Gui, midi:Destroy
hMidiConvertGui := 0
Return

midi_convert_tick:
midi_convert_update()
Return

midi_convert_set_running(running)
{
    for _,control in ["file_button","target_index","recipe","out_dir","out_button","start_button","load_button"]
        GuiControl, % "midi:" (running ? "Disable" : "Enable"), % "midi_convert_" control
    GuiControl, % "midi:" (running ? "Enable" : "Disable"), midi_convert_cancel_button
    if(!running)
    {
        GuiControlGet, selected, midi:, midi_convert_results
        GuiControl, % "midi:" (selected!="" ? "Enable" : "Disable"), midi_convert_load_button
    }
}

midi_convert_start()
{
    global midi_convert_job, midi_convert_pid, midi_convert_running, midi_convert_progress_file, midi_convert_log_file
    global midi_convert_manifest_file, midi_convert_started_tick
    global midi_convert_generation, hMidiConvertGui
    if(midi_convert_running)
        return
    generation := midi_convert_generation, dialog := hMidiConvertGui
    GuiControlGet, midiFile, midi:, midi_convert_file
    GuiControlGet, recipe, midi:, midi_convert_recipe
    GuiControlGet, outDir, midi:, midi_convert_out_dir
    target := midi_convert_target()
    if(!FileExist(midiFile) || !midi_direct_is_file(midiFile))
    {
        GuiControl, midi:, midi_convert_status, 请先选择有效的 .mid 或 .midi 文件。
        return
    }
    if(outDir="")
        outDir := A_ScriptDir "\scores"
    FileCreateDir, %outDir%
    if(ErrorLevel)
    {
        GuiControl, midi:, midi_convert_status, 无法创建保存文件夹，请选择可写入的位置。
        return
    }
    engine := midi_direct_engine()
    if(!IsObject(engine))
    {
        GuiControl, midi:, midi_convert_status, 缺少 MIDI 运行组件，请恢复完整的软件文件夹。
        return
    }
    IniWrite, %midiFile%, setting.ini, midiconvert, lastMidi
    IniWrite, %target%, setting.ini, midiconvert, target
    IniWrite, %outDir%, setting.ini, midiconvert, outDir
    tempDir := A_Temp "\Domiso\midi-export"
    FileCreateDir, %tempDir%
    DllCall("QueryPerformanceCounter","Int64P",nonce)
    token := DllCall("GetCurrentProcessId") "_" nonce
    midi_convert_progress_file := tempDir "\" token "_progress.json"
    midi_convert_manifest_file := tempDir "\" token "_manifest.json"
    midi_convert_log_file := tempDir "\" token ".log"
    cmd := engine.command " --generate " midi_q(midiFile) " --target " midi_q(target)
    if(recipe!="全部方案")
        cmd .= " --scripts " midi_q(recipe)
    cmd .= " --out-dir " midi_q(outDir) " --report-dir " midi_q(outDir)
    cmd .= " --progress-file " midi_q(midi_convert_progress_file) " --manifest-file " midi_q(midi_convert_manifest_file)
    cmd .= " --generate-log " midi_q(midi_convert_log_file)
    GuiControl, midi:, midi_convert_status, % "正在导出 · " recipe
    GuiControl, midi:, midi_convert_log,
    GuiControl, midi:, midi_convert_results, |
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        if(generation!=midi_convert_generation || dialog!=hMidiConvertGui || !DllCall("IsWindow","Ptr",dialog) || midi_convert_running)
            return
        job := midi_worker_launch(cmd,A_ScriptDir)
        if(!IsObject(job) || !job.handle)
        {
            GuiControl, midi:, midi_convert_status, 无法启动 MIDI 运行组件，请检查文件是否完整。
            return
        }
        midi_convert_job := job, midi_convert_pid := job.pid, midi_convert_running := 1
        ++midi_convert_generation
        midi_convert_started_tick := A_TickCount
        midi_convert_set_running(1)
        SetTimer, midi_convert_tick, 250
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
}

midi_convert_update()
{
    global midi_convert_job, midi_convert_running, midi_convert_progress_file, midi_convert_log_file
    global midi_convert_generation, midi_convert_pid
    if(!midi_convert_running || !IsObject(midi_convert_job))
        return
    generation := midi_convert_generation, job := midi_convert_job
    status := midi_progress_summary(midi_convert_progress_file)
    logText := midi_read_tail(midi_convert_log_file,12000)
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        if(generation!=midi_convert_generation || job!=midi_convert_job || !midi_convert_running)
            return
        if(status!="")
            GuiControl, midi:, midi_convert_status, %status%
        GuiControl, midi:, midi_convert_log, %logText%
        if(DllCall("WaitForSingleObject","Ptr",job.handle,"UInt",0,"UInt")=258)
            return
        exitCode := 2
        DllCall("GetExitCodeProcess","Ptr",job.handle,"UIntP",exitCode)
        midi_worker_close(job)
        midi_convert_job := "", midi_convert_running := 0, midi_convert_pid := 0
        SetTimer, midi_convert_tick, Off
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
    midi_convert_finish(exitCode,generation)
}

midi_convert_finish(exitCode := 0, expectedGeneration := -1)
{
    global midi_convert_log_file, midi_convert_progress_file, midi_convert_generation, midi_convert_running, hMidiConvertGui
    generation := expectedGeneration<0 ? midi_convert_generation : expectedGeneration
    if(generation!=midi_convert_generation)
        return
    dialog := hMidiConvertGui
    outputs := midi_parse_outputs(midi_convert_log_file)
    resultPaths := []
    for _,path in outputs
    {
        SplitPath, path,,, ext
        if(FileExist(path) && ext="txt")
            resultPaths.Push(path)
    }
    count := resultPaths.Length()
    if(exitCode=0 && count)
        message := "已导出 " count " 份 TXT。选中后加入曲库，按 F9 播放。"
    else if(count)
        message := "部分方案失败，已保留 " count " 份 TXT；可查看日志了解原因。"
    else
        message := "未生成 TXT，请展开日志查看原因并重试。"
    logText := midi_read_tail(midi_convert_log_file,16000)
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        if(generation!=midi_convert_generation || midi_convert_running || dialog!=hMidiConvertGui || !DllCall("IsWindow","Ptr",dialog))
            return
        GuiControl, midi:, midi_convert_results, |
        for _,path in resultPaths
            GuiControl, midi:, midi_convert_results, %path%
        if(count)
            GuiControl, midi:Choose, midi_convert_results, 1
        GuiControl, midi:, midi_convert_status, %message%
        GuiControl, midi:, midi_convert_log, %logText%
        midi_convert_set_running(0)
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
}

midi_convert_cancel(closeMsg := 1)
{
    global midi_convert_job, midi_convert_running, midi_convert_pid, hMidiConvertGui
    global midi_convert_generation
    previousCritical := A_IsCritical
    Critical, On
    try
    {
        ++midi_convert_generation
        SetTimer, midi_convert_tick, Off
        if(IsObject(midi_convert_job))
            midi_worker_close(midi_convert_job,1)
        wasRunning := midi_convert_running
        midi_convert_job := "", midi_convert_running := 0, midi_convert_pid := 0
        if(hMidiConvertGui && DllCall("IsWindow","Ptr",hMidiConvertGui))
        {
            midi_convert_set_running(0)
            if(closeMsg && wasRunning)
                GuiControl, midi:, midi_convert_status, 已取消导出。之前完成的文件保留在保存位置。
        }
    }
    finally
        Critical, % previousCritical ? previousCritical : "Off"
}

midi_convert_load_selected()
{
    global hEdit1, midi_convert_running, hMidiConvertGui
    if(midi_convert_running)
        return
    GuiControlGet, selected, midi:, midi_convert_results
    if(selected="" || !FileExist(selected))
    {
        GuiControl, midi:, midi_convert_status, 请先选中一份已生成的 TXT 文件。
        return
    }
    GuiDropFiles(0,[selected],hEdit1,0,0)
    Gui, midi:Destroy
    hMidiConvertGui := 0
}

midi_q(value)
{
    ; Quote for Windows argv directly. Trailing slashes must be doubled.
    result := Chr(34), slashes := 0
    Loop, Parse, value
    {
        char := A_LoopField
        if(char=Chr(92))
        {
            slashes++
            continue
        }
        count := char=Chr(34) ? slashes*2+1 : slashes
        Loop, %count%
            result .= Chr(92)
        result .= char, slashes := 0
    }
    Loop, % slashes*2
        result .= Chr(92)
    return result Chr(34)
}

midi_find_generate_script()
{
    for _,path in [A_ScriptDir "\tools\domiso_generate_select.py", A_ScriptDir "\..\tools\domiso_generate_select.py"]
        if(FileExist(path))
            return path
    return ""
}

midi_read_tail(path,maxChars := 4000)
{
    file := FileOpen(path,"r","UTF-8")
    if(!IsObject(file))
        return ""
    text := file.Read(), file.Close()
    return StrLen(text)>maxChars ? SubStr(text,1+StrLen(text)-maxChars) : text
}

midi_progress_summary(path)
{
    text := midi_read_tail(path,1000000), status := midi_json_value(text,"status")
    if(status="")
        return ""
    current := midi_json_value(text,"current"), total := midi_json_value(text,"total"), name := midi_json_value(text,"current_name")
    label := status="running" ? "正在导出" : status="done" ? "导出完成" : status="failed" ? "导出失败" : status
    return label (current!="" && total!="" ? " · " current "/" total " · " name : "")
}

midi_json_value(text,key)
{
    pattern := Chr(34) key Chr(34) "\s*:\s*(?:" Chr(34) "([^" Chr(34) "]*)" Chr(34) "|([0-9]+))"
    if(RegExMatch(text,"O)" pattern,match))
        return match.Value(1)!="" ? match.Value(1) : match.Value(2)
    return ""
}

midi_parse_outputs(path)
{
    outputs := [], seen := {}, text := midi_read_tail(path,10000000)
    Loop, Parse, text, `n, `r
        if(RegExMatch(A_LoopField,"O)^OUTPUT=(.+)$",match) && !seen.HasKey(match.Value(1)))
            outputs.Push(match.Value(1)), seen[match.Value(1)] := 1
    return outputs
}
