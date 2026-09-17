[CmdletBinding()]
param(
    [Parameter()]
    [string]$OutputPath,

    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version = '4.6.6',

    [Parameter()]
    [string]$AcousticBankPath,

    [Parameter()]
    [string]$PythonExecutable = 'python'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$scriptRoot = [System.IO.Path]::GetDirectoryName(
    [System.IO.Path]::GetFullPath($PSCommandPath)
)
$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $scriptRoot '..'))
$modelRoot = Join-Path $repoRoot 'Domiso\follower_runtime\models'
$notice = Join-Path $repoRoot 'Domiso\follower_runtime\THIRD_PARTY_NOTICES.txt'
$specyLicense = Join-Path $repoRoot 'Domiso\follower_runtime\LICENSE-Specy.txt'
$entry = Join-Path $scriptRoot 'follower_ml\runtime_entry.py'
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $repoRoot "Domiso\follower_runtime\DomisoFollowerHost_v$Version.exe"
}
if ([string]::IsNullOrWhiteSpace($AcousticBankPath)) {
    $AcousticBankPath = Join-Path $repoRoot 'artifacts\f4-optimization-20260915\acoustic_templates.npz'
}
$AcousticBankPath = [System.IO.Path]::GetFullPath($AcousticBankPath)
$OutputPath = [System.IO.Path]::GetFullPath($OutputPath)
$outputDirectory = [System.IO.Path]::GetDirectoryName($OutputPath)
$outputName = [System.IO.Path]::GetFileNameWithoutExtension($OutputPath)
$buildManifestPath = Join-Path $outputDirectory "$outputName.build-manifest.json"

$manifestPath = Join-Path $modelRoot 'manifest.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($instrument in @('HarmonicKey', 'LeapingSpiritPiano', 'Lyre')) {
    $record = $manifest.models.$instrument
    $modelPath = Join-Path $modelRoot $record.file
    if (-not [System.IO.File]::Exists($modelPath)) {
        throw "Missing release model: $modelPath"
    }
    $actual = (Get-FileHash -LiteralPath $modelPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $record.sha256.ToLowerInvariant()) {
        throw "Release model hash mismatch: $instrument"
    }
}
foreach ($required in @($notice, $entry, $specyLicense, $AcousticBankPath)) {
    if (-not [System.IO.File]::Exists($required)) {
        throw "Missing follower build input: $required"
    }
}
if ([System.IO.File]::Exists($OutputPath) -or [System.IO.Directory]::Exists($OutputPath)) {
    throw "Refusing to overwrite follower host: $OutputPath"
}
if (Test-Path -LiteralPath $buildManifestPath) {
    throw "Refusing to overwrite follower build manifest: $buildManifestPath"
}
if (-not [System.IO.Directory]::Exists($outputDirectory)) {
    [void][System.IO.Directory]::CreateDirectory($outputDirectory)
}

$buildToken = [System.Guid]::NewGuid().ToString('N')
$buildRoot = Join-Path $repoRoot "artifacts\follower_ml\host-$buildToken"
[void][System.IO.Directory]::CreateDirectory($buildRoot)
$sourceFiles = @(
    'runtime_entry.py', 'runtime.py', 'runtime_features.py', 'common.py', 'audio_capture.py',
    'acoustic_frontend.py', 'echo_reference.py', 'joint_echo.py',
    'self_calibration.py', 'calibration_recording.py', 'calibration_check.py', 'reference_capture.py',
    'calibration_job.py', 'heard_melody.py', 'predictive_memory.py'
)
$sourceRecords = @(
    foreach ($name in $sourceFiles) {
        $sourcePath = Join-Path $scriptRoot "follower_ml\$name"
        if (-not [System.IO.File]::Exists($sourcePath)) {
            throw "Missing follower runtime source: $sourcePath"
        }
        [ordered]@{
            path = "tools/follower_ml/$name"
            sha256 = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash
        }
    }
)
$versionResource = Join-Path $buildRoot 'version-resource.txt'
$versionTuple = ($Version.Split('.') + '0') -join ', '
$resource = @"
VSVersionInfo(
  ffi=FixedFileInfo(filevers=($versionTuple), prodvers=($versionTuple), mask=0x3f, flags=0, OS=0x40004, fileType=1, subtype=0, date=(0, 0)),
  kids=[StringFileInfo([StringTable('040904B0', [
    StringStruct('CompanyName', 'Domiso'),
    StringStruct('FileDescription', 'Domiso Follower Host'),
    StringStruct('FileVersion', '$Version.0'),
    StringStruct('InternalName', '$outputName'),
    StringStruct('OriginalFilename', '$outputName.exe'),
    StringStruct('ProductName', 'Domiso Live Ensemble'),
    StringStruct('ProductVersion', '$Version.0')
  ])]), VarFileInfo([VarStruct('Translation', [1033, 1200])])]
)
"@
[System.IO.File]::WriteAllText($versionResource, $resource, [System.Text.UTF8Encoding]::new($false))
$arguments = @(
    '-m', 'PyInstaller', '--noconfirm', '--clean', '--onefile', '--windowed',
    '--name', $outputName,
    '--distpath', $outputDirectory,
    '--workpath', (Join-Path $buildRoot 'build'),
    '--specpath', $buildRoot,
    '--paths', $repoRoot,
    '--version-file', $versionResource,
    '--hidden-import', 'pyaudiowpatch',
    '--hidden-import', 'scipy.io.wavfile',
    '--copy-metadata', 'numpy',
    '--copy-metadata', 'scipy',
    '--copy-metadata', 'onnxruntime',
    '--copy-metadata', 'PyAudioWPatch',
    '--exclude-module', 'torch',
    '--exclude-module', 'pandas',
    '--exclude-module', 'matplotlib',
    '--add-data', "$manifestPath;follower_models",
    '--add-data', "$(Join-Path $modelRoot 'HarmonicKey.onnx');follower_models",
    '--add-data', "$(Join-Path $modelRoot 'LeapingSpiritPiano.onnx');follower_models",
    '--add-data', "$(Join-Path $modelRoot 'Lyre.onnx');follower_models",
    '--add-data', "$notice;.",
    '--add-data', "$specyLicense;follower_assets",
    '--add-data', "$AcousticBankPath;follower_assets",
    $entry
)
& $PythonExecutable @arguments
if ($LASTEXITCODE -ne 0) {
    throw "PyInstaller failed with exit code $LASTEXITCODE"
}
if (-not [System.IO.File]::Exists($OutputPath)) {
    throw "Follower host was not produced: $OutputPath"
}
$header = [System.IO.File]::ReadAllBytes($OutputPath)
if ($header.Length -lt 2 -or $header[0] -ne 0x4D -or $header[1] -ne 0x5A) {
    throw 'Follower host does not have a valid MZ executable header.'
}
foreach ($record in $sourceRecords) {
    $sourcePath = Join-Path $repoRoot $record.path
    if ((Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash -ne $record.sha256) {
        throw "Runtime source changed during follower compilation: $($record.path)"
    }
}
$selfCheckPath = Join-Path $buildRoot 'self-check.json'
$selfCheck = Start-Process -FilePath $OutputPath `
    -ArgumentList @('--self-check-json', ('"{0}"' -f $selfCheckPath)) `
    -WorkingDirectory $buildRoot -WindowStyle Hidden -PassThru
if (-not $selfCheck.WaitForExit(60000)) {
    $selfCheck.Kill()
    throw 'Follower dependency self-check exceeded60s; the process was stopped.'
}
$selfCheck.Refresh()
if ($selfCheck.ExitCode -ne 0 -or -not [System.IO.File]::Exists($selfCheckPath)) {
    throw "Follower dependency self-check failed: exit $($selfCheck.ExitCode), report $selfCheckPath"
}
$selfCheckReport = Get-Content -LiteralPath $selfCheckPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $selfCheckReport.ok -or $selfCheckReport.audio_opened -ne $false -or $selfCheckReport.keys_sent -ne $false) {
    throw "Follower self-check reported failure: $selfCheckPath"
}
if ($selfCheckReport.heard_memory_round_trip -ne $true `
    -or $selfCheckReport.modules -notcontains 'heard_melody' `
    -or $selfCheckReport.modules -notcontains 'predictive_memory') {
    throw "Follower memory/SQLite self-check was incomplete: $selfCheckPath"
}
$buildManifest = [ordered]@{
    format = 1
    version = $Version
    created_utc = [System.DateTime]::UtcNow.ToString('o')
    file = [System.IO.Path]::GetFileName($OutputPath)
    sha256 = (Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash
    acoustic_bank_sha256 = (Get-FileHash -LiteralPath $AcousticBankPath -Algorithm SHA256).Hash
    model_manifest_sha256 = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash
    notice_sha256 = (Get-FileHash -LiteralPath $notice -Algorithm SHA256).Hash
    specy_license_sha256 = (Get-FileHash -LiteralPath $specyLicense -Algorithm SHA256).Hash
    sources = $sourceRecords
    self_check = $selfCheckReport
    build_directory = $buildRoot
}
[System.IO.File]::WriteAllText($buildManifestPath, ($buildManifest | ConvertTo-Json -Depth 20), [System.Text.UTF8Encoding]::new($false))
Write-Output "FOLLOWER_HOST: $OutputPath"
Write-Output "FOLLOWER_HOST_SHA256: $((Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash)"
Write-Output "FOLLOWER_BUILD_MANIFEST: $buildManifestPath"
Write-Output "FOLLOWER_SELF_CHECK: $selfCheckPath"
