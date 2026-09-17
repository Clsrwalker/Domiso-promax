"""Real AutoHotkey manual-export dialog lifecycle against the frozen worker."""
from __future__ import annotations
import argparse
import ctypes
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from test_domiso_midi_prepare import write_fixture

ROOT = Path(__file__).resolve().parents[1]


def function(text, name):
    match = re.search(r"(?ms)^" + name + r"\([^\n]*\)\r?\n\{.*?^\}", text)
    if not match:
        raise AssertionError(name)
    return match.group(0)


def verify(exe: Path, hidden: bool = False) -> dict:
    direct = (ROOT / "Domiso/MidiDirect.ahk").read_text(encoding="utf-8-sig")
    converter = ROOT / "Domiso/MidiConvert.ahk"
    helpers = "\n\n".join(function(direct, name) for name in ["midi_worker_launch", "midi_worker_close", "midi_direct_recipe_list", "midi_direct_default_recipe", "midi_direct_valid_recipe", "midi_direct_is_file"])
    interpreter = ROOT / "Domiso/ahk_compiler/AutoHotkeyU64.exe"
    with tempfile.TemporaryDirectory(prefix="domiso_manual_ui_") as directory:
        work = Path(directory)
        if hidden:
            # Preserve actual dialog controls and lifecycle; suppress only its
            # presentation so visual QA in another process is not interrupted.
            source = converter.read_text(encoding="utf-8-sig")
            source = source.replace("Gui, midi:Show\n", "Gui, midi:Show, Hide\n")
            source = source.replace("Gui, midi:Show, x", "Gui, midi:Show, Hide x")
            source = source.replace("WinActivate, ahk_id %hMidiConvertGui%", "; hidden test presentation")
            converter = work / "MidiConvert.ahk"
            converter.write_text(source, encoding="utf-8-sig")
        midi = work / "音乐 & %PATH% (test).mid"
        write_fixture(midi)
        # This harness loads the real UI and launch helpers. Only the engine
        # discovery path and unrelated main-player callbacks are isolated.
        header = r'''
#Requires AutoHotkey v1.1.34
#NoEnv
#SingleInstance Off
SetBatchLines, -1
SetWorkingDir, %A_ScriptDir%
FileEncoding, UTF-8
OnExit, test_exit
current_game := "genshin"
midi_convert_show()
test_assert(hMidiConvertGui && WinExist("ahk_id " hMidiConvertGui),"dialog opens")
GuiControlGet, recipe, midi:, midi_convert_recipe
test_assert(recipe="literal_melodylock","default recipe")
GuiControl, midi:Choose, midi_convert_target_index, 4
midi_convert_refresh_recipes()
GuiControlGet, recipeHwnd, midi:Hwnd, midi_convert_recipe
recipeCount := DllCall("SendMessage","Ptr",recipeHwnd,"UInt",0x146,"Ptr",0,"Ptr",0)
test_assert(recipeCount=32,"all export recipes")
GuiControl, midi:Choose, midi_convert_target_index, 1
midi_convert_refresh_recipes()
GuiControl, midi:, midi_convert_file, % A_ScriptDir "\音乐 & %PATH% (test).mid"
GuiControl, midi:, midi_convert_out_dir, % A_ScriptDir "\output & test\"
midi_convert_start()
test_assert(midi_convert_running && midi_convert_job.handle,"worker starts")
firstPID := midi_convert_job.pid
midi_convert_show()
test_assert(midi_convert_running && midi_convert_job.pid=firstPID,"reopen retains worker")
deadline := A_TickCount+20000
while(midi_convert_running && A_TickCount<deadline)
{
    midi_convert_update()
    Sleep, 30
}
test_assert(!midi_convert_running && !IsObject(midi_convert_job),"completion closes handle")
GuiControlGet, selected, midi:, midi_convert_results
test_assert(FileExist(selected) && InStr(selected,".txt"),"completed TXT selected")
test_assert(InStr(midi_read_tail(midi_convert_log_file,20000),"STATUS=done"),"UTF8 internal log")
midi_convert_layout(640,380)
midi_convert_logs_visible := 1
midi_convert_layout(640,380)
GuiControlGet, logPos, midi:Pos, midi_convert_log
test_assert(logPosY>=0 && logPosY+logPosH<=380,"short viewport log fits")
GuiControl, midi:Choose, midi_convert_target_index, 4
midi_convert_refresh_recipes()
midi_convert_start()
held := DllCall("OpenProcess","UInt",0x100000,"Int",0,"UInt",midi_convert_job.pid,"Ptr")
cancelledGeneration := midi_convert_generation
midi_convert_cancel()
test_assert(DllCall("WaitForSingleObject","Ptr",held,"UInt",5000,"UInt")=0,"cancel terminates exact worker")
DllCall("CloseHandle","Ptr",held)
test_assert(!midi_convert_running && !IsObject(midi_convert_job),"cancel clears state")
midi_convert_start()
test_assert(midi_convert_generation>cancelledGeneration,"new export advances generation")
newJob := midi_convert_job
GuiControl, midi:, midi_convert_status, current export sentinel
midi_convert_finish(0,cancelledGeneration)
GuiControlGet, actualStatus, midi:, midi_convert_status
test_assert(actualStatus="current export sentinel" && midi_convert_job=newJob && midi_convert_running,"stale completion preserves new export")
held := DllCall("OpenProcess","UInt",0x100000,"Int",0,"UInt",midi_convert_job.pid,"Ptr")
Gosub, midiGuiClose
test_assert(DllCall("WaitForSingleObject","Ptr",held,"UInt",5000,"UInt")=0,"dialog close terminates worker")
DllCall("CloseHandle","Ptr",held)
midi_convert_show()
GuiControl, midi:, midi_convert_file, % A_ScriptDir "\音乐 & %PATH% (test).mid"
GuiControl, midi:, midi_convert_out_dir, % A_ScriptDir "\output & test\"
GuiControl, midi:Choose, midi_convert_target_index, 4
midi_convert_refresh_recipes()
midi_convert_start()
FileAppend, % midi_convert_job.pid, % A_ScriptDir "\exit_worker.pid"
FileAppend, PASS: real manual MIDI GUI lifecycle`n, *
ExitApp, 0
Return

test_exit:
midi_convert_cancel(0)
ExitApp
Return

test_assert(ok,name)
{
    if(!ok)
    {
        FileAppend, % "FAIL: " name "`n", *
        ExitApp, 2
    }
}
game_profile_midi_target(game)
{
    return game
}
GuiDropFiles(a,b,c,d,e)
{
}
'''
        if hidden:
            header = header.replace("#NoEnv", "#NoEnv\nDetectHiddenWindows, On")
        header += '\nmidi_direct_engine()\n{\n    return {"command":midi_q("' + str(exe) + '"),"path":"' + str(exe) + '"}\n}\n'
        source = header + '\n' + helpers + '\n#Include ' + str(converter) + '\n'
        harness = work / "manual_export_test.ahk"
        harness.write_text(source, encoding="utf-8-sig")
        result = subprocess.run([str(interpreter), "/ErrorStdOut", str(harness)], cwd=work,
                                capture_output=True, timeout=35, creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
        output = result.stdout.decode("utf-8",errors="replace") + result.stderr.decode("utf-8",errors="replace")
        if result.returncode or "PASS:" not in output:
            raise AssertionError(f"AHK manual GUI test failed {result.returncode}:\n{output}")
        pid = int((work / "exit_worker.pid").read_text(encoding="utf-8-sig"))
        kernel32 = ctypes.WinDLL("kernel32",use_last_error=True)
        kernel32.OpenProcess.restype = ctypes.c_void_p
        kernel32.WaitForSingleObject.argtypes = [ctypes.c_void_p,ctypes.c_ulong]
        kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
        handle = kernel32.OpenProcess(0x100000,False,pid)
        if handle:
            try:
                assert kernel32.WaitForSingleObject(handle,5000)==0,"Worker survived main-app exit"
            finally:
                kernel32.CloseHandle(handle)
        assert "midi_convert_cancel(0)" in (ROOT / "Domiso/DoMiSo.ahk").read_text(encoding="utf-8-sig")
        return {"ok": True,"real_ahk_ui": True,"hidden_presentation":hidden,"real_packaged_engine":str(exe),"checks":16,"output":output.strip(),"exit_worker_terminated":True}


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("executable",type=Path)
    parser.add_argument("--report",type=Path)
    parser.add_argument("--hidden",action="store_true")
    args=parser.parse_args()
    result=verify(args.executable.resolve(strict=True),hidden=args.hidden)
    if args.report:
        args.report.write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding="utf-8")
    print(result["output"])
