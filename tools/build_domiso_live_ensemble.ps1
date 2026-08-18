[CmdletBinding()]
param(
    [Parameter()]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version = '4.0.5'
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
$domisoRoot = Join-Path $repositoryRoot 'Domiso'
$toolsRoot = Join-Path $repositoryRoot 'tools'
$orchestraRoot = Join-Path $repositoryRoot 'Domiso-Orchestra\domiso_orchestra'
$distRoot = Join-Path $domisoRoot 'dist'

$releaseStem = "Domiso_LiveEnsemble_v$Version"
$exeName = "$releaseStem.exe"
$zipName = "${releaseStem}_Package.zip"
$exePath = Join-Path $distRoot $exeName
$zipPath = Join-Path $distRoot $zipName

$ahkSource = Join-Path $domisoRoot 'DoMiSo.ahk'
$metaFile = Join-Path $domisoRoot 'meta.ahk'
$versionFile = Join-Path $domisoRoot 'version.txt'
$readmeEnglish = Join-Path $domisoRoot 'README.md'
$readmeChinese = Join-Path $domisoRoot 'README_cn.md'
$updaterSource = Join-Path $domisoRoot 'updater.c'
$updaterBinary = Join-Path $domisoRoot 'updater.exe'
$tcc = Join-Path $domisoRoot 'ahk_compiler\tcc\tcc.exe'
$ahk2Exe = Join-Path $domisoRoot 'ahk_compiler\Ahk2Exe.exe'
$ahkBase = Join-Path $domisoRoot 'ahk_compiler\AutoHotkeyU64.exe'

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
    'domiso_generate_all.py',
    'domiso_generate_select.py',
    'DOMISO_PIPELINE.md',
    'domiso_pipeline.py',
    'domiso_pipeline_guitar.py',
    'domiso_pipeline_guitar_literal.py',
    'domiso_pipeline_highlight.py',
    'domiso_pipeline_horn.py',
    'domiso_pipeline_horn_literal.py',
    'domiso_pipeline_literal.py',
    'domiso_pipeline_literal_arranged.py',
    'domiso_pipeline_literal_human.py',
    'domiso_pipeline_literal_melodylock.py',
    'domiso_pipeline_literal_melodylock_ensemble.py',
    'domiso_pipeline_literal_transcription.py',
    'DOMISO_PIPELINE_LONGNOTE.md',
    'domiso_pipeline_longnote.py',
    'domiso_pipeline_longnote_human.py',
    'domiso_pipeline_longnote_human_v2.py',
    'domiso_pipeline_restore.py',
    'domiso_pipeline_sky_duet.py',
    'domiso_pipeline_sky_handpan_melodylock.py',
    'domiso_pipeline_sky_literal.py',
    'domiso_pipeline_sky_melodylock.py',
    'domiso_pipeline_sky_melodylock_human.py',
    'domiso_pipeline_sky_violin_piano.py',
    'domiso_pipeline_sky_violin_piano_all_versions.py',
    'domiso_pipeline_sky_violin_piano_interpreted.py',
    'domiso_pipeline_sky_violin_piano_smooth.py',
    'domiso_pipeline_yihuan_ballad36.py',
    'domiso_pipeline_yihuan_lowlead36.py',
    'domiso_pipeline_yihuan_melodylock.py',
    'domiso_pipeline_yihuan_midlead36.py',
    'domiso_pipeline_yihuan_noki_like.py',
    'domiso_pipeline_yihuan_restore36.py',
    'midi_to_domiso_dense3layer.py'
)

$orchestraFiles = @(
    '__init__.py',
    'client_config.py',
    'conductor.py',
    'domiso_parser.py',
    'domiso_sheet.py',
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
    $ahkBase
)
foreach ($required in $requiredBuildFiles) {
    Assert-RegularFile -LiteralPath $required
}

$escapedVersion = [System.Text.RegularExpressions.Regex]::Escape($Version)
$metaText = [System.IO.File]::ReadAllText($metaFile)
$versionText = [System.IO.File]::ReadAllText($versionFile).Trim()
$ahkText = [System.IO.File]::ReadAllText($ahkSource)
$metaVersionPattern = '(?m)^\s*version\s*:=\s*"' + $escapedVersion + '"\s*$'
if ($metaText -notmatch $metaVersionPattern) {
    throw "meta.ahk does not declare release version $Version."
}
if ($versionText -ne $Version) {
    throw "version.txt contains '$versionText', expected '$Version'."
}
if ($ahkText -notmatch '(?m)^\s*;@Ahk2Exe-SetName\s+Domiso Live Ensemble\s*$') {
    throw 'DoMiSo.ahk does not declare PE product name Domiso Live Ensemble.'
}
if ($ahkText -notmatch "(?m)^\s*;@Ahk2Exe-SetVersion\s+$escapedVersion\.0\s*$") {
    throw "DoMiSo.ahk does not declare PE version $Version.0."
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
if ([System.IO.File]::Exists($zipPath) -or [System.IO.Directory]::Exists($zipPath)) {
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
    Push-Location -LiteralPath $domisoRoot
    try {
        $tccStarted = $true
        & $tcc '.\updater.c' '-luser32'
        if ($LASTEXITCODE -ne 0) {
            throw "tcc failed with exit code $LASTEXITCODE"
        }
        Assert-RegularFile -LiteralPath $updaterBinary

        # Ahk2Exe is intentionally launched with Domiso as its working directory:
        # relative includes and the freshly generated updater.exe resolve there.
        $compilerArguments = @(
            '/in', '.\DoMiSo.ahk',
            '/out', $exePath,
            '/base', '.\ahk_compiler\AutoHotkeyU64.exe',
            '/cp', '65001',
            '/compress', '1',
            '/silent', 'verbose'
        )
        $compilerProcess = Start-Process `
            -FilePath $ahk2Exe `
            -ArgumentList $compilerArguments `
            -WorkingDirectory $domisoRoot `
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
		if ($versionInfo.ProductName.Trim() -ne 'Domiso Live Ensemble') {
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

    foreach ($relative in $runtimeToolFiles) {
        Copy-NewFile `
            -Source (Join-Path $toolsRoot $relative) `
            -Destination (Join-Path $stagingRoot (Join-Path 'tools' $relative))
    }
    foreach ($relative in $orchestraFiles) {
        Copy-NewFile `
            -Source (Join-Path $orchestraRoot $relative) `
            -Destination (Join-Path $stagingRoot (Join-Path 'tools\domiso_orchestra' $relative))
    }

    $expectedEntries = @(
        $exeName,
        'README.md',
        'README_cn.md'
    )
    $expectedEntries += $runtimeToolFiles | ForEach-Object { "tools/$($_.Replace('\', '/'))" }
    $expectedEntries += $orchestraFiles | ForEach-Object { "tools/domiso_orchestra/$($_.Replace('\', '/'))" }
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
            $_ -match '(^|/)(DoMiSo|Gui|Ensemble|EnsembleFollower|EnsembleScore)\.ahk$'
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
    Write-Output 'ZIP_CONTENTS:'
    foreach ($entry in $zipContents) {
        Write-Output ('{0,12}  {1}' -f $entry.Length, $entry.Path)
    }

    Remove-OwnedStagingDirectory `
        -StagingDirectory $stagingRoot `
        -DistDirectory $distRoot `
        -ExpectedPrefix $stagingPrefix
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
