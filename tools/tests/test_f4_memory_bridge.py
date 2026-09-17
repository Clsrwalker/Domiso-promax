"""Production F4 memory scheduler and protocol, with no audio/network/key I/O.

Loads the actual AHK functions into a uniquely named isolated harness. Only
the UDP transport, clock, physical output and Windows user-folder boundary are
stubbed. All INI writes stay in the temporary working directory.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

from run_midi_direct_self_test import functions
from test_f4_event_plan_bridge import production_closure

ROOT = Path(__file__).resolve().parents[2]
STUBBED = {"f4_memory_send"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts/f4-memory-466/ahk")
    args = parser.parse_args()
    path = ROOT / "Domiso/F4Memory.ahk"
    source = path.read_text(encoding="utf-8-sig")
    bodies = functions(source)
    harness = Path(__file__).with_name("f4_memory_self_test.ahk").read_text(encoding="utf-8-sig")
    core = production_closure()
    harness = harness.replace("; __MEMORY_FUNCTIONS__", "\n\n".join(
        [body for name, body in bodies.items() if name not in STUBBED]
        + [body for name, (_, body) in core.items() if name not in bodies]))
    with tempfile.TemporaryDirectory(prefix="domiso-f4-memory-test-") as temporary:
        script = Path(temporary) / "isolated-memory.ahk"
        script.write_text(harness, encoding="utf-8-sig")
        result = subprocess.run([str(ROOT / "Domiso/ahk_compiler/AutoHotkeyU64.exe"),
                                 "/ErrorStdOut", str(script)], cwd=temporary,
                                capture_output=True, timeout=15,
                                creationflags=subprocess.CREATE_NO_WINDOW)
    output = (result.stdout + result.stderr).decode("utf-8-sig", errors="replace")
    report = {"passed": result.returncode == 0 and output.startswith("PASS:"),
              "output": output, "source_sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
              "scope": "actual AHK memory control/forecast/render/ledger; isolated INI; no devices, keys or network",
              "stubbed": sorted(STUBBED | {"ensemble_clock_now_ms", "ensemble_live_io_emit", "f4_calibration_user_root"})}
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "result.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(output, end="")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
