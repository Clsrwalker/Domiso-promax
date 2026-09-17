"""Isolated WebView2 host verification: no AHK or game output.

The owned host points only at test-assets and a new temporary bridge. Commands
are decoded as data; no command is passed to Domiso. Only owned child processes
are terminated. Screenshots use the actual WebView renderer.
"""
from __future__ import annotations

import argparse
import base64
import ctypes
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def wait_for(predicate, timeout=15):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = predicate()
        if result:
            return result
        time.sleep(.05)
    raise AssertionError("Timed out waiting for host result")


def atomic_json(path: Path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(content, ensure_ascii=False), encoding="utf-8")
    temp.replace(path)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", type=Path, default=ROOT / "Domiso/ui_runtime/DomisoWebHost.exe")
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts/domiso-web-host-test")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    checks = []
    def check(value, label):
        checks.append({"name": label, "passed": bool(value)})
        if not value:
            raise AssertionError(label)

    with tempfile.TemporaryDirectory(prefix="domiso-web-host-test-", ignore_cleanup_errors=True) as temporary:
        bridge = Path(temporary)
        atomic_json(bridge / "state.json", {"title": "独立测试𝄞", "playing": False})
        parent = subprocess.Popen([os.sys.executable, "-c", "import time;time.sleep(90)"], creationflags=subprocess.CREATE_NO_WINDOW)
        host = subprocess.Popen([str(args.host.resolve()), "--bridge", str(bridge), "--parent", str(parent.pid), "--assets", str(HERE / "test-assets"), "--test"], creationflags=subprocess.CREATE_NO_WINDOW)
        counter = 0
        try:
            wait_for(lambda: (bridge / "host-ready.json").exists())
            metadata = json.loads((bridge / "host-ready.json").read_text(encoding="utf-8"))
            check(metadata["pid"] == host.pid and metadata["test"], "ready reports owned PID and test mode")
            check(metadata["ownedProcessTree"], "host owns its browser process tree in a lifetime job")
            ctypes.windll.kernel32.OpenProcess.restype = ctypes.c_void_p
            browser_handle = ctypes.windll.kernel32.OpenProcess(0x100000, False, metadata["browserPid"])
            hwnd = int((bridge / "window.txt").read_text())
            check(hwnd == metadata["hwnd"] and ctypes.windll.user32.IsWindow(hwnd), "decimal HWND is a live native host")
            def request(action, value=""):
                nonlocal counter
                counter += 1
                name = f"{counter:04}"
                path = bridge / "test-results" / (name + ".json")
                atomic_json(bridge / "test-requests" / (name + ".json"), {"action": action, "value": value})
                wait_for(path.exists)
                result = json.loads(path.read_text(encoding="utf-8"))
                check(result["ok"], "test hook " + action)
                return result["result"]

            def script(code):
                return json.loads(request("script", code))

            viewport = script("({width:innerWidth,height:innerHeight,scale:devicePixelRatio})")
            expected_width = min(round(1020 * metadata["dpi"] / 96), metadata["workWidth"] - 24)
            expected_height = min(round(760 * metadata["dpi"] / 96), metadata["workHeight"] - 24)
            check(metadata["clientWidth"] == expected_width and metadata["clientHeight"] == expected_height, "initial physical client uses actual HWND DPI and available work area")
            check(abs(viewport["scale"] - metadata["dpi"] / 96) < .01, "WebView and native HWND use the same monitor DPI")
            check(abs(viewport["width"] * viewport["scale"] - expected_width) <= 1 and abs(viewport["height"] * viewport["scale"] - expected_height) <= 1, "CSS viewport matches intended logical size after DPI scaling")
            (args.out / "viewport.json").write_text(json.dumps({"host": metadata, "viewport": viewport}, indent=2), encoding="utf-8")
            check(script("window.receivedStates[0].title") == "独立测试𝄞", "initial state reaches real page")
            time.sleep(.35)
            check(script("window.receivedStates.length") == 1, "unchanged state is not repeatedly posted")
            atomic_json(bridge / "state.json", {"title": "第二首", "playing": True})
            time.sleep(.25)
            check(script("window.receivedStates.length===2 && window.receivedStates[1].playing"), "changed state posted once")
            (bridge / "state.json").write_text('{"broken":', encoding="utf-8")
            time.sleep(.25)
            check(script("window.receivedStates.length") == 2, "partial JSON does not replace good state")
            script("chrome.webview.postMessage({action:'test.echo',value:'中文\\n𝄞\\t&',extra:'safe'})")
            wait_for(lambda: list((bridge / "commands").glob("*.cmd")))
            first = next((bridge / "commands").glob("*.cmd"))
            raw = first.read_bytes()
            command = {k: base64.b64decode(v).decode("utf-8") for k, v in (line.split("\t") for line in raw.decode("utf-8").splitlines())}
            check(not raw.startswith(b"\xef\xbb\xbf") and set(command) == {"action", "value", "extra"}, "command is no-BOM UTF-8 and exactly three fields")
            check(command == {"action": "test.echo", "value": "中文\n𝄞\t&", "extra": "safe"}, "command safely round-trips tabs/newlines/non-BMP Unicode")
            script("chrome.webview.postMessage({action:'test.second',value:3,extra:{x:'y'}})")
            wait_for(lambda: len(list((bridge / "commands").glob("*.cmd"))) == 2)
            names = sorted(p.name for p in (bridge / "commands").glob("*.cmd"))
            check(int(names[0].split('_')[0]) < int(names[1].split('_')[0]), "command filenames increase monotonically")
            check(not list((bridge / "commands").glob("*.tmp")), "command atomic writes leave no partial file")
            check(script("window.open('https://example.com')===null"), "new windows blocked")
            script("location.href='https://example.com';true")
            time.sleep(.2)
            check(script("location.href") == "https://domiso.local/index.html", "external navigation blocked")
            request("capture", str((args.out / "host.png").resolve()))
            check((args.out / "host.png").read_bytes().startswith(b"\x89PNG"), "actual WebView screenshot captured")
            script("chrome.webview.postMessage({action:'window.close'})")
            wait_for(lambda: not ctypes.windll.user32.IsWindowVisible(hwnd))
            check(host.poll() is None, "close hides window while host stays alive")
            commands = [{k: base64.b64decode(v).decode("utf-8") for k, v in (line.split("\t") for line in p.read_text().splitlines())} for p in (bridge / "commands").glob("*.cmd")]
            check(sum(c["action"] == "close" for c in commands) == 1, "close notifies parent once")
            ctypes.windll.user32.ShowWindow(hwnd, 4)  # SW_SHOWNOACTIVATE, same native boundary as AHK WinShow.
            wait_for(lambda: ctypes.windll.user32.IsWindowVisible(hwnd))
            check(script("document.visibilityState") == "visible", "AHK-style native WinShow restores the WebView after Hide")
            parent.terminate()
            parent.wait(timeout=3)
            host.wait(timeout=5)
            check(host.returncode == 0 and not ctypes.windll.user32.IsWindow(hwnd), "exact parent exit closes host cleanly")
            check(ctypes.windll.kernel32.WaitForSingleObject(ctypes.c_void_p(browser_handle), 2000) == 0, "owned browser exits with host")
            ctypes.windll.kernel32.CloseHandle(ctypes.c_void_p(browser_handle))
            check(not (bridge / "window.txt").exists(), "host removes its published HWND on exit")
        finally:
            if host.poll() is None:
                host.terminate()
                host.wait(timeout=3)
            if parent.poll() is None:
                parent.terminate()
                parent.wait(timeout=3)
            log = bridge / "host.log"
            if log.exists():
                (args.out / "host.log").write_bytes(log.read_bytes())
            (args.out / "result.json").write_text(json.dumps({"passed": bool(checks) and all(c["passed"] for c in checks), "checks": checks}, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"PASS: {len(checks)} native WebView2 host assertions")


if __name__ == "__main__":
    main()
