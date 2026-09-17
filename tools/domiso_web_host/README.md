# Domiso local UI host

Windows x64 WinForms + WebView2, built for the installed .NET Framework 4.8. The Microsoft WebView2 SDK is pinned to 1.0.3485.44; the existing Evergreen runtime is used. No web server, browser runtime installer, .NET 8 runtime distribution or external page is involved.

## Build and run

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/domiso_web_host/build_domiso_web_host.ps1
Domiso/ui_runtime/DomisoWebHost.exe --bridge D:/path/isolated-bridge --parent 12345 --assets D:/path/local-assets
```

`--bridge`, `--parent`, and `--assets` are required. The assets directory must contain `index.html`. The build script accepts `-OutputDirectory` and `-AssetsDirectory`. Product assets are provided by the main UI implementation; `test-assets` is a verification fixture only.

## Production IPC

- The page loads at `https://domiso.local/index.html` using WebView2's local folder mapping. External navigation, new windows, permissions, downloads and external subresource requests are blocked.
- JavaScript sends `chrome.webview.postMessage({action, value, extra})`. Missing value/extra become empty strings. The host writes `commands/<20-digit increasing id>_<host pid>.cmd` through same-directory atomic rename. Each file is UTF-8 without BOM and has exactly three lines: `action<TAB>Base64(UTF8)`, `value<TAB>Base64(UTF8)`, `extra<TAB>Base64(UTF8)`.
- Every 90 ms the host checks `state.json`; only changed valid JSON is passed to `chrome.webview.postMessage` on the page side via its `message` event. Invalid/partial JSON preserves the previous state.
- `window.txt` contains the host's decimal HWND. `host-ready.json` appears after page load and contains host/browser process IDs, HWND, runtime version and test flag.
- `window.drag`, `window.resize` (value `n/ne/e/se/s/sw/w/nw`), `window.minimize` and `window.maximize` are handled locally. The short action names are also supported. Transparent page-edge resize handles are injected by the host.
- `window.close`, `close`, or the native X hides the host and writes `action=close`; it remains available to the AHK tray. `quit` is forwarded to AHK. The exact parent process exiting, or a `shutdown` file appearing in the bridge, closes the host. The host owns a Windows job containing only itself and its browser descendants, so forced host termination also releases its browser tree.
- On disposal, the host removes `window.txt` and `host-ready.json`. Each host must use its own bridge directory.

### Native dialogs

| Page action | Result action | Result value |
| --- | --- | --- |
| `dialog.openFile` | `loadFile` | One MID/MIDI/TXT/DMS path |
| `dialog.addFiles` | `library.addFiles` | Newline-separated paths |
| `dialog.addFolder` | `library.addFolder` | Folder path |
| `dialog.midiFile` | `midi.file` | One MID/MIDI path |
| `dialog.outDir` | `midi.outDir` | Folder path |
| `dialog.encryption` | `encryption.export` | Save path, default `.dms`, overwrite prompt |

The request value can supply the initial folder/file. Cancel sends no command.

## Isolated QA hooks

All hooks require `--test`. They never invoke AHK or generate game output by themselves. Use a temporary bridge and an owned inert parent process. Production app commands must not be consumed in an isolated host test.

Atomically write `test-requests/<unique-id>.json` under the bridge:

```json
{"action":"script","value":"document.querySelector('h1').textContent"}
```

Other actions are `capture` (value an absolute PNG path), `show`, and `close` (ends the test host). The result is atomically written to `test-results/<unique-id>.json` as `{ "ok": true, "result": ... }` or `{ "ok": false, "error": ... }`. Script result is itself WebView2's JSON-encoded return string, so decode it once more. Requests are claimed with a `.running` rename and processed one at a time.

One-shot capture:

```powershell
Domiso/ui_runtime/DomisoWebHost.exe --bridge D:/temp/bridge --parent 12345 --assets D:/path/assets --test --screenshot D:/temp/ui.png --exit-after-screenshot
```

`--hidden` hides the test window after page initialization. Test windows are shown without activation. `host.log` records exceptions without modal popups.

`python tools/domiso_web_host/test_domiso_web_host.py` validates the actual native renderer, Unicode/base64 commands, state updates, navigation blocking, screenshot, hide/reopen, parent lifecycle and browser cleanup against `test-assets`. Evidence is written to `artifacts/domiso-web-host-test`.

Initial dimensions are calculated from the created HWND's monitor DPI, not desktop/system DPI. The `WM_DPICHANGED` path uses the destination monitor's suggested rectangle and clips it to that monitor's work area. The recorded native run at 240 DPI produced a 2550×1900 physical client and exactly 1020×760 CSS pixels at device scale 2.5; see `viewport.json`. The initial DPI and viewport are runtime-verified; physical monitor-to-monitor dragging still depends on a multi-monitor QA environment.

## Limits

CapturePreview captures the browser client area, not the Windows shadow or system dialogs. Rounded native corners depend on the Windows version. Actual product layout, animation and controls are owned by the local HTML/CSS assets and need their own visual verification.
