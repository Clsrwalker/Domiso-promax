[CmdletBinding()]
param(
    [ValidateSet('Same', 'HarmonicKey', 'LeapingSpiritPiano', 'Lyre')]
    [string]$SelfInstrument = 'Same',
    [string]$PythonPath,
    [string]$TemplateBank,
    [string]$CalibrationProfile,
    [string]$CheckRecording,
    [string]$CheckAnnotations,
    [switch]$JointTiming,
    [switch]$CheckOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$domisoRoot = Join-Path $repoRoot 'Domiso'
$ahkPath = Join-Path $domisoRoot 'ahk_compiler\AutoHotkeyU64.exe'
$sourcePath = Join-Path $domisoRoot 'DoMiSo.ahk'
$manifestPath = Join-Path $domisoRoot 'follower_runtime\models\manifest.json'
if ([string]::IsNullOrWhiteSpace($PythonPath)) {
    $PythonPath = (Get-Command python -CommandType Application -ErrorAction Stop).Source
}
if ([string]::IsNullOrWhiteSpace($TemplateBank)) {
    $TemplateBank = Join-Path $repoRoot 'artifacts\f4-optimization-20260915\acoustic_templates.npz'
}
$PythonPath = [System.IO.Path]::GetFullPath($PythonPath)
$TemplateBank = [System.IO.Path]::GetFullPath($TemplateBank)
foreach ($required in @($ahkPath, $sourcePath, $PythonPath, $TemplateBank, $manifestPath)) {
    if (-not [System.IO.File]::Exists($required)) {
        throw "Missing experimental F4 input: $required"
    }
}
if (-not [string]::IsNullOrWhiteSpace($CalibrationProfile)) {
    $CalibrationProfile = [System.IO.Path]::GetFullPath($CalibrationProfile)
    if (-not [System.IO.File]::Exists($CalibrationProfile)) {
        throw "Missing own-only calibration profile: $CalibrationProfile"
    }
}
if ([string]::IsNullOrWhiteSpace($CheckRecording) -ne [string]::IsNullOrWhiteSpace($CheckAnnotations)) {
    throw 'An own-only check requires both -CheckRecording and -CheckAnnotations.'
}
if (-not [string]::IsNullOrWhiteSpace($CheckRecording)) {
    if ([string]::IsNullOrWhiteSpace($CalibrationProfile)) {
        throw 'An own-only recording check requires -CalibrationProfile.'
    }
    $CheckRecording = [System.IO.Path]::GetFullPath($CheckRecording)
    $CheckAnnotations = [System.IO.Path]::GetFullPath($CheckAnnotations)
    foreach ($checkInput in @($CheckRecording, $CheckAnnotations)) {
        if (-not [System.IO.File]::Exists($checkInput)) {
            throw "Missing own-only check input: $checkInput"
        }
    }
}
if ($JointTiming -and ([string]::IsNullOrWhiteSpace($CalibrationProfile) -or [string]::IsNullOrWhiteSpace($CheckRecording))) {
    throw '-JointTiming requires -CalibrationProfile and a fresh own-only -CheckRecording/-CheckAnnotations pair.'
}

# Import/load validation only: this never opens an audio device or sends keys.
Push-Location $repoRoot
try {
    & $PythonPath -c "import sys; from pathlib import Path; import pyaudiowpatch; from tools.follower_ml.acoustic_frontend import TemplateBank; from tools.follower_ml.runtime import load_runtime_manifest; from tools.follower_ml.common import INSTRUMENTS; TemplateBank.load(Path(sys.argv[1])); [load_runtime_manifest(Path(sys.argv[2]), name) for name in INSTRUMENTS]; print('F4 reference inputs verified')" $TemplateBank $manifestPath
    if ($LASTEXITCODE -ne 0) { throw 'Experimental F4 dependency validation failed.' }
    if (-not [string]::IsNullOrWhiteSpace($CalibrationProfile)) {
        $profileSummary = & $PythonPath -c "import sys,json; from pathlib import Path; from tools.follower_ml.acoustic_frontend import TemplateBank; from tools.follower_ml.self_calibration import SelfCalibration; from tools.follower_ml.common import INSTRUMENTS; bank=TemplateBank.load(Path(sys.argv[1])); profile=SelfCalibration.load(Path(sys.argv[2])); profile.validate(bank); print(json.dumps(dict(instrument=INSTRUMENTS[profile.instrument_index],notes=sum(profile.get(i) is not None for i in range(21)))))" $TemplateBank $CalibrationProfile
        if ($LASTEXITCODE -ne 0) { throw 'Own-only calibration profile validation failed.' }
        $profileInfo = $profileSummary | ConvertFrom-Json
        if ($SelfInstrument -ne 'Same' -and $SelfInstrument -ne $profileInfo.instrument) {
            throw "Own instrument $SelfInstrument does not match calibration $($profileInfo.instrument)."
        }
        $SelfInstrument = [string]$profileInfo.instrument
        Write-Output "Own calibration verified: $($profileInfo.notes) of 21 notes, $SelfInstrument"
        if (-not [string]::IsNullOrWhiteSpace($CheckRecording)) {
            $checkSummary = & $PythonPath -m tools.follower_ml.calibration_check $CalibrationProfile $CheckRecording $CheckAnnotations --bank $TemplateBank
            if ($LASTEXITCODE -ne 0) {
                throw 'Own-only recording does not validate this calibration. Inspect the recording and recalibrate before using it.'
            }
            $checkInfo = $checkSummary | ConvertFrom-Json
            if ($checkInfo.passed -ne $true) { throw 'Own-only calibration check did not pass.' }
            Write-Output "Fresh own-only recording checked: $(@($checkInfo.checked_notes).Count) notes; $($checkInfo.status)."
            Write-Output "Recording endpoint declaration: $($checkInfo.endpoint_validation.status)."
            Write-Output 'This check applies to this recording; it does not monitor later game volume or room changes.'
        }
    }
} finally {
    Pop-Location
}

$launchArguments = @(
    ('"{0}"' -f $sourcePath),
    ('"--f4-reference-python={0}"' -f $PythonPath),
    ('"--f4-reference-bank={0}"' -f $TemplateBank)
)
if ($SelfInstrument -ne 'Same') {
    $launchArguments += "--f4-self-instrument=$SelfInstrument"
}
if (-not [string]::IsNullOrWhiteSpace($CalibrationProfile)) {
    $launchArguments += ('"--f4-self-calibration={0}"' -f $CalibrationProfile)
}
if ($JointTiming) {
    $launchArguments += '--f4-joint-calibrated-echo'
    Write-Output 'Joint timing experiment enabled. Later volume/room changes and missing rendered notes remain known failure cases.'
}
Write-Output "Own instrument: $SelfInstrument (Same follows the peer instrument selected in Domiso)"
Write-Output 'Peer instrument: select it in the existing F4 settings before following.'
Write-Output 'Development source mode; existing release EXEs and settings are not replaced.'
if ($CheckOnly) {
    Write-Output ('Launch: "{0}" {1}' -f $ahkPath, ($launchArguments -join ' '))
    return
}
# This launcher intentionally opens the interactive Domiso application.
# Audio capture begins only when the user enables F4 inside Domiso.
Start-Process -FilePath $ahkPath -ArgumentList $launchArguments -WorkingDirectory $domisoRoot -WindowStyle Normal
