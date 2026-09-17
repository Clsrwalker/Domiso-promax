; Packaged own-sound calibration controller. Recording is an explicit UI action.
f4_calibration_init()
{
    global f4_cal, domiso_ui_test, domiso_test_dir
    if(IsObject(f4_cal))
        return
    root := domiso_ui_test ? domiso_test_dir "\f4" : f4_calibration_user_root()
    IniRead, own, setting.ini, f4, ownInstrument, HarmonicKey
    if(own!="HarmonicKey" && own!="LeapingSpiritPiano" && own!="Lyre")
        own := "HarmonicKey"
    IniRead, profile, setting.ini, f4, profile,
    IniRead, joint, setting.ini, f4, joint, 0
    IniRead, invalid, setting.ini, f4, invalid, 0
    if(profile="ERROR" || !FileExist(profile))
        profile := "", joint := 0
    if(invalid=1)
        joint := 0
    f4_cal := {root:root,own:own,profile:profile,joint:joint=1,invalid:invalid=1,busy:0,pid:0
        ,status:profile="" ? "尚未校准" : invalid=1 ? "校准待检查" : "已加载声音校准"
        ,progress:"",report:"",jobDir:"",native:0,acceptedTrials:0,requiredTrials:0,nextKey:""}
}

f4_calibration_absolute_path(path)
{
    ; A drive-root-relative path such as \Domiso\F4 is not an absolute path.
    return RegExMatch(path,"i)^(?:[A-Z]:\\|\\\\[^\\]+\\[^\\]+(?:\\|$))")>0
}

f4_calibration_user_root()
{
    ; AutoHotkey v1 has no A_LocalAppData built-in. Resolve the real Windows
    ; user folder before constructing job paths consumed by the helper.
    EnvGet, localData, LOCALAPPDATA
    if(!f4_calibration_absolute_path(localData))
    {
        VarSetCapacity(folder,1040,0)
        result := DllCall("Shell32\SHGetFolderPathW","Ptr",0,"Int",0x1C,"Ptr",0,"UInt",0,"Ptr",&folder,"Int")
        localData := result=0 ? StrGet(&folder,"UTF-16") : ""
    }
    return f4_calibration_absolute_path(localData) ? RTrim(localData,"\") "\Domiso\F4" : ""
}

f4_calibration_state()
{
    global f4_cal
    f4_calibration_init()
    exists := f4_cal.profile!="" && FileExist(f4_cal.profile)
    SplitPath, % f4_cal.profile, profileName
    return {ownInstrument:f4_cal.own,jointEnabled:!!f4_cal.joint,status:f4_cal.status,busy:!!f4_cal.busy
        ,progress:(f4_cal.busy && f4_cal.requiredTrials>0 ? "已完成 " f4_cal.acceptedTrials "/" f4_cal.requiredTrials " · " : "") f4_cal.progress
        ,profileName:profileName,canVerify:!!exists
        ,jointAvailable:!!(exists && !f4_cal.invalid),reportPath:f4_cal.report}
}

f4_calibration_save()
{
    global f4_cal
    IniWrite, % f4_cal.own, setting.ini, f4, ownInstrument
    IniWrite, % f4_cal.profile, setting.ini, f4, profile
    IniWrite, % f4_cal.joint, setting.ini, f4, joint
    IniWrite, % f4_cal.invalid, setting.ini, f4, invalid
}

f4_calibration_notice(message, detail:="")
{
    global f4_cal, web_ui
    f4_cal.status := message, f4_cal.progress := detail
    statubar_txt(message)
    if(IsObject(web_ui))
        web_ui.dirty := 1
    if(f4_cal.native && WinExist("ahk_id " f4_cal.native))
    {
        GuiControl, F4Cal:, F4NativeStatus, % message (detail!="" ? "`n" detail : "")
        GuiControl, F4Cal:, F4JointSelection, % f4_cal.joint
    }
    if(IsFunc("game_hud_calibration_refresh"))
        Func("game_hud_calibration_refresh").Call()
}

f4_calibration_action(action, value:="")
{
    global f4_cal, domiso_ui_test, ensemble_active
    f4_calibration_init()
    if(action="f4CalibrationCancel")
        return f4_calibration_cancel()
    if(action="f4Diagnostics")
    {
        if(!f4_calibration_absolute_path(f4_cal.root))
        {
            f4_calibration_notice("无法定位校准目录", "未能获取 Windows 本地应用数据目录。")
            return 0
        }
        FileCreateDir, % f4_cal.root
        Run, % "explorer.exe " Chr(34) f4_cal.root Chr(34)
        return 1
    }
    if(f4_cal.busy)
    {
        f4_calibration_notice("声音校准进行中", "请完成当前录制，或停止后再修改设置。")
        return 0
    }
    if(action="f4OwnInstrument")
    {
        if(value!="HarmonicKey" && value!="LeapingSpiritPiano" && value!="Lyre")
            return 0
        if(value=f4_cal.own)
            return 1
        if(ensemble_active)
            ensemble_stop("own instrument changed")
        f4_cal.own := value, f4_cal.profile := "", f4_cal.joint := 0, f4_cal.invalid := 0
        f4_calibration_save()
        f4_calibration_notice("已切换自己的乐器", "请为这件乐器录制或导入声音校准。")
        return 1
    }
    if(action="f4Joint")
    {
        enabled := value="1" || value="true"
        if(enabled && (f4_cal.invalid || !FileExist(f4_cal.profile)))
        {
            f4_calibration_notice("请先完成声音校准", "导入的校准需要在当前音量下检查后使用。")
            return 0
        }
        if(ensemble_active)
            ensemble_stop("joint recognition changed")
        f4_cal.joint := enabled
        f4_calibration_save()
        f4_calibration_notice(enabled ? "联合识别已开启" : "联合识别已关闭", "回到游戏按 F4 开始跟读。")
        return 1
    }
    if(domiso_ui_test)
    {
        f4_calibration_notice("界面测试模式", "未开启录音或游戏按键。")
        return 0
    }
    if(action="f4Calibrate")
        return f4_calibration_start("record")
    if(action="f4Verify")
        return f4_calibration_start("verify")
    if(action="f4CalibrationImport")
    {
        FileSelectFile, selected, 3,, 导入自身声音校准,声音校准 (*.json)
        if(selected="")
            return 0
        return f4_calibration_start("import", selected)
    }
    return 0
}

f4_packaged_host()
{
    global f4_host_cached, f4_host_directory
    if(f4_host_cached!="" && FileExist(f4_host_cached))
        return f4_host_cached
    if(!A_IsCompiled)
        path := A_ScriptDir "\follower_runtime\DomisoFollowerHost_v4.6.6.exe"
    else
    {
        f4_host_directory := A_Temp "\DomisoFollower-4.6.6-" DllCall("GetCurrentProcessId", "UInt")
        FileCreateDir, % f4_host_directory
        path := f4_host_directory "\DomisoFollowerHost.exe"
        FileInstall, follower_runtime\DomisoFollowerHost_v4.6.6.exe, %path%, 1
        if(ErrorLevel)
            return ""
    }
    if(!FileExist(path))
        return ""
    f4_host_cached := path
    return path
}

f4_calibration_start(mode, inputProfile:="")
{
    global f4_cal, current_game, ensemble_active, isBtn1Playing, isBtn1Paused, isBtn2Playing, isBtn2Paused
    if(f4_cal.busy)
        return 0
    if(!f4_calibration_absolute_path(f4_cal.root))
    {
        f4_calibration_notice("无法定位校准目录", "未能获取 Windows 本地应用数据目录，校准尚未启动。")
        return 0
    }
    if(mode="verify" && !FileExist(f4_cal.profile))
    {
        f4_calibration_notice("尚未找到校准档", "请先开始校准，或导入已有校准。")
        return 0
    }
    if(isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused)
    {
        f4_calibration_notice("请先停止演奏和本地试听", "校准录音中只能有你手动弹奏的乐器。")
        return 0
    }
    gamePid := 0
    if(mode!="import")
    {
        if(current_game!="genshin")
        {
            f4_calibration_notice("声音校准目前用于原神乐器")
            return 0
        }
        gameWindow := game_profile_window_exist()
        if(!gameWindow)
        {
            f4_calibration_notice("请先打开原神和乐器界面")
            return 0
        }
        WinGet, gamePid, PID, ahk_id %gameWindow%
        if(!gamePid)
            return 0
    }
    host := f4_packaged_host()
    if(host="")
    {
        f4_calibration_notice("声音校准组件缺失", "请使用完整的 Domiso 发行目录。")
        return 0
    }
    Random, token, 10000, 99999
    jobDir := f4_cal.root "\sessions\" A_Now "-" A_TickCount "-" token
    FileCreateDir, % jobDir
    if(ErrorLevel || !InStr(FileExist(jobDir),"D"))
    {
        f4_calibration_notice("无法创建校准目录", jobDir)
        return 0
    }
    profile := mode="verify" ? f4_cal.profile : jobDir "\profile.json"
    job := {mode:mode,instrument:f4_cal.own,game_pid:gamePid,output_dir:jobDir "\recording"
        ,profile_path:profile,result_path:jobDir "\result.json",progress_path:jobDir "\progress.json"
        ,cancel_path:jobDir "\cancel",own_only:1}
    if(inputProfile!="")
        job.input_profile := inputProfile
    file := FileOpen(jobDir "\job.json", "w", "UTF-8-RAW")
    if(!IsObject(file))
    {
        f4_calibration_notice("无法保存校准任务", jobDir)
        return 0
    }
    file.Write(web_ui_json(job)), file.Close()
    if(ensemble_active)
        ensemble_stop("calibration started")
    command := """" host """ --calibration-job """ jobDir "\job.json"""
    Run, %command%, %A_ScriptDir%, Hide UseErrorLevel, helperPid
    if(ErrorLevel || !helperPid)
    {
        f4_calibration_notice("声音校准组件启动失败")
        return 0
    }
    f4_cal.busy := 1, f4_cal.pid := helperPid, f4_cal.jobDir := jobDir, f4_cal.mode := mode
    f4_cal.jobHandle := f4_own_process_tree(helperPid)
    if(!f4_cal.jobHandle)
    {
        Process, Close, %helperPid%
        f4_cal.busy := 0, f4_cal.pid := 0
        f4_calibration_notice("无法管理校准进程，已停止启动")
        return 0
    }
    f4_cal.cancelled := 0, f4_cal.started := A_TickCount, f4_cal.report := jobDir
    f4_cal.acceptedTrials := 0, f4_cal.requiredTrials := mode="record" ? 42 : mode="verify" ? 6 : 0
    f4_cal.nextKey := ""
    f4_calibration_notice(mode="import" ? "正在导入校准" : "请切回原神准备录制"
        , mode="import" ? "正在核对乐器和校准来源。" : "只保留你自己的乐器声音；按提示逐个弹音，间隔至少 5.9 秒。")
    SetTimer, f4_calibration_poll, 250
    return 1
}

f4_calibration_poll()
{
    global f4_cal, web_ui
    if(!IsObject(f4_cal) || !f4_cal.busy)
        return
    resultPath := f4_cal.jobDir "\result.json"
    if(FileExist(resultPath))
    {
        FileRead, raw, *P65001 %resultPath%
        ok := f4_json_field(raw,"ok",0)
        message := f4_json_field(raw,"message",ok ? "声音校准已完成" : "声音校准未完成")
        profile := f4_json_field(raw,"profile_path","")
        if(ok && f4_cal.mode!="verify" && !FileExist(profile))
            ok := 0, message := "校准档未生成，请重新录制。"
        if(ok)
        {
            if(f4_cal.mode!="verify")
                f4_cal.profile := profile
            own := f4_json_field(raw,"instrument",f4_cal.own)
            if(own="HarmonicKey" || own="LeapingSpiritPiano" || own="Lyre")
                f4_cal.own := own
            f4_cal.invalid := f4_cal.mode="import"
            if(f4_cal.invalid)
                f4_cal.joint := 0
            f4_calibration_save()
        }
        else if(f4_cal.mode="verify" && !f4_cal.cancelled && !InStr(f4_json_field(raw,"error",""),"JobCancelled"))
        {
            f4_cal.invalid := 1, f4_cal.joint := 0
            f4_calibration_save()
        }
        f4_cal.report := f4_cal.jobDir
        f4_close_process_tree(f4_cal.jobHandle), f4_cal.jobHandle := 0
        f4_cal.busy := 0, f4_cal.pid := 0
        f4_cal.nextKey := ""
        SetTimer, f4_calibration_poll, Off
        f4_calibration_notice(message, ok && f4_cal.mode="import" ? "请检查校准，确认当前音量与录制时一致。" : f4_json_field(raw,"error",""))
        return
    }
    progressPath := f4_cal.jobDir "\progress.json"
    if(FileExist(progressPath))
    {
        FileRead, raw, *P65001 %progressPath%
        message := f4_json_field(raw,"message","")
        f4_cal.acceptedTrials := f4_json_field(raw,"accepted_trials",f4_cal.acceptedTrials)
        f4_cal.requiredTrials := f4_json_field(raw,"required_trials",f4_cal.requiredTrials)
        f4_cal.nextKey := !f4_cal.cancelled && f4_json_field(raw,"ready_for_note",0) ? f4_json_field(raw,"next_key","") : ""
        if(message!="")
            f4_calibration_notice(f4_cal.cancelled ? "正在停止校准" : "声音校准进行中", message)
    }
    Process, Exist, % f4_cal.pid
    if(!ErrorLevel)
    {
        f4_close_process_tree(f4_cal.jobHandle), f4_cal.jobHandle := 0
        f4_cal.busy := 0, f4_cal.pid := 0
        SetTimer, f4_calibration_poll, Off
        f4_calibration_notice("声音校准未完成", "组件已退出；可打开诊断文件夹查看记录后重试。")
    }
    else if(A_TickCount-f4_cal.started>480000 || (f4_cal.cancelled && A_TickCount-f4_cal.cancelled>8000))
    {
        f4_close_process_tree(f4_cal.jobHandle), f4_cal.jobHandle := 0
        f4_cal.busy := 0, f4_cal.pid := 0
        SetTimer, f4_calibration_poll, Off
        f4_calibration_notice("校准已停止", "原校准文件未被覆盖，诊断信息已保留。")
    }
}

f4_calibration_cancel()
{
    global f4_cal
    if(!IsObject(f4_cal) || !f4_cal.busy)
        return 0
    file := FileOpen(f4_cal.jobDir "\cancel", "w", "UTF-8-RAW")
    if(IsObject(file))
        file.Write("cancel"), file.Close()
    f4_cal.cancelled := A_TickCount
    f4_cal.nextKey := ""
    f4_calibration_notice("正在停止校准", "停止录音，原校准文件不会被覆盖。")
    return 1
}

f4_calibration_busy()
{
    global f4_cal
    return IsObject(f4_cal) && f4_cal.busy
}

f4_calibration_launch_flags()
{
    global f4_cal
    f4_calibration_init()
    flags := " --use-bundled-bank --self-instrument " f4_cal.own
    if(!f4_cal.invalid && f4_cal.profile!="" && FileExist(f4_cal.profile))
    {
        flags .= " --self-calibration """ f4_cal.profile """"
        if(f4_cal.joint)
            flags .= " --joint-calibrated-echo"
    }
    return flags
}

f4_calibration_shutdown()
{
    global f4_cal, f4_host_cached, f4_host_directory
    if(f4_calibration_busy())
    {
        f4_calibration_cancel()
        Process, WaitClose, % f4_cal.pid, 4
        f4_close_process_tree(f4_cal.jobHandle), f4_cal.jobHandle := 0
    }
    if(f4_host_directory!="" && InStr(f4_host_directory,A_Temp "\DomisoFollower-4.6.6-")=1)
    {
        FileDelete, % f4_host_cached
        FileRemoveDir, % f4_host_directory
    }
}

f4_own_process_tree(pid)
{
    ; A one-file helper has a bootloader and a child. Closing this job kills
    ; both, including if a native audio driver hangs during cancellation.
    job := DllCall("CreateJobObject", "Ptr",0, "Ptr",0, "Ptr")
    if(!job)
        return 0
    size := A_PtrSize=8 ? 144 : 112
    VarSetCapacity(limits,size,0)
    NumPut(0x2000,limits,16,"UInt")
    if(!DllCall("SetInformationJobObject","Ptr",job,"Int",9,"Ptr",&limits,"UInt",size))
    {
        DllCall("CloseHandle","Ptr",job)
        return 0
    }
    process := DllCall("OpenProcess","UInt",0x0101,"Int",0,"UInt",pid,"Ptr")
    ok := process && DllCall("AssignProcessToJobObject","Ptr",job,"Ptr",process)
    if(process)
        DllCall("CloseHandle","Ptr",process)
    if(!ok)
    {
        DllCall("CloseHandle","Ptr",job)
        return 0
    }
    return job
}

f4_close_process_tree(handle)
{
    if(handle)
        DllCall("CloseHandle","Ptr",handle)
}

f4_json_field(raw, key, fallback:="")
{
    pattern := """" key """\s*:\s*(""((?:\\.|[^""\\])*)""|true|false|null|-?\d+(?:\.\d+)?)"
    if(!RegExMatch(raw,pattern,match))
        return fallback
    if(SubStr(match1,1,1)!=Chr(34))
        return match1="true" ? 1 : match1="false" ? 0 : match1="null" ? fallback : match1+0
    text := match2, output := "", i := 1
    while(i<=StrLen(text))
    {
        character := SubStr(text,i++,1)
        if(character=Chr(92))
        {
            escaped := SubStr(text,i++,1)
            if(escaped="u" && RegExMatch(SubStr(text,i,4),"^[0-9A-Fa-f]{4}$"))
                character := Chr("0x" SubStr(text,i,4)), i += 4
            else
                character := escaped="n" ? "`n" : escaped="r" ? "`r" : escaped="t" ? "`t" : escaped
        }
        output .= character
    }
    return output
}

f4_calibration_show(showWindow:=1)
{
    global f4_cal, F4OwnSelection, F4JointSelection, F4NativeStatus
    f4_calibration_init()
    if(f4_cal.native && WinExist("ahk_id " f4_cal.native))
    {
        if(showWindow)
            Gui, F4Cal:Show
        return
    }
    Gui, F4Cal:New, +OwnerMain +ToolWindow hwndnativeHwnd, F4 声音校准
    f4_cal.native := nativeHwnd
    Gui, F4Cal:Font, s10, Segoe UI
    Gui, F4Cal:Add, Text, x20 y20 w500, 我使用的乐器
    Gui, F4Cal:Add, DropDownList, x20 y46 w500 AltSubmit vF4OwnSelection gf4_native_own, 谐律键琴|跃律琴|风物之诗琴
    ownIndex := f4_cal.own="Lyre" ? 3 : f4_cal.own="LeapingSpiritPiano" ? 2 : 1
    GuiControl, F4Cal:Choose, F4OwnSelection, %ownIndex%
    Gui, F4Cal:Add, Checkbox, x20 y88 w500 vF4JointSelection gf4_native_joint, 联合识别（完成校准后可开启）
    GuiControl, F4Cal:, F4JointSelection, % f4_cal.joint
    Gui, F4Cal:Add, Text, x20 y124 w500 h64, 开始校准会关闭 F4 跟弹。只保留自己的乐器声音，21 个音各弹两次，间隔至少 5.9 秒。检查只需三个音各两次。F8 可停止，校准完成后再开启 F4。
    Gui, F4Cal:Add, Button, x20 y196 w120 h32 gf4_native_record, 开始校准
    Gui, F4Cal:Add, Button, x150 y196 w120 h32 gf4_native_verify, 检查校准
    Gui, F4Cal:Add, Button, x280 y196 w110 h32 gf4_native_import, 导入校准
    Gui, F4Cal:Add, Button, x400 y196 w120 h32 gf4_native_cancel, 停止录制
    Gui, F4Cal:Add, Text, x20 y244 w500 h100 vF4NativeStatus, % f4_cal.status "`n" f4_cal.progress
    Gui, F4Cal:Add, Button, x20 y355 w160 h32 gf4_native_diagnostics, 打开诊断文件夹
    if(showWindow)
        Gui, F4Cal:Show, w540 h410
}

f4_native_record(a:="",b:="",c:="") {
    f4_calibration_action("f4Calibrate")
}
f4_native_verify(a:="",b:="",c:="") {
    f4_calibration_action("f4Verify")
}
f4_native_import(a:="",b:="",c:="") {
    f4_calibration_action("f4CalibrationImport")
}
f4_native_cancel(a:="",b:="",c:="") {
    f4_calibration_action("f4CalibrationCancel")
}
f4_native_diagnostics(a:="",b:="",c:="") {
    f4_calibration_action("f4Diagnostics")
}
f4_native_own(a:="",b:="",c:="") {
    global F4OwnSelection
    Gui, F4Cal:Submit, NoHide
    f4_calibration_action("f4OwnInstrument",["HarmonicKey","LeapingSpiritPiano","Lyre"][F4OwnSelection])
}
f4_native_joint(a:="",b:="",c:="") {
    global F4JointSelection
    Gui, F4Cal:Submit, NoHide
    f4_calibration_action("f4Joint",F4JointSelection)
}

;@Ahk2Exe-IgnoreBegin
f4_calibration_self_test()
{
    global f4_cal, domiso_ui_test, domiso_test_dir, desktopStatus
    productionRoot := f4_calibration_user_root()
    EnvGet, actualLocalData, LOCALAPPDATA
    if(!f4_calibration_absolute_path(productionRoot) || productionRoot!=RTrim(actualLocalData,"\") "\Domiso\F4")
    {
        FileAppend, FAIL: normal-launch calibration root does not match the Windows user folder`n, *
        return 0
    }
    if(f4_calibration_absolute_path("\Domiso\F4") || f4_calibration_absolute_path("D:Domiso\F4")
        || !f4_calibration_absolute_path("D:\声音\F4") || !f4_calibration_absolute_path("\\server\share\F4"))
        return 0
    path := "D:\声音\new\profile.json"
    raw := "{""ok"":true,""pid"":1234,""message"":" web_ui_json_string("完成`n" path) "}"
    if(f4_json_field(raw,"ok",0)!=1 || f4_json_field(raw,"pid",0)!=1234)
        return 0
    if(f4_json_field(raw,"message")!="完成`n" path || f4_json_field(raw,"missing","fallback")!="fallback")
        return 0
    if(f4_json_field("{""ok"":false}","ok",1)!=0)
        return 0
    previousDirectory := A_WorkingDir
    testRoot := A_Temp "\Domiso-calibration-controller-test-" DllCall("GetCurrentProcessId")
    FileCreateDir, %testRoot%
    SetWorkingDir, %testRoot%
    domiso_ui_test := 1, domiso_test_dir := testRoot, f4_cal := ""
    Gui, main:New
    Gui, main:Add, Text, vdesktopStatus
    jobHandle := 0, helperPid := 0, grandchildPid := 0
    try
    {
        f4_calibration_init()
        f4_calibration_show(0)
        if(f4_calibration_state().canVerify || InStr(f4_calibration_launch_flags(),"--self-calibration"))
            throw Exception("fresh installation must not use a profile")
        profilePath := testRoot "\profile.json"
        file := FileOpen(profilePath,"w","UTF-8-RAW"), file.Write("{}"), file.Close()
        f4_cal.jobDir := testRoot, f4_cal.mode := "import", f4_cal.busy := 1
        result := {ok:1,profile_path:profilePath,instrument:"Lyre",message:"imported"}
        f4_calibration_test_result(testRoot,result)
        f4_calibration_poll()
        state := f4_calibration_state()
        if(!state.canVerify || state.jointAvailable || f4_cal.own!="Lyre" || f4_cal.busy)
            throw Exception("import must remain pending current-device verification")
        f4_calibration_action("f4Joint","1")
        if(f4_cal.joint)
            throw Exception("unverified joint recognition must stay disabled")
        f4_cal.mode := "verify", f4_cal.busy := 1
        f4_calibration_poll()
        f4_calibration_action("f4Joint","1")
        if(!f4_calibration_state().jointAvailable || !InStr(f4_calibration_launch_flags(),"--joint-calibrated-echo"))
            throw Exception("successful verification must enable the selected profile")
        result.ok := 0, result.error := "JobCancelled: F8_before_required_trials"
        f4_calibration_test_result(testRoot,result)
        f4_cal.mode := "verify", f4_cal.busy := 1
        f4_calibration_poll()
        if(!f4_calibration_state().jointAvailable || !f4_cal.joint)
            throw Exception("cancelled verification must preserve the existing calibration state")
        result.error := "gain_changed"
        result.ok := 0, result.message := "volume mismatch"
        f4_calibration_test_result(testRoot,result)
        f4_cal.mode := "verify", f4_cal.busy := 1
        f4_calibration_poll()
        if(!f4_calibration_state().canVerify || f4_calibration_state().jointAvailable || f4_cal.joint || InStr(f4_calibration_launch_flags(),"--self-calibration"))
            throw Exception("failed verification must preserve the file but disable its use")
        ; Exercise normal initialization rather than the UI-test directory
        ; override which hid the original missing-drive regression.
        domiso_ui_test := 0, f4_cal := ""
        f4_calibration_init()
        if(f4_cal.root!=productionRoot)
            throw Exception("normal initialization did not resolve the real user folder")
        f4_cal.root .= "\launch-regression-" DllCall("GetCurrentProcessId")
        missingProfile := testRoot "\deliberately-missing-profile.json"
        if(FileExist(missingProfile))
            throw Exception("unexpected pre-existing regression input")
        ; Import of a missing file is deterministic and never opens audio.
        ; It exercises the real job writer, helper launch, and status reader.
        if(!f4_calibration_start("import",missingProfile))
            throw Exception("real calibration helper job did not launch")
        actualJobDir := f4_cal.jobDir
        deadline := A_TickCount+15000
        while(f4_cal.busy && A_TickCount<deadline)
        {
            Sleep, 50
            f4_calibration_poll()
        }
        FileRead, actualResult, % actualJobDir "\result.json"
        if(f4_cal.busy || !InStr(f4_json_field(actualResult,"error",""),"FileNotFoundError"))
            throw Exception("real helper did not return the expected file validation error")
        FileRead, actualJob, % actualJobDir "\job.json"
        for _, field in ["output_dir","profile_path","result_path","progress_path","cancel_path"]
            if(!f4_calibration_absolute_path(f4_json_field(actualJob,field,"")))
                throw Exception("drive-relative job path escaped validation: " field)
        FileAppend, % "PASS: normal-launch user folder and actual helper job round trip | " actualJobDir "`n", *
        ; A harmless AHK process launches a harmless descendant. This checks
        ; the Windows job used to stop a frozen helper's full process tree.
        childScript := testRoot "\child.ahk"
        code := "#NoTrayIcon`n#SingleInstance Off`n"
            . "if(A_Args.Length()) {`nFileAppend, % DllCall(""GetCurrentProcessId""), % A_ScriptDir ""\grandchild.pid""`nSleep, 30000`nExitApp`n}`n"
            . "Sleep, 500`nRun, % Chr(34) A_AhkPath Chr(34) "" "" Chr(34) A_ScriptFullPath Chr(34) "" child"",, Hide`nSleep, 30000`nExitApp`n"
        file := FileOpen(childScript,"w","UTF-8"), file.Write(code), file.Close()
        Run, % Chr(34) A_AhkPath Chr(34) " " Chr(34) childScript Chr(34), %testRoot%, Hide UseErrorLevel, helperPid
        jobHandle := f4_own_process_tree(helperPid)
        if(!jobHandle)
            throw Exception("could not own a helper process")
        deadline := A_TickCount+5000
        while(!FileExist(testRoot "\grandchild.pid") && A_TickCount<deadline)
            Sleep, 25
        FileRead, grandchildPid, % testRoot "\grandchild.pid"
        if(!(grandchildPid+0))
            throw Exception("test descendant did not start")
        f4_close_process_tree(jobHandle), jobHandle := 0
        Process, WaitClose, %helperPid%, 2
        if(ErrorLevel)
            throw Exception("owned helper survived job closure")
        Process, WaitClose, %grandchildPid%, 2
        if(ErrorLevel)
            throw Exception("owned descendant survived job closure")
        FileAppend, PASS: profile import / verify / rejection and helper process-tree cleanup`n, *
        return 1
    }
    catch error
    {
        FileAppend, % "FAIL: F4 controller: " error.Message " | " error.What " | line " error.Line " | " error.Extra "`n", *
        return 0
    }
    finally
    {
        if(IsObject(f4_cal) && f4_cal.busy)
        {
            f4_calibration_cancel()
            f4_close_process_tree(f4_cal.jobHandle), f4_cal.jobHandle := 0
            f4_cal.busy := 0
            SetTimer, f4_calibration_poll, Off
        }
        f4_close_process_tree(jobHandle)
        if(helperPid)
            Process, Close, %helperPid%
        if(grandchildPid)
            Process, Close, %grandchildPid%
        Gui, main:Destroy
        Gui, F4Cal:Destroy
        SetWorkingDir, %previousDirectory%
    }
}

f4_calibration_test_result(root,result)
{
    file := FileOpen(root "\result.json","w","UTF-8-RAW")
    file.Write(web_ui_json(result)), file.Close()
}
;@Ahk2Exe-IgnoreEnd
