"""Real JS -> WebView2 host -> AHK integration, isolated from game output.

Source: python tools/tests/test_domiso_web_bridge.py
Package: python tools/tests/test_domiso_web_bridge.py --exe <package/DoMiSo.exe>

The app is started only with --ui-test --web-ui-test. That mode suspends native
hotkeys, disables startup music/HUD output, blocks play/follow/key tests in the
dispatcher, and redirects settings/cache to a per-PID temporary directory.
This runner refuses to replace an already-running instance of the same app.
It uses the real host's test script hook; it never writes AHK command files.
"""
from __future__ import annotations

import argparse
import ctypes
from ctypes import wintypes
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import traceback
from typing import Any, Callable

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "Domiso" / "DoMiSo.ahk"
AHK = ROOT / "Domiso" / "ahk_compiler" / "AutoHotkeyU64.exe"
MIDI = ROOT / "artifacts" / "midi_engine_validation" / "three_voice.mid"
DEFAULTS = {"genshin": "literal_melodylock", "sky": "sky_melodylock", "yihuan": "yihuan_melodylock"}


def truth(value: Any) -> bool:
    return value is True or value == 1 or value == "1"


def number(value: Any) -> float:
    return float(value or 0)


def same_path(left: Any, right: Any) -> bool:
    return os.path.normcase(os.path.abspath(str(left))) == os.path.normcase(os.path.abspath(str(right)))


def digest(path: Path) -> str | None:
    return hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None


def atomic_json(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
    temporary.replace(path)


def read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError):
        return None


def existing_script_pid(path: Path) -> int | None:
    """Find the exact AHK script window so #SingleInstance cannot replace it."""
    user32 = ctypes.WinDLL("user32", use_last_error=True)
    user32.GetClassNameW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
    user32.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
    user32.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
    found: list[int] = []
    target = str(path.resolve()).casefold()
    callback_type = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

    @callback_type
    def callback(hwnd, _):
        class_name, title = ctypes.create_unicode_buffer(256), ctypes.create_unicode_buffer(32768)
        user32.GetClassNameW(hwnd, class_name, len(class_name))
        if class_name.value == "AutoHotkey":
            user32.GetWindowTextW(hwnd, title, len(title))
            if target in title.value.casefold():
                pid = wintypes.DWORD()
                user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
                found.append(pid.value)
        return True

    user32.EnumWindows(callback, 0)
    return found[0] if found else None


class ProcessHandle:
    def __init__(self, pid: int):
        self.pid = pid
        self.kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        self.kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        self.kernel.OpenProcess.restype = wintypes.HANDLE
        self.kernel.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
        self.kernel.CloseHandle.argtypes = [wintypes.HANDLE]
        self.kernel.TerminateProcess.argtypes = [wintypes.HANDLE, wintypes.UINT]
        self.handle = self.kernel.OpenProcess(0x100000 | 1, False, pid)
        if not self.handle:
            raise OSError(ctypes.get_last_error(), f"Cannot observe owned process {pid}")

    def exited(self, milliseconds: int = 0) -> bool:
        return self.kernel.WaitForSingleObject(self.handle, milliseconds) == 0

    def terminate(self) -> None:
        if not self.exited():
            self.kernel.TerminateProcess(self.handle, 3)
            self.exited(2500)

    def close(self) -> None:
        if self.handle:
            self.kernel.CloseHandle(self.handle)
            self.handle = None


def runtime_error(pid: int) -> str:
    """Read only an owned AHK error dialog; never inspect unrelated windows."""
    user = ctypes.WinDLL("user32")
    callback_type = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    user.GetClassNameW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
    user.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
    user.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
    user.EnumChildWindows.argtypes = [wintypes.HWND, callback_type, wintypes.LPARAM]
    errors: list[str] = []

    @callback_type
    def child(hwnd, _):
        text = ctypes.create_unicode_buffer(8192)
        user.GetWindowTextW(hwnd, text, len(text))
        if "Unhandled exception" in text.value:
            errors.append(text.value)
        return True

    @callback_type
    def window(hwnd, _):
        owner, kind = wintypes.DWORD(), ctypes.create_unicode_buffer(128)
        user.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
        if owner.value == pid:
            user.GetClassNameW(hwnd, kind, len(kind))
            if kind.value == "#32770":
                user.EnumChildWindows(hwnd, child, 0)
        return True

    user.EnumWindows(window, 0)
    return "\n".join(errors)


class BridgeTest:
    def __init__(self, args, temporary: Path):
        self.args, self.temporary = args, temporary
        self.process: subprocess.Popen | None = None
        self.bridge: Path | None = None
        self.test_dir: Path | None = None
        self.host: ProcessHandle | None = None
        self.browser: ProcessHandle | None = None
        self.counter = 0
        self.last_dialog_check = 0.0
        self.checks: list[dict[str, Any]] = []
        self.trace: list[dict[str, Any]] = []
        self.last_state: dict[str, Any] = {}
        self.app = args.exe.resolve() if args.exe else SOURCE
        self.protected_files = [self.app.parent / "setting.ini", ROOT / "setting.ini"]
        self.protected_hashes = {str(p): digest(p) for p in self.protected_files}
        self.source_hashes = {str(p.relative_to(ROOT)): digest(p) for p in [SOURCE, ROOT / "Domiso/WebUI.ahk", ROOT / "Domiso/WebState.ahk", ROOT / "Domiso/DesktopUI.ahk"]}
        self.app_log = (args.out / "app-stdout.log").open("wb")

    def check(self, condition: Any, description: str) -> None:
        item = {"name": description, "passed": bool(condition)}
        self.checks.append(item)
        if not condition:
            raise AssertionError(description)

    def wait(self, predicate: Callable[[], Any], description: str, timeout: float = 12) -> Any:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if self.process and self.process.poll() is not None:
                raise AssertionError(f"App exited ({self.process.returncode}) while waiting for {description}")
            if self.process and time.monotonic() - self.last_dialog_check > .5:
                self.last_dialog_check = time.monotonic()
                error = runtime_error(self.process.pid)
                if error:
                    (self.args.out / "runtime-error.txt").write_text(error, encoding="utf-8")
                    raise AssertionError("Owned AHK runtime dialog: " + error)
            value = predicate()
            if value:
                return value
            time.sleep(.035)
        raise AssertionError(f"Timed out: {description}; last state={self.summary()}")

    def state(self) -> dict[str, Any]:
        state = read_json(self.bridge / "state.json") if self.bridge else None
        if isinstance(state, dict):
            self.last_state = state
        return self.last_state

    def summary(self) -> dict[str, Any]:
        state = self.last_state
        return {"song": state.get("song", {}).get("path"), "game": state.get("game"), "status": state.get("status"), "midi": state.get("midi"), "export": {k: state.get("export", {}).get(k) for k in ("running", "status", "recipe")}}

    def start(self) -> None:
        previous = existing_script_pid(self.app)
        if previous:
            raise AssertionError(f"Refusing to replace the existing application PID {previous}; finish visual QA first")
        self.check(MIDI.is_file(), "persistent three-voice MIDI fixture exists")
        self.check((self.app.parent / "ui_runtime/DomisoWebHost.exe").is_file(), "real WebView host is available")
        self.check((self.app.parent / "web/index.html").is_file(), "real frontend assets are available")
        if self.args.exe:
            self.check((self.app.parent / "midi_runtime/DomisoMidiEngine.exe").is_file(), "packaged direct/export engine is self-contained")
        env = os.environ.copy()
        env["TEMP"] = env["TMP"] = str(self.temporary)
        if self.args.exe:
            system = Path(env.get("SystemRoot", r"C:\Windows"))
            env["PATH"] = os.pathsep.join([str(system / "System32"), str(system)])
            env.pop("PYTHONPATH", None)
            env.pop("PYTHONHOME", None)
        command = [str(self.app)] if self.args.exe else [str(AHK), "/ErrorStdOut", str(SOURCE)]
        command += ["--ui-test", "--web-ui-test", "--ui-test-game=genshin"]
        if getattr(self.args, "no_seed", False):
            command.append("--ui-test-no-seed")
        # AHK resolves relative #Include files before executing SetWorkingDir.
        # --ui-test switches to its isolated directory before any settings IO.
        self.process = subprocess.Popen(command, cwd=self.app.parent, env=env, stdout=self.app_log, stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
        self.test_dir = self.temporary / f"domiso-ui-test-{self.process.pid}"
        marker = self.test_dir / "web-bridge-path.txt"
        self.wait(marker.is_file, "per-PID bridge locator", 20)
        self.bridge = Path(marker.read_text(encoding="utf-8-sig").strip())
        self.check(self.bridge.is_relative_to(self.temporary), "bridge remains within isolated TEMP")
        ready = self.wait(lambda: read_json(self.bridge / "host-ready.json"), "real host test readiness", 25)
        self.check(ready.get("test") is True and ready.get("ownedProcessTree") is True, "real host test mode owns its browser descendants")
        self.host, self.browser = ProcessHandle(int(ready["pid"])), ProcessHandle(int(ready["browserPid"]))
        self.wait(lambda: self.state().get("song"), "initial state")
        if not getattr(self.args, "no_seed", False):
            self.wait(lambda: (self.test_dir / "ui-layout-check.txt").is_file(), "native startup self-test completion", 25)
            layout = (self.test_dir / "ui-layout-check.txt").read_text(encoding="utf-8-sig")
            self.check(layout.startswith("PASS:"), "source/compiled native startup self-test passed")
        self.check((self.test_dir / "setting.ini").is_file(), "settings are isolated in per-PID working directory")
        self.send("requestState", predicate=lambda s: len(s["instruments"]) == 128)
        self.check(not truth(self.state()["busy"]) and not truth(self.state()["playback"]["playing"]), "startup produces neither playback nor sound")
        self.check(self.script("location.href") == "https://domiso.local/index.html", "script request executes in the real local frontend")
        self.metadata = ready

    def script(self, code: str) -> Any:
        self.counter += 1
        name = f"{self.counter:06d}"
        result_path = self.bridge / "test-results" / f"{name}.json"
        atomic_json(self.bridge / "test-requests" / f"{name}.json", {"action": "script", "value": code})
        result = self.wait(lambda: read_json(result_path), "host script response")
        if not result.get("ok"):
            raise AssertionError(f"Host script rejected: {result}")
        return json.loads(result["result"])

    def capture(self, destination: Path) -> None:
        self.counter += 1
        name = f"{self.counter:06d}"
        result_path = self.bridge / "test-results" / f"{name}.json"
        atomic_json(self.bridge / "test-requests" / f"{name}.json", {"action": "capture", "value": str(destination.resolve())})
        result = self.wait(lambda: read_json(result_path), "real packaged UI screenshot")
        self.check(result.get("ok") and destination.is_file() and destination.read_bytes().startswith(b"\x89PNG"), "actual WebView renderer captured final packaged play page")

    def send_many(self, actions: list[tuple[str, Any]], predicate: Callable[[dict], bool] | None = None, timeout: float = 12) -> dict:
        assert len(actions) <= 12, "Keep the action batch within one AHK queue pass"
        before = (self.bridge / "state.json").stat().st_mtime_ns
        messages = [{"action": action, "value": str(value), "extra": ""} for action, value in actions]
        messages.append({"action": "requestState", "value": "", "extra": str(self.counter)})
        code = "(() => { for (const m of " + json.dumps(messages, ensure_ascii=False) + ") chrome.webview.postMessage(m); return true; })()"
        self.check(self.script(code) is True, "JS accepted " + ", ".join(action for action, _ in actions))

        def changed():
            try:
                fresh = (self.bridge / "state.json").stat().st_mtime_ns > before
            except OSError:
                return False
            state = self.state()
            return state if fresh and state and (predicate is None or predicate(state)) else None

        state = self.wait(changed, "AHK state after " + ", ".join(action for action, _ in actions), timeout)
        self.trace.append({"actions": [action for action, _ in actions], "state": self.summary()})
        self.check(not truth(state["playback"]["playing"]) and not truth(state["options"]["follow"]), "no game/audio output after command batch")
        return state

    def send(self, action: str, value: Any = "", predicate=None, timeout: float = 12) -> dict:
        return self.send_many([(action, value)], predicate, timeout)

    def load(self, path: Path) -> dict:
        return self.send("loadFile", path, lambda s: same_path(s["song"]["path"], path), 20)

    def ready_midi(self, game: str, recipe: str) -> dict:
        return self.wait(lambda: (s if s.get("game") == game and s.get("midi", {}).get("status") == "ready" and s["midi"]["recipe"] == recipe else None) if (s := self.state()) else None, f"{game}/{recipe} numeric MIDI ready", 35)

    def fixtures(self) -> None:
        directory = self.temporary / "曲库 & %PATH%"
        directory.mkdir()
        self.songs = []
        for index in range(1, 6):
            path = directory / f"桥接练习 {index:02d}.txt"
            path.write_text(f"练习曲 {index}\n1=C\nbpm=120\n; Voice A\n1 2 3 4\n; Voice B\n1 3 5\n; Voice C\n-1 -3 -5\n", encoding="utf-8-sig")
            self.songs.append(path)
        self.midi = directory / "真实 MIDI & %PATH% 𝄞.mid"
        shutil.copyfile(MIDI, self.midi)
        self.extra_folder = self.temporary / "分页子目录"
        self.extra_folder.mkdir()
        for index in range(8):
            suffix = "_domiso_script_sky_literal_v1" if index < 2 else "_domiso_script_yihuan_melodylock_v1" if index < 4 else ""
            (self.extra_folder / f"额外 {index+1:02d}{suffix}.txt").write_text(self.songs[0].read_text(encoding="utf-8-sig"), encoding="utf-8-sig")

    def test_library(self) -> None:
        self.send_many([("library.query", ""), ("library.game", "all"), ("library.clear", ""), ("library.sort", "name")], lambda s: number(s["library"]["total"]) == 0)
        self.send("library.addFiles", "\n".join(map(str, self.songs)), lambda s: number(s["library"]["total"]) == 5)
        self.load(self.songs[0])
        for direction, action in [(1, "next"), (-1, "previous")]:
            current = next(i for i, path in enumerate(self.songs) if same_path(self.state()["song"]["path"], path))
            for step in range(11):
                current = (current + direction) % 5
                state = self.send(action, predicate=lambda s, path=self.songs[current]: same_path(s["song"]["path"], path))
                self.check(same_path(state["song"]["path"], self.songs[current]), f"stable five-song {action} step {step+1}")
        recent_path = self.state()["library"]["recent"][2]["path"]
        self.send("library.loadPath", recent_path, lambda s: same_path(s["song"]["path"], recent_path))
        self.check(same_path(self.state()["library"]["recent"][0]["path"], recent_path), "recent click loads and updates only recent order")
        self.send("library.addFolder", self.extra_folder, lambda s: number(s["library"]["total"]) == 13)
        self.check(len(self.state()["library"]["rows"]) == 10 and number(self.state()["library"]["pages"]) == 2, "library sends first page of ten with full count")
        self.send("library.page", 2, lambda s: number(s["library"]["page"]) == 2)
        self.check(len(self.state()["library"]["rows"]) == 3, "second page contains remaining three songs")
        self.send("library.query", "桥接练习 03", lambda s: number(s["library"]["total"]) == 1)
        self.check(same_path(self.state()["library"]["rows"][0]["path"], self.songs[2]), "Unicode search selects exact song across pages")
        self.send_many([("library.query", ""), ("library.game", "sky")], lambda s: number(s["library"]["total"]) == 2)
        self.check(all(row["game"] == "sky" for row in self.state()["library"]["rows"]), "game filter respects stored game profiles")
        self.send_many([("library.game", "all"), ("library.sort", "type"), ("library.page", 1)], lambda s: s["library"]["gameFilter"] == "all" and s["library"]["sort"] == "type")
        self.load(self.songs[0])

    def test_options(self) -> None:
        self.send("voiceTarget", "melody", lambda s: s["options"]["voiceTarget"] == "melody")
        for action, field in [("mute", "mute"), ("voice", "voiceEnabled"), ("human", "human"), ("chord", "chord"), ("hud", "hud")]:
            for value in [1, 1, 0, 0]:
                self.send(action, value, lambda s, field=field, value=value: truth(s["options"][field]) == bool(value))
            self.check(not truth(self.state()["options"][field]), f"{action} explicit set is idempotent on and off")
        for program in [0, 127, 0]:
            self.send("instrument", program, lambda s, program=program: number(s["options"]["instrument"]) == program)
        self.check(len(self.state()["instruments"]) == 128, "zero/127 instrument endpoints retain all 128 names")
        for speed in [50, 150, 100]:
            self.send("speed", speed, lambda s, speed=speed: number(s["options"]["speed"]) == speed)
        for invalid in [49, 151, -1, "not-a-number"]:
            self.send("speed", invalid)
            self.check(number(self.state()["options"]["speed"]) == 100, f"invalid speed {invalid} leaves previous setting")
        self.edited = '中文与𝄞 <script>window.domiso_bridge_injected=1</script>\n1=C\nbpm=96\n; Voice A\n1 2 3 4\n; Voice B\n1 3 5\n; Voice C\n-1 -3 -5\n'
        self.send("editor", self.edited, lambda s: s["song"]["text"] == self.edited)
        self.check(self.script("window.domiso_bridge_injected === undefined"), "TXT text with markup is never evaluated by frontend")
        for game in ["sky", "yihuan", "genshin"]:
            self.send("game", game, lambda s, game=game: s["game"] == game)
        self.check(self.state()["song"]["text"] == self.edited, "TXT edit survives game re-resolve")

    def test_midi(self) -> None:
        self.load(self.midi)
        for game, default in DEFAULTS.items():
            if self.state()["game"] != game:
                self.send("game", game, lambda s, game=game: s["game"] == game)
            self.ready_midi(game, default)
            self.check(number(self.state()["song"]["duration"]) > 0 and self.state()["song"]["format"] == "MIDI", f"{game} default reads original MIDI into numeric timeline")
            self.check(default in self.state()["midi"]["recipes"] and "original" in self.state()["midi"]["recipes"], f"{game} exposes default and original choices")
            self.send("recipe", "original", lambda s: s["midi"]["recipe"] == "original")
            self.ready_midi(game, "original")
            self.send("recipe", default, lambda s, default=default: s["midi"]["recipe"] == default)
            self.ready_midi(game, default)
        self.send("game", "genshin", lambda s: s["game"] == "genshin")
        self.ready_midi("genshin", DEFAULTS["genshin"])
        self.check(number(self.state()["library"]["total"]) == 14, "same MIDI appears once across all three games")
        cache = self.test_dir / "midi-cache"
        cached_before = {p.name: p.stat().st_mtime_ns for p in cache.glob("*.events") if "_" not in p.stem}
        self.check(bool(cached_before), "real MIDI cache artifacts were published")
        self.load(self.songs[0])
        self.load(self.midi)
        self.ready_midi("genshin", DEFAULTS["genshin"])
        cached_after = {p.name: p.stat().st_mtime_ns for p in cache.glob("*.events") if "_" not in p.stem}
        self.check(cached_before == cached_after, "returning to same MIDI uses cache without rewriting artifacts")
        self.send_many([("retry", ""), ("stop", ""), ("loadFile", self.songs[1])], lambda s: same_path(s["song"]["path"], self.songs[1]) and s["midi"]["status"] == "idle")
        self.send("requestState")
        self.check(same_path(self.state()["song"]["path"], self.songs[1]) and not truth(self.state()["preparing"]), "cancel/reselect prevents old MIDI readiness from replacing TXT")
        self.check(not list(cache.glob("*.status")) and not list(cache.glob("*.cancel")), "cancelled worker temporary protocol files are cleaned")

    def test_manual_export(self) -> None:
        out = self.temporary / "真实导出 & test"
        self.send("page", "midi", lambda s: s["page"] == "midi")
        self.send_many([("midi.file", self.midi), ("midi.target", "genshin"), ("midi.recipe", "literal_melodylock"), ("midi.outDir", out)], lambda s: same_path(s["export"]["file"], self.midi) and s["export"]["recipe"] == "literal_melodylock")
        self.send("midi.start")
        result = self.wait(lambda: (s if not truth(s["export"]["running"]) and s["export"]["results"] else None) if (s := self.state()) else None, "real hidden MIDI export completion", 45)
        outputs = [Path(path) for path in result["export"]["results"]]
        self.check(all(path.is_file() and path.suffix.lower() == ".txt" and path.is_relative_to(out) for path in outputs), "manual export lists actual TXT outputs within chosen folder")
        self.check("STATUS=done" in result["export"]["log"], "manual export internal worker log reports success")
        self.send("midi.load", outputs[0], lambda s: same_path(s["song"]["path"], outputs[0]))
        self.check(not truth(self.state()["playback"]["playing"]), "loading exported TXT does not autoplay")
        self.send("midi.target", "all", lambda s: s["export"]["target"] == "all")
        self.check(len(self.state()["export"]["recipes"]) == 32, "manual all-game menu preserves all 31 recipes")
        self.send_many([("midi.start", ""), ("midi.cancel", "")], lambda s: not truth(s["export"]["running"]) and "取消" in s["export"]["status"])
        self.check(not truth(self.state()["export"]["running"]), "real all-recipe export cancels while keeping hidden model responsive")

    def run(self) -> None:
        self.start()
        self.fixtures()
        self.test_library()
        self.test_options()
        self.test_midi()
        self.test_manual_export()
        if self.args.capture:
            self.load(self.songs[0])
            self.send("page", "play", lambda s: s["page"] == "play")
            time.sleep(.35)  # Let the real 200 ms page transition finish.
            self.capture(self.args.capture)

    def close(self) -> None:
        try:
            if self.process and self.process.poll() is None and self.bridge:
                try:
                    self.script("chrome.webview.postMessage({action:'quit'});true")
                except (AssertionError, OSError):
                    pass
                try:
                    self.process.wait(timeout=6)
                except subprocess.TimeoutExpired:
                    self.process.terminate()
                    self.process.wait(timeout=3)
            elif self.process and self.process.poll() is None:
                self.process.terminate()
                self.process.wait(timeout=3)
            if self.host:
                ended = self.host.exited(3000)
                self.checks.append({"name": "owned WebView host exits with AHK", "passed": ended})
                if not ended:
                    self.host.terminate()
            if self.browser:
                ended = self.browser.exited(3000)
                self.checks.append({"name": "owned browser tree exits with host", "passed": ended})
            for path in self.protected_files:
                self.checks.append({"name": f"production config unchanged: {path}", "passed": digest(path) == self.protected_hashes[str(path)]})
            if self.bridge:
                for name in ["host.log", "host-ready.json", "state.json", "bridge-errors.log"]:
                    path = self.bridge / name
                    if path.is_file():
                        shutil.copyfile(path, self.args.out / name)
            if self.test_dir:
                for name in ["setting.ini", "ui-layout-check.txt", "web-ui-errors.log"]:
                    path = self.test_dir / name
                    if path.is_file():
                        shutil.copyfile(path, self.args.out / ("isolated-" + name))
        finally:
            if self.host:
                self.host.close()
            if self.browser:
                self.browser.close()
            self.app_log.close()


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="backslashreplace")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, help="Test a complete compiled package with Python removed from child PATH")
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts" / "domiso-web-bridge-test")
    parser.add_argument("--capture", type=Path, help="Capture the real final play page before shutting down the isolated app")
    args = parser.parse_args()
    args.out = args.out.resolve()
    args.out.mkdir(parents=True, exist_ok=True)
    failure = ""
    with tempfile.TemporaryDirectory(prefix="domiso-web-integration-", ignore_cleanup_errors=True) as temporary:
        test = BridgeTest(args, Path(temporary))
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
            result = {"passed": not failure and bool(test.checks) and all(item["passed"] for item in test.checks), "application": str(test.app), "application_sha256": digest(test.app), "host_sha256": digest(test.app.parent / "ui_runtime/DomisoWebHost.exe"), "compiled_without_python_path": bool(args.exe), "capture": str(args.capture.resolve()) if args.capture else None, "duration_seconds": round(time.monotonic() - started, 2), "checks": test.checks, "failure": failure, "trace": test.trace, "source_hashes": test.source_hashes, "last_state": test.last_state}
            atomic_json(args.out / "result.json", result)
    if result["passed"]:
        print(f"PASS: {len(result['checks'])} real JS/host/AHK bridge assertions")
        return 0
    print(f"FAIL: {failure or 'one or more lifecycle checks failed'}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
