"""Final F4-only JS/host/compiled-AHK checks, with recording explicitly blocked.

Starts only --ui-test --web-ui-test --ui-test-no-seed. No game/audio operation
is authorized by this runner. Uses the existing real BridgeTest host protocol.
"""
from __future__ import annotations

import argparse
import configparser
import json
import os
import subprocess
import tempfile
import time
import traceback
from pathlib import Path

from test_lyrio_web_bridge import BridgeTest, ROOT, atomic_json, digest, number, same_path, truth


class F4CompiledTest(BridgeTest):
    def start(self):
        self.memory_supported = True  # Lyrio 1.0.0 includes persistent heard-melody memory
        if self.memory_supported:
            memory = Path(os.environ["LOCALAPPDATA"]) / "Lyrio/F4/heard-melodies.sqlite3"
            self.memory_db_before = {path: digest(path) for path in
                                     (memory, Path(str(memory) + "-wal"), Path(str(memory) + "-shm"))}
        # Check process image paths as well as the AHK window check in BridgeTest.
        found = subprocess.run(
            ["powershell", "-NoProfile", "-NonInteractive", "-Command",
             "@(Get-CimInstance Win32_Process | Where-Object { $_.Name -like 'Lyrio*' } | "
             "Select-Object ProcessId,ExecutablePath) | ConvertTo-Json -Compress"],
            capture_output=True, text=True, timeout=12, check=True,
            creationflags=subprocess.CREATE_NO_WINDOW)
        rows = json.loads(found.stdout) if found.stdout.strip() else []
        if isinstance(rows, dict):
            rows = [rows]
        matching = [p["ProcessId"] for p in rows if p.get("ExecutablePath") and same_path(p["ExecutablePath"], self.app)]
        self.check(not matching, f"exact compiled application has no active instance: {matching}")
        self.check(digest(self.app).lower() == self.args.expected_sha256.lower(), "final EXE matches the release SHA256")
        super().start()

    def ui(self, code, predicate, description):
        before = number(self.state().get("uiSequence"))
        self.check(self.script("(() => { " + code + "; return true; })()") is True, description + " sends through actual frontend")
        state = self.wait(lambda: (s if number(s.get("uiSequence")) > before and predicate(s) else None)
                          if (s := self.state()) else None, description + " native acknowledgement")
        self.check(not truth(state["playback"]["playing"]) and not truth(state["options"]["follow"])
                   and not truth(state["f4Calibration"]["busy"]), description + " keeps audio/game work inactive")
        self.trace.append({"action": description, "f4Calibration": state["f4Calibration"],
                           "f4Memory": state.get("f4Memory")})
        return state

    def isolated_ini(self):
        raw = (self.test_dir / "setting.ini").read_bytes()
        ini = configparser.ConfigParser()
        ini.read_string(raw.decode("utf-16" if raw.startswith(b"\xff\xfe") else "utf-8-sig"))
        return ini

    def memory_controls(self):
        memory = self.state().get("f4Memory")
        self.check(isinstance(memory, dict), "compiled state exposes independent f4Memory")
        self.check(truth(memory["enabled"]) and truth(memory["syncEnabled"]), "both heard-memory preferences default ON")
        self.check(not truth(memory["canSync"]) and memory["phase"] == "idle" and bool(memory["status"]),
                   "default ON preferences do not claim live prediction readiness")
        self.check(self.script("document.querySelector('.dm-f4-memory-enabled').checked && document.querySelector('.dm-f4-memory-sync').checked"),
                   "real renderer shows both new switches ON")

        state = self.ui("document.querySelector('.dm-f4-memory-enabled').click()",
                        lambda s: not truth(s["f4Memory"]["enabled"]), "heard-memory switch off")
        self.check(truth(state["f4Memory"]["syncEnabled"]), "memory toggle leaves independent sync preference unchanged")
        self.check(self.isolated_ini().get("f4", "heardMemory") == "0", "memory OFF saved in isolated INI")
        displayed = self.wait(lambda: self.script("document.querySelector('.dm-f4-memory-message').textContent") == state["f4Memory"]["status"],
                              "rendered memory status matches native state")
        self.check(displayed, "actual native memory status is displayed by frontend")

        state = self.ui("document.querySelector('.dm-f4-memory-sync').click()",
                        lambda s: not truth(s["f4Memory"]["syncEnabled"]), "repeated-phrase sync switch off")
        self.check(not truth(state["f4Memory"]["enabled"]), "sync toggle leaves independent memory preference unchanged")
        self.check(self.isolated_ini().get("f4", "heardSync") == "0", "sync OFF saved in isolated INI")

        state = self.ui("document.querySelector('.dm-f4-memory-enabled').click()",
                        lambda s: truth(s["f4Memory"]["enabled"]), "heard-memory switch restored")
        self.check(not truth(state["f4Memory"]["syncEnabled"]), "memory restore does not enable sync by itself")
        state = self.ui("document.querySelector('.dm-f4-memory-sync').click()",
                        lambda s: truth(s["f4Memory"]["syncEnabled"]), "repeated-phrase sync switch restored")
        ini = self.isolated_ini()
        self.check(ini.get("f4", "heardMemory") == "1" and ini.get("f4", "heardSync") == "1", "both ON preferences restored in isolated INI")
        self.check(self.wait(lambda: self.script("document.querySelector('.dm-f4-memory-enabled').checked && document.querySelector('.dm-f4-memory-sync').checked && Boolean(document.querySelector('.dm-f4-memory-message').textContent.trim())"),
                             "memory controls restored visually"), "restored switches and memory state are visible")
        self.check(not list((self.test_dir / "f4").glob("heard-melodies.sqlite3*")), "UI-only toggles create no memory database or sidecars")

    def run(self):
        self.start()
        self.check(self.script("document.title === 'Lyrio' && document.querySelector('.dm-brand').textContent.trim() === 'Lyrio'"), "Lyrio title and header branding")
        self.check(self.script("document.querySelector('.dm-brand svg path')?.getAttribute('d') === 'M3 10v4m4-7v10m5-14v18m5-14v10m4-7v4' && !document.querySelector('.dm-brand img')"), "original blue waveform remains in the Lyrio header")
        self.check(self.script("!document.body.innerText.toLowerCase().includes('domiso')"), "no legacy brand in visible interface")
        state = self.state()
        self.check(state["version"] == self.args.expected_version and truth(state["compiled"]),
                   f"actual state identifies compiled version {self.args.expected_version}")
        self.check(number(state["library"]["total"]) == 0 and not state["song"]["path"], "no-seed launch has no fixture song or playback")
        cal = state["f4Calibration"]
        self.check(cal["ownInstrument"] == "HarmonicKey", "clean isolated default is HarmonicKey")
        self.check(not truth(cal["jointEnabled"]) and not truth(cal["jointAvailable"])
                   and not truth(cal["canVerify"]) and not truth(cal["busy"]) and not cal["profileName"],
                   "clean compiled F4 state has no profile, joint recognition, or active recording")
        self.ui("document.querySelector('.dm-settings-button').click()", lambda s: s["page"] == "settings", "settings page click")
        self.check(self.script("document.querySelector('.dm-f4-joint').disabled && document.querySelector('.dm-f4-verify').disabled"),
                   "rendered joint/check controls are unavailable without a profile")
        if self.memory_supported:
            self.memory_controls()
        self.ui("const n = document.querySelector('.dm-f4-own-instrument'); n.value='Lyre'; n.dispatchEvent(new Event('change',{bubbles:true}))",
                lambda s: s["f4Calibration"]["ownInstrument"] == "Lyre", "own instrument selector")
        ini = self.isolated_ini()
        self.check(ini.get("f4", "ownInstrument") == "Lyre", "own instrument is persisted in isolated settings")

        # A disabled switch cannot be clicked. Send a hostile/replayed intent via
        # the real WebView IPC to ensure the native controller also rejects it.
        self.send("f4Joint", "1", lambda s: s["f4Calibration"]["status"] == "请先完成声音校准")
        self.check(not truth(self.state()["f4Calibration"]["jointEnabled"]), "native controller refuses joint recognition without calibration")
        self.ui("document.querySelector('.dm-f4-calibrate').click()",
                lambda s: s["f4Calibration"]["status"] == "界面测试模式", "start calibration button")
        self.check("未开启录音" in self.state()["f4Calibration"]["progress"], "record action reaches compiled test-mode guard")
        self.send("f4Verify", predicate=lambda s: s["f4Calibration"]["status"] == "界面测试模式")
        self.check(not truth(self.state()["f4Calibration"]["busy"]) and "未开启录音" in self.state()["f4Calibration"]["progress"],
                   "verify action is blocked in compiled test mode and remains idle")
        self.check(not (self.test_dir / "f4/sessions").exists(), "record/verify guard creates no capture job or recording directory")
        self.check(self.script("!document.querySelector('.dm-f4-calibrate').disabled && document.querySelector('.dm-f4-cancel').hidden && document.querySelector('.dm-f4-joint').disabled"),
                   "final rendered controls agree with guarded idle state")
        time.sleep(.25)  # Finish the real settings transition before capture.
        self.capture(self.args.capture)
        self.checks[-1]["name"] = "actual compiled settings page captured from the real WebView renderer"

    def close(self):
        # Verify the app obeys quit before the shared emergency cleanup runs.
        if self.process and self.process.poll() is None and self.bridge:
            try:
                self.script("chrome.webview.postMessage({action:'quit'});true")
            except (AssertionError, OSError):
                pass  # App may exit before the script response is consumed.
            clean = False
            try:
                clean = self.process.wait(timeout=6) == 0
            except subprocess.TimeoutExpired:
                pass
            self.checks.append({"name": "compiled parent exits cleanly on quit without forced termination", "passed": clean})
        super().close()
        if hasattr(self, "memory_db_before"):
            self.checks.append({"name": "real heard-melody database and sidecars remain unchanged",
                                "passed": all(digest(path) == before for path, before in self.memory_db_before.items())})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--expected-sha256", required=True)
    parser.add_argument("--expected-version", required=True)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    args.no_seed = True
    args.out = (args.out or ROOT / f"artifacts/lyrio-f4-compiled-{args.expected_version.replace('.', '')}").resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    args.capture = args.out / "f4-settings-compiled.png"
    failure = ""
    with tempfile.TemporaryDirectory(prefix="lyrio-f4-compiled-", ignore_cleanup_errors=True) as temporary:
        test = F4CompiledTest(args, Path(temporary))
        started = time.monotonic()
        try:
            test.run()
        except Exception:
            failure = traceback.format_exc()
        finally:
            try:
                test.close()
            except Exception:
                failure += "\nCleanup failure:\n" + traceback.format_exc()
        result = {"passed": not failure and bool(test.checks) and all(c["passed"] for c in test.checks),
                  "application": str(test.app), "application_sha256": digest(test.app),
                  "scope": "actual compiled JS/WebView/AHK; isolated no-seed UI-test mode; no audio/game jobs",
                  "launch_flags": ["--ui-test", "--web-ui-test", "--ui-test-game=genshin", "--ui-test-no-seed"],
                  "checks": test.checks, "failure": failure, "trace": test.trace,
                  "last_state": test.last_state, "host": getattr(test, "metadata", {}),
                  "duration_seconds": round(time.monotonic() - started, 2)}
        atomic_json(args.out / "result.json", result)
    print(json.dumps({"passed": result["passed"], "checks": len(test.checks), "failure": failure}, ensure_ascii=True))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
