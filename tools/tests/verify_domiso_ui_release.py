"""Verify an extracted release and its real compiled MIDI loading path.

Runs the explicit isolated application self-test: temporary INI/cache, suspended
hotkeys, no startup sound, no game output and no modification of user files.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import tempfile
import zipfile
from datetime import datetime
from pathlib import Path


def sha256(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("--midi", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    package = root / "package"
    package.mkdir()
    with zipfile.ZipFile(args.archive) as archive:
        for entry in archive.infolist():
            target = (package / entry.filename).resolve()
            if not target.is_relative_to(package):
                raise ValueError(f"Archive entry outside package: {entry.filename}")
        if archive.testzip() is not None:
            raise ValueError("ZIP CRC verification failed")
        archive.extractall(package)
    manifest = json.loads((package / "midi_runtime/runtime_manifest.json").read_text(encoding="utf-8-sig"))
    for item in manifest["files"]:
        path = (package / "midi_runtime" / item["path"]).resolve()
        if not path.is_relative_to(package / "midi_runtime"):
            raise ValueError("Runtime manifest path outside package")
        if sha256(path) != item["sha256"].lower():
            raise ValueError(f"Runtime hash mismatch: {item['path']}")
    ui_manifest = json.loads((package / "ui_runtime/build-manifest.json").read_text(encoding="utf-8-sig"))
    for item in ui_manifest["files"]:
        path = (package / "ui_runtime" / item["name"]).resolve()
        if not path.is_relative_to(package / "ui_runtime"):
            raise ValueError("UI manifest path outside package")
        if sha256(path) != item["sha256"].lower():
            raise ValueError(f"UI runtime hash mismatch: {item['name']}")
    for asset in ("index.html", "app.css", "app.js"):
        assert (package / "web" / asset).is_file(), asset
    executables = list(package.glob("Domiso_LiveEnsemble_v*.exe"))
    if len(executables) != 1:
        raise ValueError("Expected exactly one Domiso executable")
    executable = executables[0]
    env = os.environ.copy()
    env["PATH"] = str(Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32")
    reports = []
    for game, recipe in (("genshin", "literal_melodylock"), ("sky", "sky_melodylock"), ("yihuan", "yihuan_melodylock")):
        # Wait for the application itself. On Windows a child can inherit a
        # pipe handle and keep communicate() waiting after the app has exited.
        stdout_path, stderr_path = root / f"{game}-stdout.log", root / f"{game}-stderr.log"
        with stdout_path.open("wb") as out, stderr_path.open("wb") as err:
            process = subprocess.Popen(
                [str(executable), "--ui-test", f"--ui-test-game={game}", f"--ui-test-midi={args.midi.resolve()}"],
                cwd=package, env=env, stdout=out, stderr=err,
            )
            try:
                process.wait(timeout=60)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
                raise AssertionError(f"Compiled {game} import timed out")
        stdout, stderr = stdout_path.read_bytes(), stderr_path.read_bytes()
        work = Path(tempfile.gettempdir()) / f"domiso-ui-test-{process.pid}"
        layout = (work / "ui-layout-check.txt").read_text(encoding="utf-8-sig") if (work / "ui-layout-check.txt").exists() else "MISSING"
        midi = (work / "ui-midi-check.txt").read_text(encoding="utf-8-sig") if (work / "ui-midi-check.txt").exists() else "MISSING"
        report = dict(game=game, exit_code=process.returncode, layout=layout, midi=midi,
                      stdout=stdout.decode("utf-8", "replace"), stderr=stderr.decode("utf-8", "replace"))
        reports.append(report)
        (root / "compiled-imports.json").write_text(json.dumps(reports, ensure_ascii=False, indent=2), encoding="utf-8")
        assert process.returncode == 0, report
        assert layout.startswith("PASS:") and midi.startswith("PASS:"), report
        assert f"recipe={recipe}" in midi, report
    result = dict(ok=True, verified_at=datetime.now().isoformat(), archive=str(args.archive.resolve()),
                  archive_sha256=sha256(args.archive), executable=str(executable), executable_sha256=sha256(executable),
                  runtime_files_verified=len(manifest["files"]), ui_files_verified=len(ui_manifest["files"]),
                  python_on_child_path=False, games=reports)
    (root / "release-verification.json").write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({key: result[key] for key in ("ok", "executable", "runtime_files_verified")}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
