"""Exercise the actual frozen engine with Python absent from its PATH."""
from __future__ import annotations

import argparse
import configparser
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

import domiso_midi_prepare as engine
from test_domiso_midi_prepare import write_fixture


def verify(executable: Path) -> dict:
    env = dict(os.environ)
    env["PATH"] = str(Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32")
    env.pop("PYTHONHOME", None)
    env.pop("PYTHONPATH", None)
    verified = []
    with tempfile.TemporaryDirectory(prefix="domiso_frozen_") as directory:
        root = Path(directory)
        midi = root / "测试原始MIDI.mid"
        write_fixture(midi)

        def run(*args):
            result = subprocess.run([str(executable), *map(str, args)], env=env, cwd=root,
                                    capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=90,
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            if result.returncode:
                raise AssertionError(f"Frozen engine failed {args}: {result.returncode}\n{result.stdout}\n{result.stderr}")
            return result

        for target in ("genshin", "sky", "yihuan"):
            listing = run("--list-recipes", "--target", target).stdout
            assert engine.DEFAULT_RECIPES[target] in listing and "original" in listing, listing
        cases = [(s.target, s.name) for s in engine.recipes()]
        cases.extend((target, "original") for target in ("genshin", "sky", "yihuan"))
        for index, (target, recipe) in enumerate(cases):
            output, status = root / f"{index}.events", root / f"{index}.ini"
            # Omit recipe for all three defaults to verify actual default selection.
            selection = [] if engine.DEFAULT_RECIPES.get(target) == recipe else ["--recipe", recipe]
            run(midi, "--target", target, "--output", output, "--status-file", status, *selection)
            rows = [line.split("\t") for line in output.read_text(encoding="utf-8-sig").splitlines()]
            assert rows[0] == ["DOMISO_EVENTS", "1"]
            metadata = {r[1]: r[2] for r in rows if r[0] == "META"}
            notes = [r for r in rows if r[0] == "NOTE"]
            assert metadata["recipe"] == recipe
            assert metadata["target"] == target
            assert metadata["source_hash"] == hashlib.sha256(midi.read_bytes()).hexdigest()
            assert len(notes) == int(metadata["note_count"]) > 0
            assert all(float(r[2]) > float(r[1]) >= 0 for r in notes)
            state = configparser.ConfigParser()
            state.read(status, encoding="utf-16")
            assert state["prepare"]["status"] == "ready"
            assert not list(root.rglob("*.txt")), "Direct playback wrote a TXT intermediary"
            verified.append({"target": target, "recipe": recipe, "notes": len(notes), "duration_ms": float(metadata["duration_ms"])})

        # Original manual pipeline/export remains usable without external Python.
        export_dir = root / "manual_export"
        manifest = root / "manifest.json"
        export_log = root / "导出 & 日志.log"
        run("--generate", midi, "--target", "genshin", "--scripts", "literal_melodylock",
            "--out-dir", export_dir, "--report-dir", export_dir, "--manifest-file", manifest,
            "--generate-log", export_log)
        assert "STATUS=done" in export_log.read_text(encoding="utf-8")
        data = json.loads(manifest.read_text(encoding="utf-8"))
        assert data["status"] == "done", data
        txt_files = list(export_dir.rglob("*.txt"))
        assert len(txt_files) == 1
        assert "Voice A" in txt_files[0].read_text(encoding="utf-8-sig")
        # Noki has a deliberately different octave window/serializer in legacy
        # export; verify explicit export does not use the default Yihuan encoder.
        noki_txt = root / "noki.txt"
        run(midi, "--target", "yihuan", "--recipe", "yihuan_noki_like", "--export-txt", noki_txt)
        assert "Voice A" in noki_txt.read_text(encoding="utf-8-sig")
    return {"ok": True, "executable": str(executable), "engine_version": engine.ENGINE_VERSION,
            "python_absent_from_child_path": True, "direct_recipes": verified, "manual_export": "passed"}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("executable", type=Path)
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    result = verify(args.executable.resolve(strict=True))
    if args.report:
        args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"PASS: frozen engine: {len(result['direct_recipes'])} direct recipes + manual export; no external Python on PATH")
