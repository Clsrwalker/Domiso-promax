#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import ctypes
import json
import os
import sys
import tempfile
import threading
import time
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "tools" / "lyrio_generate_select.py"
RELEASE_VERSION = (ROOT / "Lyrio" / "version.txt").read_text(encoding="utf-8-sig").strip()
DIST_SOURCE = ROOT / "Lyrio" / "dist" / ("Lyrio_v" + RELEASE_VERSION) / "tools" / "lyrio_generate_select.py"
AHK_SOURCE = ROOT / "Lyrio" / "MidiConvert.ahk"


def load_generator(path: Path):
    module_name = f"lyrio_generate_select_test_{path.parent.name}"
    spec = importlib.util.spec_from_file_location(module_name, path)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[module_name] = module
    spec.loader.exec_module(module)
    return module


def assert_registry(module) -> None:
    specs = module._select_specs(
        module._registry("TOOLS", "song.mid", "OUT", "REPORT"),
        "genshin",
        "",
    )
    names = [spec.name for spec in specs]
    assert "literal_melodylock_ensemble" in names, names
    ensemble = next(
        spec for spec in specs if spec.name == "literal_melodylock_ensemble"
    )
    assert ensemble.target == "genshin"
    assert ensemble.args[0].endswith(
        "lyrio_pipeline_literal_melodylock_ensemble.py"
    )
    assert "pipeline" not in ensemble.args


def assert_retry_and_atomic_replace(module) -> None:
    with tempfile.TemporaryDirectory(prefix="lyrio_progress_test_") as raw:
        target = Path(raw) / "曲名_progress.json"
        real_replace = os.replace
        calls = 0

        def locked_then_replace(src, dst):
            nonlocal calls
            calls += 1
            if calls <= 3:
                raise PermissionError(5, "simulated Windows file lock", str(dst))
            return real_replace(src, dst)

        with mock.patch.object(module.os, "replace", side_effect=locked_then_replace):
            ok = module._write_json(
                str(target),
                {"status": "running", "曲名": "月半小夜曲"},
                retries=5,
                retry_base_s=0,
            )
        assert ok
        assert calls == 4
        assert json.loads(target.read_text(encoding="utf-8"))["曲名"] == "月半小夜曲"
        assert not list(target.parent.glob("*.tmp"))


def assert_status_failure_is_nonfatal(module) -> None:
    with tempfile.TemporaryDirectory(prefix="lyrio_progress_test_") as raw:
        target = Path(raw) / "progress.json"
        with mock.patch.object(
            module.os,
            "replace",
            side_effect=PermissionError(5, "simulated permanent lock"),
        ):
            ok = module._write_json(
                str(target),
                {"status": "running"},
                retries=2,
                retry_base_s=0,
            )
        assert not ok
        assert not list(target.parent.glob("*.tmp"))


def assert_real_windows_lock_retry(module) -> None:
    if os.name != "nt":
        return
    with tempfile.TemporaryDirectory(prefix="lyrio_progress_test_") as raw:
        target = Path(raw) / "progress.json"
        target.write_text('{"status": "old"}', encoding="utf-8")
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        create_file = kernel32.CreateFileW
        create_file.argtypes = [
            ctypes.c_wchar_p,
            ctypes.c_uint32,
            ctypes.c_uint32,
            ctypes.c_void_p,
            ctypes.c_uint32,
            ctypes.c_uint32,
            ctypes.c_void_p,
        ]
        create_file.restype = ctypes.c_void_p
        close_handle = kernel32.CloseHandle
        close_handle.argtypes = [ctypes.c_void_p]
        close_handle.restype = ctypes.c_int
        handle = create_file(
            str(target),
            0x80000000,  # GENERIC_READ
            0x00000001,  # FILE_SHARE_READ, intentionally no FILE_SHARE_DELETE
            None,
            3,  # OPEN_EXISTING
            0x00000080,  # FILE_ATTRIBUTE_NORMAL
            None,
        )
        invalid_handle = ctypes.c_void_p(-1).value
        assert handle != invalid_handle, ctypes.get_last_error()

        def release_lock() -> None:
            time.sleep(0.15)
            close_handle(handle)

        releaser = threading.Thread(target=release_lock)
        releaser.start()
        ok = module._write_json(
            str(target),
            {"status": "done"},
            retries=12,
            retry_base_s=0.02,
        )
        releaser.join()
        assert ok
        assert json.loads(target.read_text(encoding="utf-8"))["status"] == "done"


def main() -> None:
    source_module = load_generator(SOURCE)
    assert_registry(source_module)
    assert_retry_and_atomic_replace(source_module)
    assert_status_failure_is_nonfatal(source_module)
    assert_real_windows_lock_retry(source_module)

    assert DIST_SOURCE.exists(), DIST_SOURCE
    dist_module = load_generator(DIST_SOURCE)
    assert_registry(dist_module)
    ahk = AHK_SOURCE.read_text(encoding="utf-8-sig")
    assert "midi_worker_launch" in ahk and "--generate-log" in ahk
    assert "A_ComSpec" not in ahk and "taskkill" not in ahk
    print("PASS: Genshin ensemble A/B generator is registered")
    print("PASS: progress JSON retries Windows locks and remains non-fatal")
    print("PASS: UTF-8 conversion logging contract")


if __name__ == "__main__":
    main()
