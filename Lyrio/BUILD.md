# Build Lyrio 1.0.0 on Windows x64

The repository contains the AutoHotkey compiler toolchain, trained ONNX models, licensed acoustic reference bank and orchestra helper sources. Compiled GUI/MIDI/follower runtimes are generated locally; end users should download the complete release ZIP instead.

Build prerequisites: Python 3.13 x64, a .NET SDK capable of building the `net48` host, and internet access for the pinned NuGet packages. The UI uses the installed WebView2 Runtime; .NET Framework reference assemblies are restored through NuGet.

Run from the repository root in PowerShell:

```powershell
py -3.13 -m pip install -r tools/requirements-build.txt
$python = py -3.13 -c "import sys; print(sys.executable)"
./tools/lyrio_web_host/build_lyrio_web_host.ps1
./tools/build_lyrio_midi_engine.ps1 -Python $python -Destination "$PWD/Lyrio/midi_runtime"
./tools/build_follower_host.ps1 -PythonExecutable $python -Version 1.0.0
./tools/build_lyrio_live_ensemble.ps1 -Version 1.0.0 -IncludeZip
```

The package is written to `Lyrio/dist/Lyrio_v1.0.0/`. The build intentionally refuses to overwrite a previously built follower or release: move the previous output to an archive before rebuilding.

Safe checks (no audio capture or game keys):

```powershell
py -3.13 -m tools.follower_ml.test_brand_migration
py -3.13 tools/test_lyrio_midi_prepare.py
py -3.13 tools/test_lyrio_live_ensemble.py
py -3.13 tools/verify_lyrio_package.py Lyrio/dist/Lyrio_v1.0.0 --report artifacts/package-check.json
```

The package verifier requires a pristine release directory; copy personal `setting.ini` only after verification. Source-only AutoHotkey self-test flags are removed during compilation and must never be used to test the normal compiled EXE.
