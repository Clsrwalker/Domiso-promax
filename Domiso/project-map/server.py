"""Read-only, loopback-only observer for Domiso's existing WebView bridge."""
from __future__ import annotations

import argparse
import ctypes
from ctypes import wintypes
import json
import os
from pathlib import Path
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import time

HERE = Path(__file__).resolve().parent
PRODUCT = HERE.parent
BRIDGES = Path(os.environ.get('TEMP', '.')) / 'DomisoWeb'


def process_path(pid: int) -> Path | None:
    if os.name != 'nt' or pid <= 0:
        return None
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.QueryFullProcessImageNameW.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
    kernel.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    handle = kernel.OpenProcess(0x1000, False, pid)
    if not handle:
        return None
    try:
        exit_code = wintypes.DWORD()
        if not kernel.GetExitCodeProcess(handle, ctypes.byref(exit_code)) or exit_code.value != 259:
            return None
        buf, size = ctypes.create_unicode_buffer(32768), wintypes.DWORD(32768)
        if kernel.QueryFullProcessImageNameW(handle, 0, buf, ctypes.byref(size)):
            return Path(buf.value)
    finally:
        kernel.CloseHandle(handle)
    return None


def bounded_json(path: Path) -> dict:
    if path.stat().st_size > 4 * 1024 * 1024:
        raise ValueError('Oversized snapshot')
    value = json.loads(path.read_text(encoding='utf-8-sig'))
    if not isinstance(value, dict):
        raise ValueError('Expected object')
    return value


def flag(value) -> bool:
    return value is True or str(value).lower() in ('1', 'true')


def number(value, default=0):
    try:
        n = float(value)
        return n if abs(n) < 10**12 else default
    except (ValueError, TypeError):
        return default


def obj(value) -> dict:
    return value if isinstance(value, dict) else {}


def text(value, limit=180) -> str:
    return str(value or '')[:limit]


def sanitize(raw: dict) -> dict:
    """Never send editor text, full paths, DMS content or calibration recordings."""
    p, o, m, song = (obj(raw.get(k)) for k in ('playback', 'options', 'midi', 'song'))
    memory = obj(raw.get('f4Memory'))
    return {
        'connected': True, 'observedAt': time.time(), 'version': text(raw.get('version'), 30),
        'gameLabel': {'genshin': '原神', 'sky': '光遇', 'yihuan': '异环'}.get(raw.get('game'), '目标游戏'),
        'preparing': flag(raw.get('preparing')),
        'playback': {'playing': flag(p.get('playing')), 'paused': flag(p.get('paused')), 'mode': text(p.get('mode'), 12)},
        'options': {k: flag(o.get(k)) for k in ('mute', 'human', 'voiceEnabled', 'follow')},
        'midi': {'status': text(m.get('status'), 20)},
        'song': {'loaded': bool(song.get('path')), 'title': text(song.get('title')), 'format': text(song.get('format'), 10),
                 'elapsed': number(song.get('elapsed')), 'duration': number(song.get('duration'))},
        'memory': {'enabled': flag(memory.get('enabled')), 'canSync': flag(memory.get('canSync')),
                   'matched': bool(memory.get('matchedPhrase')), 'status': text(memory.get('status')),
                   'phase': text(memory.get('phase'), 30)} if memory else None,
    }


def snapshot(bridge_root=BRIDGES, product=PRODUCT, probe=process_path, expected_version=None) -> dict:
    # Idle snapshots do not get rewritten by Domiso; mtime alone is NOT a heartbeat.
    if expected_version is None:
        try:
            expected_version = (product / 'version.txt').read_text(encoding='utf-8-sig').strip()
        except OSError:
            expected_version = '4.6.6'
    candidates, other_versions = [], set()
    for directory in bridge_root.glob('*_*'):
        match = re.fullmatch(r'(\d+)_\d+', directory.name)
        if not match or not directory.is_dir():
            continue
        try:
            parent = probe(int(match[1]))
            if parent is None:
                continue
            # Compiled releases live inside the main product tree. Source launches
            # can use an external AHK interpreter, but their host must belong here.
            source = parent.name.lower().startswith('autohotkey')
            if not parent.is_relative_to(product) and not source:
                continue
            ready = bounded_json(directory / 'host-ready.json')
            if flag(ready.get('test')):
                continue
            host = probe(int(ready.get('pid', 0)))
            if host is None or not host.is_relative_to(product) or host.name.lower() != 'domisowebhost.exe':
                continue
            state_file = directory / 'state.json'
            raw = bounded_json(state_file)
            if not isinstance(raw.get('playback'), dict) or not isinstance(raw.get('options'), dict):
                continue
            if text(raw.get('version'), 30) != expected_version:
                other_versions.add(text(raw.get('version'), 30))
                continue
            candidates.append((state_file.stat().st_mtime, sanitize(raw)))
        except (OSError, ValueError, TypeError, OverflowError):
            continue
    if not candidates:
        reason = f'等待正式版 {expected_version}'
        if other_versions:
            reason = '旧版运行中 · 等待 ' + expected_version
        return {'service': 'domiso-map', 'connected': False, 'reason': reason,
                'expectedVersion': expected_version, 'otherVersions': sorted(other_versions), 'observedAt': time.time()}
    result = max(candidates, key=lambda item: item[0])[1]
    return dict(result, service='domiso-map', expectedVersion=expected_version)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        expected = f'127.0.0.1:{self.server.server_port}'
        if self.headers.get('Host') not in (expected, f'localhost:{self.server.server_port}'):
            self.send_error(403)
            return
        origin = self.headers.get('Origin')
        if origin and origin not in (f'http://{expected}', f'http://localhost:{self.server.server_port}'):
            self.send_error(403)
            return
        path = self.path.split('?', 1)[0]
        if path == '/api/state':
            payload = json.dumps(snapshot(), ensure_ascii=False).encode('utf-8')
            mime = 'application/json; charset=utf-8'
        elif path == '/live.js':
            payload = (HERE / 'live.js').read_bytes()
            mime = 'text/javascript; charset=utf-8'
        elif path in ('/', '/index.html'):
            fragment = (HERE / 'map.html').read_text(encoding='utf-8')
            page = '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Domiso · 软件地图</title><meta name="description" content="查看 Domiso 的结构、演奏路线与本机实时状态。"><style>html{color-scheme:light dark;background:light-dark(#eaf0f8,#0c111a)}body{margin:0;padding:28px 18px}main{max-width:1050px;margin:auto}button{touch-action:manipulation}@media(max-width:600px){body{padding:10px}}</style></head><body><main>' + fragment + '</main><script src="/live.js"></script></body></html>'
            payload, mime = page.encode('utf-8'), 'text/html; charset=utf-8'
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(payload)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Content-Security-Policy', "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, *_):
        pass


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--port', type=int, default=8766)
    args = parser.parse_args()
    server = ThreadingHTTPServer(('127.0.0.1', args.port), Handler)
    print(f'Domiso map: http://127.0.0.1:{server.server_port}', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
