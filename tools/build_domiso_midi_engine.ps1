[CmdletBinding()]
param(
    [Parameter()]
    [string]$Destination = '',

    [Parameter()]
    [string]$Python = 'python',

    [Parameter()]
    [switch]$SkipSmokeTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$toolRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
$projectRoot = [System.IO.Directory]::GetParent($toolRoot).FullName
$artifactRoot = Join-Path $projectRoot 'artifacts\ui_implementation_20260915'
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $artifactRoot 'midi_runtime'
}
$Destination = [System.IO.Path]::GetFullPath($Destination)
if (Test-Path -LiteralPath $Destination) {
    throw "Destination already exists; choose a fresh staging directory: $Destination"
}

$buildId = [DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss_fff')
$buildRoot = Join-Path $artifactRoot "midi_engine_build_$buildId"
$distRoot = Join-Path $buildRoot 'dist'
$workRoot = Join-Path $buildRoot 'work'
[void][System.IO.Directory]::CreateDirectory($buildRoot)
$entry = Join-Path $toolRoot 'domiso_midi_prepare.py'
$modules = @(& $Python $entry --list-modules)
if ($LASTEXITCODE -ne 0 -or $modules.Count -lt 31) {
    throw 'Cannot enumerate the complete MIDI recipe modules'
}
$pyInstallerArgs = @(
    '-m', 'PyInstaller', '--noconfirm', '--clean', '--onedir', '--console',
    '--name', 'DomisoMidiEngine', '--distpath', $distRoot,
    '--workpath', $workRoot, '--specpath', $buildRoot,
    '--paths', $toolRoot, '--collect-all', 'mido'
)
foreach ($module in $modules) {
    if ($module -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') {
        throw "Unexpected module name: $module"
    }
    $pyInstallerArgs += @('--hidden-import', $module)
}
$pyInstallerArgs += $entry
$savedPreference = $ErrorActionPreference
try {
    # Windows PowerShell 5 treats native stderr progress as ErrorRecord objects.
    # PyInstaller logs normal INFO lines there; decide success by exit code.
    $ErrorActionPreference = 'Continue'
    & $Python @pyInstallerArgs 2>&1 | ForEach-Object { $_.ToString() } | Tee-Object -FilePath (Join-Path $buildRoot 'build.log') | Out-Host
    $buildExit = $LASTEXITCODE
}
finally {
    $ErrorActionPreference = $savedPreference
}
if ($buildExit -ne 0) {
    throw "PyInstaller failed; see $buildRoot\build.log"
}

$builtRuntime = Join-Path $distRoot 'DomisoMidiEngine'
$builtExe = Join-Path $builtRuntime 'DomisoMidiEngine.exe'
if (-not (Test-Path -LiteralPath $builtExe -PathType Leaf)) {
    throw "PyInstaller did not produce the engine: $builtExe"
}
if (-not $SkipSmokeTest) {
    & $Python (Join-Path $toolRoot 'test_domiso_midi_packaged.py') $builtExe --report (Join-Path $buildRoot 'smoke-test.json')
    if ($LASTEXITCODE -ne 0) {
        throw 'Packaged MIDI engine smoke test failed; staging was not published'
    }
}

[void][System.IO.Directory]::CreateDirectory($Destination)
foreach ($item in Get-ChildItem -LiteralPath $builtRuntime -Force) {
    Copy-Item -LiteralPath $item.FullName -Destination $Destination -Recurse -ErrorAction Stop
}
Copy-Item -LiteralPath (Join-Path $toolRoot 'domiso_midi_events.md') -Destination (Join-Path $Destination 'PROTOCOL.md')

$files = @(Get-ChildItem -LiteralPath $Destination -Recurse -File | Sort-Object FullName | ForEach-Object {
    [ordered]@{
        path = $_.FullName.Substring($Destination.Length + 1).Replace('\', '/')
        bytes = $_.Length
        sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$manifest = [ordered]@{
    engine_version = '1.0.0'
    built_utc = [DateTime]::UtcNow.ToString('o')
    entry = 'DomisoMidiEngine.exe'
    bundled_modules = $modules
    files = $files
}
$manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $Destination 'runtime_manifest.json') -Encoding utf8
Write-Output "MIDI_RUNTIME=$Destination"
Write-Output "MIDI_BUILD=$buildRoot"
