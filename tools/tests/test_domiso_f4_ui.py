"""Focused F4 presentation/bridge checks with no recorder or game process.

Real WebView2 renders production assets against declared simulated job state.
Commands are inspected, never executed. A separate hidden AHK harness exercises
the exact production F4 dispatch/state fragments with harmless stub functions.
"""
from __future__ import annotations

import argparse
import base64
import ctypes
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
import traceback

ROOT = Path(__file__).resolve().parents[2]
DOMISO = ROOT / "Domiso"


def wait_for(predicate, label, timeout=15):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(.05)
    raise AssertionError("Timed out: " + label)


def atomic_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    temporary.replace(path)


def ahk_fragments(folder):
    source = (DOMISO / "WebUI.ahk").read_text(encoding="utf-8-sig")
    first = source.index('    else if(action="f4OwnInstrument"')
    last = source.index('    else if(action="mute"', first)
    dispatch = source[first:last].replace("else if", "if", 1)
    state_source = (DOMISO / "WebState.ahk").read_text(encoding="utf-8-sig")
    first = state_source.index("    state.f4Calibration :=")
    last = state_source.index("    state.instruments :=", first)
    projection = state_source[first:last]
    actions = ["f4OwnInstrument", "f4Joint", "f4Calibrate", "f4Verify", "f4CalibrationImport", "f4Diagnostics", "f4CalibrationCancel", "f4MemoryEnabled", "f4MemorySync"]
    calls = "\n".join(f'test_dispatch("{action}","value-{i}")' for i, action in enumerate(actions))
    expected = "|".join(f"{action}=value-{i}" for i, action in enumerate(actions))
    harness = f'''#NoEnv
#NoTrayIcon
#SingleInstance Off
global recorded := ""
{calls}
if(recorded!="{expected}")
    ExitApp, 2
state := test_state()
if(state.f4Calibration.ownInstrument!="Lyre" || state.f4Calibration.jointAvailable!=0 || state.f4Calibration.canVerify!=1 || state.busy!=1)
    ExitApp, 3
if(state.f4Memory.enabled!=1 || state.f4Memory.syncEnabled!=1 || state.f4Memory.storedPhrases!=7)
    ExitApp, 4
FileAppend, PASS: nine real F4 dispatch branches and state projection`n, *
ExitApp, 0
test_dispatch(action,value)
{{
{dispatch}
}}
test_state()
{{
    state := {{}}, busy := 0
{projection}
    return state
}}
f4_calibration_action(action,value)
{{
    global recorded
    recorded .= (recorded!="" ? "|" : "") action "=" value
}}
f4_calibration_state()
{{
    return {{ownInstrument:"Lyre",jointEnabled:0,jointAvailable:0,canVerify:1,busy:1,status:"测试状态",progress:"7 / 42",profileName:"测试.json",reportPath:""}}
}}
f4_memory_action(action,value)
{{
    f4_calibration_action(action,value)
}}
f4_memory_state()
{{
    return {{enabled:1,syncEnabled:1,status:"正在聆听现场旋律",phase:"searching",storedPhrases:7,learnedNotes:0,matchedPhrase:"",leadMs:0,uncertaintyMs:0,canSync:0,blockedReason:"no_match"}}
}}
'''
    script = folder / "f4-ui-fragments.ahk"
    script.write_text(harness, encoding="utf-8-sig")
    result = subprocess.run([str(DOMISO / "ahk_compiler/AutoHotkeyU64.exe"), "/ErrorStdOut", str(script)],
                            cwd=DOMISO, capture_output=True, timeout=10, creationflags=subprocess.CREATE_NO_WINDOW)
    assert result.returncode == 0 and b"PASS:" in result.stdout, (result.returncode, result.stdout, result.stderr)
    return result.stdout.decode("utf-8", errors="replace").strip()


def run(output):
    checks = []
    def check(condition, name):
        checks.append({"name": name, "passed": bool(condition)})
        if not condition:
            raise AssertionError(name)
    failure = ""
    with tempfile.TemporaryDirectory(prefix="domiso-f4-ui-", ignore_cleanup_errors=True) as temporary:
        bridge = Path(temporary)
        fragments = ahk_fragments(bridge)
        check(fragments.startswith("PASS:"), "production AHK dispatch/state fragments pass against no-I/O stubs")
        fixture = {"version": (DOMISO / "version.txt").read_text(encoding="utf-8-sig").strip(), "compiled": "1", "page": "settings", "busy": "0", "preparing": "0",
                   "f4Calibration": {"ownInstrument": "HarmonicKey", "jointEnabled": "0", "jointAvailable": "0",
                       "status": "尚未校准自己的乐器声音。", "busy": "0", "progress": "", "profileName": "", "canVerify": "0", "reportPath": ""},
                   "f4Memory": {"enabled": "1", "syncEnabled": "1", "status": "正在聆听，自动匹配记住的旋律", "phase": "searching", "storedPhrases": 0, "learnedNotes": 0, "matchedPhrase": "", "leadMs": 0, "uncertaintyMs": 0, "canSync": "0", "blockedReason": "等待现场可靠匹配"}}
        atomic_json(bridge / "state.json", fixture)
        parent = subprocess.Popen([os.sys.executable, "-c", "import time;time.sleep(150)"], creationflags=subprocess.CREATE_NO_WINDOW)
        host = subprocess.Popen([str(DOMISO / "ui_runtime/DomisoWebHost.exe"), "--bridge", str(bridge),
            "--parent", str(parent.pid), "--assets", str(DOMISO / "web"), "--test"], creationflags=subprocess.CREATE_NO_WINDOW)
        counter = 0
        seen = []
        try:
            wait_for(lambda: (bridge / "host-ready.json").exists(), "isolated WebView readiness")
            metadata = json.loads((bridge / "host-ready.json").read_text(encoding="utf-8"))
            def request(action, value):
                nonlocal counter
                counter += 1
                key = f"f4-ui-{counter:04}"
                path = bridge / "test-results" / (key + ".json")
                atomic_json(bridge / "test-requests" / (key + ".json"), {"action": action, "value": value})
                wait_for(path.exists, "host " + action)
                result = json.loads(path.read_text(encoding="utf-8"))
                assert result["ok"], result
                return result["result"]
            def script(code):
                return json.loads(request("script", code))
            def commands():
                result = []
                for path in sorted((bridge / "commands").glob("*.cmd")):
                    result.append({k: base64.b64decode(v).decode("utf-8") for k, v in
                        (line.split("\t") for line in path.read_text(encoding="utf-8").splitlines())})
                return result
            def command(action, value=None):
                found = wait_for(lambda: [row for row in commands() if row["action"] == action], action)[-1]
                check(value is None or found["value"] == value, "actual JS/host command " + action)
                seen.append(found)
            def publish(**changes):
                fixture["f4Calibration"].update(changes)
                publish_state("f4Calibration")
            def publish_memory(**changes):
                fixture["f4Memory"].update(changes)
                publish_state("f4Memory")
            def publish_state(section):
                for row in commands():
                    match = re.fullmatch(r"ui:([^:]+):(\d+)", row["extra"])
                    if match:
                        fixture["uiClient"], fixture["uiSequence"] = match[1], int(match[2])
                atomic_json(bridge / "state.json", fixture)
                expected = fixture[section].copy()
                wait_for(lambda: script(f"JSON.stringify(domisoUI.snapshot().state.{section})") == json.dumps(expected, separators=(",", ":"), ensure_ascii=False), "F4 state acknowledgement")
            wait_for(lambda: script("domisoUI.snapshot().page") == "settings", "settings page")
            check(script("document.querySelector('.dm-f4-own-instrument').options.length===3 && document.querySelector('.dm-follow-instrument').options.length===5"), "own instrument and peer target remain separate selectors")
            check(script("document.querySelector('.dm-f4-joint').disabled && document.querySelector('.dm-f4-verify').disabled && !document.querySelector('.dm-f4-calibrate').disabled"), "no-profile state disables joint/check but allows calibration")
            check(script("['.dm-f4-memory-enabled','.dm-f4-memory-sync'].every(s=>document.querySelector(s).checked && !document.querySelector(s).disabled)"), "both live-memory switches are on and usable without a calibration profile")
            check(script("document.querySelector('.dm-f4-memory-message').textContent.includes('正在聆听') && document.querySelector('.dm-f4-memory-count').textContent.includes('无需打开乐谱')"), "unmatched memory state shows listening without a fabricated match")
            request("capture", str(output / "f4-settings-idle.png"))
            script("document.querySelector('.dm-f4-memory-enabled').click();true")
            command("f4MemoryEnabled", "0")
            publish_memory(enabled="0", status="已暂停新增现场记忆", phase="disabled")
            check(script("!document.querySelector('.dm-f4-memory-enabled').checked && document.querySelector('.dm-f4-memory-sync').checked"), "memory preference acknowledges independently from sync preference")
            script("document.querySelector('.dm-f4-memory-sync').click();true")
            command("f4MemorySync", "0")
            publish_memory(syncEnabled="0")
            check(script("!document.querySelector('.dm-f4-memory-sync').checked"), "sync preference acknowledges string-zero state")
            publish_memory(enabled="1", syncEnabled="1", phase="locked", storedPhrases=7, learnedNotes=12,
                           matchedPhrase="a"*32, leadMs=55, uncertaintyMs=4, canSync="1", status="已匹配 · 同步补偿 55 ms", blockedReason="已匹配可靠的重复片段")
            check(script("document.querySelector('.dm-f4-memory-message').textContent==='已匹配 · 同步补偿 55 ms' && document.querySelector('.dm-f4-memory-count').textContent==='已记住 7 个片段'"), "matched memory status and stored phrase count use the reported state")
            request("capture", str(output / "f4-settings-memory-matched-simulated.png"))
            publish_memory(canSync="0", leadMs=0, status="已匹配，正在确认实际出音延迟", blockedReason="正在等待自己的真实琴声")
            check(script("document.querySelector('.dm-f4-memory-message').textContent.includes('正在确认实际出音延迟') && !document.querySelector('.dm-f4-memory-message').textContent.includes('同步补偿')"), "matched passage without measured own delay displays waiting rather than synchronization")
            script("(()=>{let s=document.querySelector('.dm-f4-own-instrument');s.value='Lyre';s.dispatchEvent(new Event('change',{bubbles:true}));return true})()")
            command("f4OwnInstrument", "Lyre")
            publish(ownInstrument="Lyre")
            script("document.querySelector('.dm-f4-calibrate').click();true")
            command("f4Calibrate", "")
            publish(busy="1", status="界面验证：正在录制自己的乐器。", progress="已录制 7 / 42 次，请继续。")
            check(script("['.dm-f4-own-instrument','.dm-f4-calibrate','.dm-f4-import','.dm-follow','.dm-play','.dm-f4-memory-enabled','.dm-f4-memory-sync'].every(s=>document.querySelector(s).disabled) && !document.querySelector('.dm-f4-cancel').hidden"), "busy recording locks conflicting controls and exposes stop")
            check(script("document.querySelector('.dm-f4-meter').value===7 && document.querySelector('.dm-f4-meter').max===42"), "progress meter uses reported count, not fabricated elapsed time")
            request("capture", str(output / "f4-settings-recording-simulated.png"))
            script("document.querySelector('.dm-f4-cancel').click();true")
            command("f4CalibrationCancel", "")
            publish(busy="0", status="界面验证：校准已就绪。", progress="", profileName="界面验证校准.json", canVerify="1", jointAvailable="1")
            script("document.querySelector('.dm-f4-joint').click();true")
            command("f4Joint", "1")
            publish(jointEnabled="1")
            for selector, action in ((".dm-f4-verify", "f4Verify"), (".dm-f4-import", "f4CalibrationImport"), (".dm-f4-diagnostics", "f4Diagnostics")):
                script(f"document.querySelector('{selector}').click();true")
                command(action, "")
            publish(jointEnabled="0", jointAvailable="0", canVerify="1", status="界面验证：检查未通过，请恢复音量后再次检查。")
            check(script("document.querySelector('.dm-f4-joint').disabled && !document.querySelector('.dm-f4-verify').disabled && !document.querySelector('.dm-f4-joint').checked"), "failed check permits recheck while blocking joint recognition")
            check(script("document.querySelector('.dm-f4-cancel').hidden && document.querySelector('.dm-f4-meter').hidden"), "string zero idle state clears recording affordances")
            geometry = script("(()=>{let p=document.querySelector('.dm-settings'),c=document.querySelector('.dm-f4-settings'),m=document.querySelector('.dm-f4-memory').getBoundingClientRect(),r=p.getBoundingClientRect();return {viewport:[innerWidth,innerHeight],scrollWidth:p.scrollWidth,clientWidth:p.clientWidth,cardWidth:c.getBoundingClientRect().width,memoryVisible:m.top>=r.top && m.bottom<=r.bottom}})()")
            check(geometry["scrollWidth"] <= geometry["clientWidth"] + 1, "default F4 card has no horizontal overflow")
            check(geometry["memoryVisible"], "default height shows both memory switches and status")
            atomic_json(output / "geometry.json", geometry)
            request("capture", str(output / "f4-settings-recheck-simulated.png"))
            # Resize this owned test HWND only; never alter another window.
            dpi = metadata["dpi"] / 96
            user32 = ctypes.WinDLL("user32", use_last_error=True)
            user32.SetThreadDpiAwarenessContext.restype = ctypes.c_void_p
            previous_dpi = user32.SetThreadDpiAwarenessContext(ctypes.c_void_p(-4))
            user32.MoveWindow(ctypes.c_void_p(metadata["hwnd"]), 20, 20, round(760*dpi), round(640*dpi), True)
            if previous_dpi:
                user32.SetThreadDpiAwarenessContext(ctypes.c_void_p(previous_dpi))
            time.sleep(.2)
            compact = script("({width:innerWidth,height:innerHeight,scale:devicePixelRatio})")
            # Moving to the test position can cross monitors with a new DPI.
            # Apply the requested logical size using the destination scale.
            if abs(compact["width"] - 760) > 2 or abs(compact["height"] - 640) > 2:
                previous_dpi = user32.SetThreadDpiAwarenessContext(ctypes.c_void_p(-4))
                user32.MoveWindow(ctypes.c_void_p(metadata["hwnd"]), 20, 20, round(760*compact["scale"]), round(640*compact["scale"]), True)
                if previous_dpi:
                    user32.SetThreadDpiAwarenessContext(ctypes.c_void_p(previous_dpi))
                wait_for(lambda: script("Math.abs(innerWidth-760)<=2 && Math.abs(innerHeight-640)<=2"), "compact resize on destination monitor")
                compact = script("({width:innerWidth,height:innerHeight,scale:devicePixelRatio})")
            check(abs(compact["width"] - 760) <= 2 and abs(compact["height"] - 640) <= 2, "compact resize verified in CSS pixels at the host DPI")
            atomic_json(output / "compact-geometry.json", compact)
            check(script("(()=>{let p=document.querySelector('.dm-settings'),r=p.getBoundingClientRect(),m=document.querySelector('.dm-f4-memory').getBoundingClientRect();return p.scrollWidth<=p.clientWidth+1 && m.top>=r.top && m.bottom<=r.bottom})()"), "compact actual WebView window keeps horizontal bounds and memory controls visible")
            request("capture", str(output / "f4-settings-compact.png"))
            script("document.querySelector('.dm-f4-guide').scrollIntoView({block:'center',behavior:'instant'});true")
            check(script("(()=>{let p=document.querySelector('.dm-settings').getBoundingClientRect(),g=document.querySelector('.dm-f4-guide'),r=g.getBoundingClientRect(),footer=document.querySelector('.dm-player').getBoundingClientRect();return !!g.closest('.dm-settings') && r.top>=p.top && r.bottom<=p.bottom+1 && r.bottom<=footer.top+1 && g.textContent.includes('5.9') && g.textContent.includes('F8')})()"), "calibration instructions remain reachable by scrolling inside settings above the player footer")
            request("capture", str(output / "f4-settings-compact-calibration-scrolled.png"))
            check({row["action"] for row in seen} == {"f4OwnInstrument", "f4Joint", "f4Calibrate", "f4Verify", "f4CalibrationImport", "f4Diagnostics", "f4CalibrationCancel", "f4MemoryEnabled", "f4MemorySync"}, "all nine production F4 actions travel through the real host")
        except Exception:
            failure = traceback.format_exc()
        finally:
            (bridge / "shutdown").write_text("1", encoding="ascii")
            try:
                host.wait(timeout=5)
            except subprocess.TimeoutExpired:
                host.terminate(); host.wait(timeout=3)
            parent.terminate(); parent.wait(timeout=3)
            check(host.poll() is not None, "owned renderer exits after isolated test")
    result = {"passed": not failure and all(item["passed"] for item in checks), "checks": checks, "failure": failure,
              "scope": "real WebView/JS/host with simulated calibration and memory state, AHK dispatch/state stubs; no real audio/game job",
              "commands": seen}
    atomic_json(output / "result.json", result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts/domiso-f4-ui-466")
    args = parser.parse_args()
    output = args.out.resolve(); output.mkdir(parents=True, exist_ok=True)
    result = run(output)
    print(json.dumps({"passed": result["passed"], "checks": len(result["checks"]), "failure": result["failure"]}, ensure_ascii=False))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
