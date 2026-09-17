[CmdletBinding()]
param(
    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version = '1.0.0',

    [Parameter()]
    [string]$MidiRuntimeDirectory,

    [Parameter()]
    [string]$UiRuntimeDirectory,

    [Parameter()]
    [string]$FollowerHostPath,

    [Parameter()]
    [switch]$IncludeZip
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Get-Sha256Hex {
    param([Parameter(Mandatory = $true)][string]$LiteralPath)

    return (Get-FileHash -LiteralPath $LiteralPath -Algorithm SHA256).Hash.ToUpperInvariant()
}

function Get-StreamSha256Hex {
    param([Parameter(Mandatory = $true)][System.IO.Stream]$Stream)

    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha256.ComputeHash($Stream)
        return ([System.BitConverter]::ToString($bytes)).Replace('-', '')
    }
    finally {
        $sha256.Dispose()
    }
}

function Assert-RegularFile {
    param([Parameter(Mandatory = $true)][string]$LiteralPath)

    if (-not [System.IO.File]::Exists($LiteralPath)) {
        throw "Required file is missing: $LiteralPath"
    }

    $item = Get-Item -LiteralPath $LiteralPath -Force
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing a reparse-point input: $LiteralPath"
    }
}

function Copy-NewFile {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    Assert-RegularFile -LiteralPath $Source
    if ([System.IO.File]::Exists($Destination) -or [System.IO.Directory]::Exists($Destination)) {
        throw "Refusing to overwrite staging path: $Destination"
    }

    $parent = [System.IO.Path]::GetDirectoryName($Destination)
    if (-not [System.IO.Directory]::Exists($parent)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }
    [System.IO.File]::Copy($Source, $Destination, $false)
}

function Get-RelativeFileList {
    param([Parameter(Mandatory = $true)][string]$Root)

    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    return @(
        Get-ChildItem -LiteralPath $Root -File -Recurse -Force |
            ForEach-Object {
                $_.FullName.Substring($rootFull.Length).Replace('\', '/')
            } |
            Sort-Object
    )
}

function New-DeterministicZip {
    param(
        [Parameter(Mandatory = $true)][string]$SourceDirectory,
        [Parameter(Mandatory = $true)][string]$DestinationZip
    )

    if ([System.IO.File]::Exists($DestinationZip) -or [System.IO.Directory]::Exists($DestinationZip)) {
        throw "Refusing to overwrite release archive: $DestinationZip"
    }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $fixedTimestamp = [System.DateTimeOffset]::new(
        2000, 1, 1, 0, 0, 0, [System.TimeSpan]::Zero
    )
    $sourceFull = [System.IO.Path]::GetFullPath($SourceDirectory).TrimEnd('\') + '\'
    $files = @(
        Get-ChildItem -LiteralPath $SourceDirectory -File -Recurse -Force |
            Sort-Object { $_.FullName.Substring($sourceFull.Length).Replace('\', '/') }
    )

    $zipStream = [System.IO.FileStream]::new(
        $DestinationZip,
        [System.IO.FileMode]::CreateNew,
        [System.IO.FileAccess]::ReadWrite,
        [System.IO.FileShare]::None
    )
    try {
        $archive = [System.IO.Compression.ZipArchive]::new(
            $zipStream,
            [System.IO.Compression.ZipArchiveMode]::Create,
            $false
        )
        try {
            foreach ($file in $files) {
                $relative = $file.FullName.Substring($sourceFull.Length).Replace('\', '/')
                $entry = $archive.CreateEntry(
                    $relative,
                    [System.IO.Compression.CompressionLevel]::Optimal
                )
                $entry.LastWriteTime = $fixedTimestamp

                $input = [System.IO.File]::OpenRead($file.FullName)
                $output = $entry.Open()
                try {
                    $input.CopyTo($output)
                }
                finally {
                    $output.Dispose()
                    $input.Dispose()
                }
            }
        }
        finally {
            $archive.Dispose()
        }
    }
    finally {
        $zipStream.Dispose()
    }
}

function Remove-OwnedStagingDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$StagingDirectory,
        [Parameter(Mandatory = $true)][string]$DistDirectory,
        [Parameter(Mandatory = $true)][string]$ExpectedPrefix
    )

    $stageFull = [System.IO.Path]::GetFullPath($StagingDirectory).TrimEnd('\')
    $distFull = [System.IO.Path]::GetFullPath($DistDirectory).TrimEnd('\')
    $distPrefix = $distFull + '\'
    $leaf = [System.IO.Path]::GetFileName($stageFull)

    if (-not $stageFull.StartsWith($distPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove staging outside dist: $stageFull"
    }
    if (-not $leaf.StartsWith($ExpectedPrefix, [System.StringComparison]::Ordinal)) {
        throw "Refusing to remove an unowned directory: $stageFull"
    }

    if ([System.IO.Directory]::Exists($stageFull)) {
        Remove-Item -LiteralPath $stageFull -Recurse -Force
    }
}

$scriptDirectory = [System.IO.Path]::GetDirectoryName(
    [System.IO.Path]::GetFullPath($PSCommandPath)
)
$repositoryRoot = [System.IO.Path]::GetFullPath((Join-Path $scriptDirectory '..'))
$lyrioRoot = Join-Path $repositoryRoot 'Lyrio'
$toolsRoot = Join-Path $repositoryRoot 'tools'
$orchestraRoot = Join-Path $repositoryRoot 'tools\lyrio_orchestra'
$distRoot = Join-Path $lyrioRoot 'dist'

$releaseStem = "Lyrio_v$Version"
$exeName = "$releaseStem.exe"
$zipName = "${releaseStem}_Package.zip"
$exePath = Join-Path $distRoot $exeName
$zipPath = Join-Path $distRoot $zipName
$releaseDirectory = Join-Path $distRoot "Lyrio_v$Version"

$ahkSource = Join-Path $lyrioRoot 'Lyrio.ahk'
$metaFile = Join-Path $lyrioRoot 'meta.ahk'
$versionFile = Join-Path $lyrioRoot 'version.txt'
$readmeEnglish = Join-Path $lyrioRoot 'README.md'
$readmeChinese = Join-Path $lyrioRoot 'README_cn.md'
$updaterSource = Join-Path $lyrioRoot 'updater.c'
$updaterBinary = Join-Path $lyrioRoot 'updater.exe'
$tcc = Join-Path $lyrioRoot 'ahk_compiler\tcc\tcc.exe'
$ahk2Exe = Join-Path $lyrioRoot 'ahk_compiler\Ahk2Exe.exe'
$ahkBase = Join-Path $lyrioRoot 'ahk_compiler\AutoHotkeyU64.exe'
if ([string]::IsNullOrWhiteSpace($FollowerHostPath)) {
    $FollowerHostPath = Join-Path $lyrioRoot "follower_runtime\LyrioFollowerHost_v$Version.exe"
}
$followerHost = [System.IO.Path]::GetFullPath($FollowerHostPath)
$followerName = [System.IO.Path]::GetFileName($followerHost)
$followerBuildManifest = [System.IO.Path]::ChangeExtension($followerHost, 'build-manifest.json')
$followerNotice = Join-Path $lyrioRoot 'follower_runtime\THIRD_PARTY_NOTICES.txt'
$followerSpecyLicense = Join-Path $lyrioRoot 'follower_runtime\LICENSE-Specy.txt'
$ensembleModelSource = Join-Path $lyrioRoot 'EnsembleModel.ahk'
$calibrationSource = Join-Path $lyrioRoot 'F4Calibration.ahk'
$midiRuntimeFiles = @()
$uiRuntimeFiles = @()
$webAssetFiles = @('index.html', 'app.css', 'app.js')
    # A runnable folder is always produced. ZIP is only an optional additional
    # transport; it must not control whether essential runtimes are packaged.
    if ([string]::IsNullOrWhiteSpace($UiRuntimeDirectory)) {
        $UiRuntimeDirectory = Join-Path $lyrioRoot 'ui_runtime'
    }
    $UiRuntimeDirectory = [System.IO.Path]::GetFullPath($UiRuntimeDirectory)
    $uiPrefix = $UiRuntimeDirectory.TrimEnd('\') + '\'
    $uiManifestPath = Join-Path $UiRuntimeDirectory 'build-manifest.json'
    Assert-RegularFile -LiteralPath $uiManifestPath
    $uiManifest = [System.IO.File]::ReadAllText($uiManifestPath) | ConvertFrom-Json
    foreach ($uiFile in $uiManifest.files) {
        $uiPath = [System.IO.Path]::GetFullPath((Join-Path $UiRuntimeDirectory $uiFile.name))
        if (-not $uiPath.StartsWith($uiPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "UI manifest path escapes its runtime directory: $($uiFile.name)"
        }
        Assert-RegularFile -LiteralPath $uiPath
        if ((Get-Sha256Hex -LiteralPath $uiPath) -ne $uiFile.sha256.ToUpperInvariant()) {
            throw "UI runtime hash mismatch: $($uiFile.name)"
        }
        $uiRuntimeFiles += $uiFile.name.Replace('\', '/')
    }
    $uiRuntimeFiles += 'build-manifest.json'
    $uiDifference = @(Compare-Object -ReferenceObject @($uiRuntimeFiles | Sort-Object) -DifferenceObject @(Get-RelativeFileList -Root $UiRuntimeDirectory))
    if ($uiDifference.Count -ne 0 -or $uiRuntimeFiles -notcontains 'LyrioWebHost.exe') {
        throw 'UI runtime is missing its entry point or differs from its verified manifest.'
    }
    foreach ($asset in $webAssetFiles) {
        Assert-RegularFile -LiteralPath (Join-Path $lyrioRoot "web\$asset")
    }
    if ([string]::IsNullOrWhiteSpace($MidiRuntimeDirectory)) {
        $MidiRuntimeDirectory = Join-Path $lyrioRoot 'midi_runtime'
    }
    $MidiRuntimeDirectory = [System.IO.Path]::GetFullPath($MidiRuntimeDirectory)
    $runtimePrefix = $MidiRuntimeDirectory.TrimEnd('\') + '\'
    $runtimeManifestPath = Join-Path $MidiRuntimeDirectory 'runtime_manifest.json'
    Assert-RegularFile -LiteralPath $runtimeManifestPath
    $runtimeManifest = [System.IO.File]::ReadAllText($runtimeManifestPath) | ConvertFrom-Json
    if ($runtimeManifest.engine_version -ne '1.0.0' -or $runtimeManifest.entry -ne 'LyrioMidiEngine.exe') {
        throw 'MIDI runtime manifest has an incompatible protocol version or entry point.'
    }
    foreach ($runtimeFile in $runtimeManifest.files) {
        $runtimePath = [System.IO.Path]::GetFullPath((Join-Path $MidiRuntimeDirectory $runtimeFile.path))
        if (-not $runtimePath.StartsWith($runtimePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "MIDI manifest path escapes its runtime directory: $($runtimeFile.path)"
        }
        Assert-RegularFile -LiteralPath $runtimePath
        if ((Get-Sha256Hex -LiteralPath $runtimePath) -ne $runtimeFile.sha256.ToUpperInvariant()) {
            throw "MIDI runtime hash mismatch: $($runtimeFile.path)"
        }
        $midiRuntimeFiles += $runtimeFile.path.Replace('\', '/')
    }
    $midiRuntimeFiles += 'runtime_manifest.json'
    $midiDifference = @(Compare-Object -ReferenceObject @($midiRuntimeFiles | Sort-Object) -DifferenceObject @(Get-RelativeFileList -Root $MidiRuntimeDirectory))
    if ($midiDifference.Count -ne 0) {
        throw 'MIDI runtime contains missing or unexpected files compared with its verified manifest.'
    }

# This is the exact runtime-tool payload shipped by the v3.2.1 package. It is
# deliberately explicit: new tests, local settings/logs, caches, and application
# source files cannot enter a release merely by appearing in a source directory.
$runtimeToolFiles = @(
    'ahk_probe.ahk',
    'ahk_probe2.ahk',
    'audio_separate_demucs.py',
    'audio_to_midi_pipeline.py',
    'audio_to_midi_pipeline_USAGE.md',
    'audio_transcribe_basic_pitch.py',
    'lyrio_generate_all.py',
    'lyrio_generate_select.py',
    'lyrio_midi_prepare.py',
    'lyrio_midi_events.md',
    'LYRIO_PIPELINE.md',
    'lyrio_pipeline.py',
    'lyrio_pipeline_guitar.py',
    'lyrio_pipeline_guitar_literal.py',
    'lyrio_pipeline_highlight.py',
    'lyrio_pipeline_horn.py',
    'lyrio_pipeline_horn_literal.py',
    'lyrio_pipeline_literal.py',
    'lyrio_pipeline_literal_arranged.py',
    'lyrio_pipeline_literal_human.py',
    'lyrio_pipeline_literal_melodylock.py',
    'lyrio_pipeline_literal_melodylock_ensemble.py',
    'lyrio_pipeline_literal_transcription.py',
    'LYRIO_PIPELINE_LONGNOTE.md',
    'lyrio_pipeline_longnote.py',
    'lyrio_pipeline_longnote_human.py',
    'lyrio_pipeline_longnote_human_v2.py',
    'lyrio_pipeline_restore.py',
    'lyrio_pipeline_sky_duet.py',
    'lyrio_pipeline_sky_handpan_melodylock.py',
    'lyrio_pipeline_sky_literal.py',
    'lyrio_pipeline_sky_melodylock.py',
    'lyrio_pipeline_sky_melodylock_human.py',
    'lyrio_pipeline_sky_violin_piano.py',
    'lyrio_pipeline_sky_violin_piano_all_versions.py',
    'lyrio_pipeline_sky_violin_piano_interpreted.py',
    'lyrio_pipeline_sky_violin_piano_smooth.py',
    'lyrio_pipeline_yihuan_ballad36.py',
    'lyrio_pipeline_yihuan_lowlead36.py',
    'lyrio_pipeline_yihuan_melodylock.py',
    'lyrio_pipeline_yihuan_midlead36.py',
    'lyrio_pipeline_yihuan_noki_like.py',
    'lyrio_pipeline_yihuan_restore36.py',
    'midi_to_lyrio_dense3layer.py'
)

$orchestraFiles = @(
    '__init__.py',
    'client_config.py',
    'conductor.py',
    'lyrio_parser.py',
    'lyrio_sheet.py',
    'keymaps.py',
    'midi_import.py',
    'playback.py',
    'player_client.py',
    'project.py',
    'project_tool.py',
    'window_focus.py'
)

$requiredBuildFiles = @(
    $ahkSource,
    $metaFile,
    $versionFile,
    $readmeEnglish,
    $readmeChinese,
    $updaterSource,
    $tcc,
    $ahk2Exe,
    $ahkBase,
    $followerHost,
    $followerBuildManifest,
    $followerNotice,
    $followerSpecyLicense,
    $ensembleModelSource,
    $calibrationSource
)
foreach ($required in $requiredBuildFiles) {
    Assert-RegularFile -LiteralPath $required
}

$escapedVersion = [System.Text.RegularExpressions.Regex]::Escape($Version)
$metaText = [System.IO.File]::ReadAllText($metaFile)
$versionText = [System.IO.File]::ReadAllText($versionFile).Trim()
$ahkText = [System.IO.File]::ReadAllText($ahkSource)
$calibrationText = [System.IO.File]::ReadAllText($calibrationSource)
$embeddedFollowerPath = [System.IO.Path]::GetFullPath((Join-Path $lyrioRoot "follower_runtime\$followerName"))
if ($embeddedFollowerPath -ne $followerHost) {
    throw 'FollowerHostPath must identify the follower_runtime file referenced by FileInstall.'
}
$followerReferences = @([System.Text.RegularExpressions.Regex]::Matches($calibrationText, 'LyrioFollowerHost_v\d+\.\d+\.\d+\.exe'))
if ($followerReferences.Count -lt 2 -or @($followerReferences | Where-Object { $_.Value -ne $followerName }).Count -ne 0) {
    throw "F4Calibration.ahk must embed and launch the selected follower host: $followerName"
}
$hostManifest = Get-Content -LiteralPath $followerBuildManifest -Raw -Encoding UTF8 | ConvertFrom-Json
if ($hostManifest.version -ne $Version -or $hostManifest.file -ne $followerName -or
    $hostManifest.sha256.ToUpperInvariant() -ne (Get-Sha256Hex -LiteralPath $followerHost) -or
    -not $hostManifest.self_check.ok) {
    throw 'Follower host version, hash or dependency self-check does not match its build manifest.'
}
foreach ($source in $hostManifest.sources) {
    $sourcePath = [System.IO.Path]::GetFullPath((Join-Path $repositoryRoot $source.path))
    $sourcePrefix = [System.IO.Path]::GetFullPath((Join-Path $toolsRoot 'follower_ml')).TrimEnd('\') + '\'
    if (-not $sourcePath.StartsWith($sourcePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Follower source manifest escapes its source directory: $($source.path)"
    }
    Assert-RegularFile -LiteralPath $sourcePath
    if ((Get-Sha256Hex -LiteralPath $sourcePath) -ne $source.sha256.ToUpperInvariant()) {
        throw "Follower source changed after host compilation: $($source.path)"
    }
}
$metaVersionPattern = '(?m)^\s*version\s*:=\s*"' + $escapedVersion + '"\s*$'
if ($metaText -notmatch $metaVersionPattern) {
    throw "meta.ahk does not declare release version $Version."
}
if ($versionText -ne $Version) {
    throw "version.txt contains '$versionText', expected '$Version'."
}
if ($ahkText -notmatch '(?m)^\s*;@Ahk2Exe-SetName\s+Lyrio\s*$') {
    throw 'Lyrio.ahk does not declare PE product name Lyrio.'
}
if ($ahkText -notmatch "(?m)^\s*;@Ahk2Exe-SetVersion\s+$escapedVersion\.0\s*$") {
    throw "Lyrio.ahk does not declare PE version $Version.0."
}
foreach ($relative in $runtimeToolFiles) {
    Assert-RegularFile -LiteralPath (Join-Path $toolsRoot $relative)
}
foreach ($relative in $orchestraFiles) {
    Assert-RegularFile -LiteralPath (Join-Path $orchestraRoot $relative)
}

if ([System.IO.File]::Exists($updaterBinary) -or [System.IO.Directory]::Exists($updaterBinary)) {
    throw "Refusing to overwrite pre-existing temporary compiler input: $updaterBinary"
}
if ([System.IO.File]::Exists($distRoot)) {
    throw "The dist path is a file, not a directory: $distRoot"
}
if (-not [System.IO.Directory]::Exists($distRoot)) {
    [void][System.IO.Directory]::CreateDirectory($distRoot)
}
if ([System.IO.File]::Exists($exePath) -or [System.IO.Directory]::Exists($exePath)) {
    throw "Release already exists; choose a new version (nothing was overwritten): $exePath"
}
if (Test-Path -LiteralPath $releaseDirectory) {
    throw "Release folder already exists; nothing was overwritten: $releaseDirectory"
}
if ($IncludeZip -and ([System.IO.File]::Exists($zipPath) -or [System.IO.Directory]::Exists($zipPath))) {
    throw "Release already exists; choose a new version (nothing was overwritten): $zipPath"
}

$stagingPrefix = ".stage-${releaseStem}-"
$stagingRoot = Join-Path $distRoot ($stagingPrefix + [System.Guid]::NewGuid().ToString('N'))
$compilerLogToken = [System.Guid]::NewGuid().ToString('N')
$compilerStdoutPath = Join-Path $distRoot ".ahk2exe-${releaseStem}-${compilerLogToken}.stdout.log"
$compilerStderrPath = Join-Path $distRoot ".ahk2exe-${releaseStem}-${compilerLogToken}.stderr.log"
$tccStarted = $false
$buildCompleted = $false

try {
    Push-Location -LiteralPath $lyrioRoot
    try {
        $tccStarted = $true
        & $tcc '.\updater.c' '-luser32'
        if ($LASTEXITCODE -ne 0) {
            throw "tcc failed with exit code $LASTEXITCODE"
        }
        Assert-RegularFile -LiteralPath $updaterBinary

        # Ahk2Exe is intentionally launched with Lyrio as its working directory:
        # relative includes and the freshly generated updater.exe resolve there.
        $compilerArguments = @(
            '/in', '.\Lyrio.ahk',
            '/out', $exePath,
            '/base', '.\ahk_compiler\AutoHotkeyU64.exe',
            '/cp', '65001',
            # Keep PE resources readable for byte-for-byte embedded-host
            # verification. The PyInstaller follower payload is already packed.
            '/compress', '0',
            '/silent', 'verbose'
        )
        $compilerProcess = Start-Process `
            -FilePath $ahk2Exe `
            -ArgumentList $compilerArguments `
            -WorkingDirectory $lyrioRoot `
            -WindowStyle Hidden `
            -RedirectStandardOutput $compilerStdoutPath `
            -RedirectStandardError $compilerStderrPath `
            -Wait `
            -PassThru
        if ($compilerProcess.ExitCode -ne 0) {
            $compilerStdout = if ([System.IO.File]::Exists($compilerStdoutPath)) {
                [System.IO.File]::ReadAllText($compilerStdoutPath).Trim()
            }
            else {
                ''
            }
            $compilerStderr = if ([System.IO.File]::Exists($compilerStderrPath)) {
                [System.IO.File]::ReadAllText($compilerStderrPath).Trim()
            }
            else {
                ''
            }
            $compilerDetails = @($compilerStdout, $compilerStderr) |
                Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            if ($compilerDetails.Count -eq 0) {
                $compilerDetails = @('(Ahk2Exe returned no diagnostic text.)')
            }
            throw "Ahk2Exe failed with exit code $($compilerProcess.ExitCode):`n$($compilerDetails -join "`n")"
        }
        Assert-RegularFile -LiteralPath $exePath

		$header = [System.IO.File]::ReadAllBytes($exePath)
		if ($header.Length -lt 2 -or $header[0] -ne 0x4D -or $header[1] -ne 0x5A) {
			throw 'Compiled output does not have a valid MZ executable header.'
		}
		$versionInfo = (Get-Item -LiteralPath $exePath -Force).VersionInfo
		$expectedPeVersion = "$Version.0"
		if ($versionInfo.FileVersion.Trim() -ne $expectedPeVersion) {
			throw "Compiled FileVersion '$($versionInfo.FileVersion)' is not $expectedPeVersion."
		}
		if ($versionInfo.ProductVersion.Trim() -ne $expectedPeVersion) {
			throw "Compiled ProductVersion '$($versionInfo.ProductVersion)' is not $expectedPeVersion."
		}
		if ($versionInfo.ProductName.Trim() -ne 'Lyrio') {
			throw "Compiled ProductName '$($versionInfo.ProductName)' is unexpected."
		}
    }
    finally {
        Pop-Location
    }

    if ([System.IO.Directory]::Exists($stagingRoot) -or [System.IO.File]::Exists($stagingRoot)) {
        throw "Generated staging path unexpectedly exists: $stagingRoot"
    }
    [void][System.IO.Directory]::CreateDirectory($stagingRoot)

    Copy-NewFile -Source $exePath -Destination (Join-Path $stagingRoot $exeName)
    Copy-NewFile -Source $readmeEnglish -Destination (Join-Path $stagingRoot 'README.md')
    Copy-NewFile -Source $readmeChinese -Destination (Join-Path $stagingRoot 'README_cn.md')
    Copy-NewFile -Source $versionFile -Destination (Join-Path $stagingRoot 'version.txt')
    Copy-NewFile -Source $followerNotice -Destination (Join-Path $stagingRoot 'follower_notices\THIRD_PARTY_NOTICES.txt')
    Copy-NewFile -Source $followerSpecyLicense -Destination (Join-Path $stagingRoot 'follower_notices\LICENSE-Specy.txt')
    foreach ($relative in $midiRuntimeFiles) {
        Copy-NewFile -Source (Join-Path $MidiRuntimeDirectory $relative) `
            -Destination (Join-Path $stagingRoot (Join-Path 'midi_runtime' $relative))
    }
    foreach ($relative in $uiRuntimeFiles) {
        Copy-NewFile -Source (Join-Path $UiRuntimeDirectory $relative) `
            -Destination (Join-Path $stagingRoot (Join-Path 'ui_runtime' $relative))
    }
    foreach ($relative in $webAssetFiles) {
        Copy-NewFile -Source (Join-Path $lyrioRoot "web\$relative") `
            -Destination (Join-Path $stagingRoot (Join-Path 'web' $relative))
    }

    foreach ($relative in $runtimeToolFiles) {
        Copy-NewFile `
            -Source (Join-Path $toolsRoot $relative) `
            -Destination (Join-Path $stagingRoot (Join-Path 'tools' $relative))
    }
    foreach ($relative in $orchestraFiles) {
        Copy-NewFile `
            -Source (Join-Path $orchestraRoot $relative) `
            -Destination (Join-Path $stagingRoot (Join-Path 'tools\lyrio_orchestra' $relative))
    }

    $expectedEntries = @(
        $exeName,
        'README.md',
        'README_cn.md',
        'version.txt',
        'follower_notices/THIRD_PARTY_NOTICES.txt',
        'follower_notices/LICENSE-Specy.txt'
    )
    $expectedEntries += $runtimeToolFiles | ForEach-Object { "tools/$($_.Replace('\', '/'))" }
    $expectedEntries += $orchestraFiles | ForEach-Object { "tools/lyrio_orchestra/$($_.Replace('\', '/'))" }
    $expectedEntries += $midiRuntimeFiles | ForEach-Object { "midi_runtime/$($_.Replace('\', '/'))" }
    $expectedEntries += $uiRuntimeFiles | ForEach-Object { "ui_runtime/$($_.Replace('\', '/'))" }
    $expectedEntries += $webAssetFiles | ForEach-Object { "web/$_" }
    $expectedEntries = @($expectedEntries | Sort-Object)

    $actualEntries = @(Get-RelativeFileList -Root $stagingRoot)
    $entryDifference = @(Compare-Object -ReferenceObject $expectedEntries -DifferenceObject $actualEntries)
    if ($entryDifference.Count -ne 0) {
        $details = ($entryDifference | Out-String).Trim()
        throw "Staging whitelist mismatch:`n$details"
    }

    $forbidden = @(
        $actualEntries | Where-Object {
            $_ -match '(^|/)test_[^/]*\.py$' -or
            $_ -match '(^|/)__pycache__(/|$)' -or
            $_ -match '\.(ini|log|pyc|pyo|c|h)$' -or
            $_ -match '(^|/)(Lyrio|Gui|Ensemble|EnsembleFollower|EnsembleScore)\.ahk$'
        }
    )
    if ($forbidden.Count -ne 0) {
        throw "Forbidden release content detected: $($forbidden -join ', ')"
    }

    $standaloneExeHash = Get-Sha256Hex -LiteralPath $exePath
    $stagedExeHash = Get-Sha256Hex -LiteralPath (Join-Path $stagingRoot $exeName)
    if ($standaloneExeHash -ne $stagedExeHash) {
        throw 'The staged executable hash differs from the standalone executable.'
    }

    $payloadRecords = @(
        foreach ($relative in $actualEntries) {
            $payloadPath = Join-Path $stagingRoot $relative
            [ordered]@{
                path = $relative
                size = (Get-Item -LiteralPath $payloadPath).Length
                sha256 = Get-Sha256Hex -LiteralPath $payloadPath
            }
        }
    )
    $releaseManifest = [ordered]@{
        format = 1
        version = $Version
        created_utc = [System.DateTime]::UtcNow.ToString('o')
        entry = $exeName
        files = $payloadRecords
        embedded_follower = $hostManifest
        source = [ordered]@{
            ahk_sha256 = Get-Sha256Hex -LiteralPath $ahkSource
            ensemble_model_sha256 = Get-Sha256Hex -LiteralPath $ensembleModelSource
            calibration_ui_sha256 = Get-Sha256Hex -LiteralPath $calibrationSource
            meta_sha256 = Get-Sha256Hex -LiteralPath $metaFile
        }
    }
    [System.IO.File]::WriteAllText((Join-Path $stagingRoot 'build-manifest.json'),
        ($releaseManifest | ConvertTo-Json -Depth 30), [System.Text.UTF8Encoding]::new($false))
    $expectedEntries += 'build-manifest.json'
    $expectedEntries = @($expectedEntries | Sort-Object)

    if ($IncludeZip) {
    New-DeterministicZip -SourceDirectory $stagingRoot -DestinationZip $zipPath

    $archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        $zipEntries = @($archive.Entries | Sort-Object FullName)
        $zipNames = @($zipEntries | ForEach-Object { $_.FullName.Replace('\', '/') })
        $zipDifference = @(Compare-Object -ReferenceObject $expectedEntries -DifferenceObject $zipNames)
        if ($zipDifference.Count -ne 0) {
            $details = ($zipDifference | Out-String).Trim()
            throw "ZIP whitelist mismatch:`n$details"
        }

        $embeddedExe = @($zipEntries | Where-Object { $_.FullName.Replace('\', '/') -eq $exeName })
        if ($embeddedExe.Count -ne 1) {
            throw "ZIP must contain exactly one $exeName entry; found $($embeddedExe.Count)."
        }

        $embeddedStream = $embeddedExe[0].Open()
        try {
            $embeddedExeHash = Get-StreamSha256Hex -Stream $embeddedStream
        }
        finally {
            $embeddedStream.Dispose()
        }
        if ($standaloneExeHash -ne $embeddedExeHash) {
            throw 'ZIP-embedded executable hash differs from the standalone executable.'
        }

        $zipContents = @(
            $zipEntries | ForEach-Object {
                [PSCustomObject]@{
                    Length = $_.Length
                    Path = $_.FullName.Replace('\', '/')
                }
            }
        )
    }
    finally {
        $archive.Dispose()
    }

    $zipHash = Get-Sha256Hex -LiteralPath $zipPath

    Write-Output "EXE: $exePath"
    Write-Output "EXE_SHA256: $standaloneExeHash"
    Write-Output "ZIP: $zipPath"
    Write-Output "ZIP_SHA256: $zipHash"
    Write-Output "ZIP_EXE_SHA256: $embeddedExeHash"
    Write-Output "ZIP_FILES: $($zipContents.Count)"
    Write-Output "MIDI_RUNTIME_FILES: $($midiRuntimeFiles.Count)"

    }

    # Publish only this newly created staging directory inside this exact dist.
    $stageFull = [System.IO.Path]::GetFullPath($stagingRoot).TrimEnd('\')
    $releaseFull = [System.IO.Path]::GetFullPath($releaseDirectory).TrimEnd('\')
    $distPrefix = [System.IO.Path]::GetFullPath($distRoot).TrimEnd('\') + '\'
    if (-not $stageFull.StartsWith($distPrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
        -not $releaseFull.StartsWith($distPrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
        -not [System.IO.Path]::GetFileName($stageFull).StartsWith($stagingPrefix, [System.StringComparison]::Ordinal) -or
        [System.IO.Path]::GetFileName($releaseFull) -ne "Lyrio_v$Version") {
        throw 'Refusing to publish a release folder outside its verified staging/dist paths.'
    }
    [System.IO.Directory]::Move($stageFull, $releaseFull)
    Write-Output "EXE: $exePath"
    Write-Output "EXE_SHA256: $standaloneExeHash"
    Write-Output "RELEASE_FOLDER: $releaseDirectory"
    Write-Output "RELEASE_MANIFEST: $(Join-Path $releaseDirectory 'build-manifest.json')"
    Write-Output "RELEASE_FILES: $($expectedEntries.Count)"
    $buildCompleted = $true
}
finally {
    foreach ($compilerLogPath in @($compilerStdoutPath, $compilerStderrPath)) {
        if ([System.IO.File]::Exists($compilerLogPath)) {
            $compilerLogItem = Get-Item -LiteralPath $compilerLogPath -Force
            $expectedCompilerLog = [System.IO.Path]::GetFullPath($compilerLogPath)
            $expectedDistPrefix = [System.IO.Path]::GetFullPath($distRoot).TrimEnd('\') + '\'
            if (
                $compilerLogItem.FullName -eq $expectedCompilerLog -and
                $expectedCompilerLog.StartsWith($expectedDistPrefix, [System.StringComparison]::OrdinalIgnoreCase) -and
                ($compilerLogItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0
            ) {
                Remove-Item -LiteralPath $expectedCompilerLog -Force
            }
            else {
                Write-Warning "Compiler diagnostic was not removed because its identity was unsafe: $compilerLogPath"
            }
        }
    }

    # Never delete dist or any pre-existing updater. The preflight above guarantees
    # this exact path was absent before tcc was launched.
    if ($tccStarted -and [System.IO.File]::Exists($updaterBinary)) {
        $updaterItem = Get-Item -LiteralPath $updaterBinary -Force
        $expectedUpdater = [System.IO.Path]::GetFullPath($updaterBinary)
        if (
            $updaterItem.FullName -eq $expectedUpdater -and
            ($updaterItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0
        ) {
            Remove-Item -LiteralPath $expectedUpdater -Force
        }
        else {
            Write-Warning "Temporary updater was not removed because its identity was unsafe: $updaterBinary"
        }
    }

    if (-not $buildCompleted -and [System.IO.Directory]::Exists($stagingRoot)) {
        Write-Warning "Build did not complete; diagnostic staging was preserved: $stagingRoot"
    }
}
