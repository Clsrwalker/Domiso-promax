param(
    [string]$OutputDirectory = (Join-Path $PSScriptRoot '../../Domiso/ui_runtime'),
    [string]$AssetsDirectory = ''
)
$ErrorActionPreference = 'Stop'
$projectPath = Join-Path $PSScriptRoot 'DomisoWebHost.csproj'
$outputPath = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null
$stagePath = Join-Path $PSScriptRoot 'obj/package-output'
& dotnet build $projectPath -c Release --nologo -o $stagePath
if ($LASTEXITCODE -ne 0) { throw 'Domiso Web host build failed.' }
foreach ($name in @('DomisoWebHost.exe', 'DomisoWebHost.exe.config', 'Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll')) {
    Copy-Item -LiteralPath (Join-Path $stagePath $name) -Destination (Join-Path $outputPath $name) -Force
}
$packagePath = Join-Path $env:USERPROFILE '.nuget/packages/microsoft.web.webview2/1.0.3485.44'
$loaderPath = Join-Path $packagePath 'runtimes/win-x64/native/WebView2Loader.dll'
Copy-Item -LiteralPath $loaderPath -Destination (Join-Path $outputPath 'WebView2Loader.dll') -Force
foreach ($unusedName in @('DomisoWebHost.pdb', 'Microsoft.Web.WebView2.Wpf.dll')) {
    $unusedPath = Join-Path $outputPath $unusedName
    if (Test-Path -LiteralPath $unusedPath) { Remove-Item -LiteralPath $unusedPath -Force }
}
# This generated dependency subtree previously held a duplicate loader. The only
# required x64 loader is copied explicitly above; verify scope before removal.
$unusedRuntimes = [IO.Path]::GetFullPath((Join-Path $outputPath 'runtimes'))
if (!$unusedRuntimes.StartsWith($outputPath.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid runtime cleanup scope.' }
if (Test-Path -LiteralPath $unusedRuntimes) { Remove-Item -LiteralPath $unusedRuntimes -Recurse -Force }
$licensePath = Join-Path $outputPath 'licenses'
New-Item -ItemType Directory -Path $licensePath -Force | Out-Null
Get-ChildItem -LiteralPath $packagePath -File | Where-Object { $_.Name -match 'license|notice' } | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $licensePath -Force }
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'THIRD-PARTY-NOTICES.md') -Destination $licensePath -Force
if ($AssetsDirectory) {
    $assetsPath = [IO.Path]::GetFullPath($AssetsDirectory)
    if (!(Test-Path -LiteralPath (Join-Path $assetsPath 'index.html'))) { throw 'Assets directory must contain index.html.' }
    $targetAssets = Join-Path $outputPath 'assets'
    New-Item -ItemType Directory -Path $targetAssets -Force | Out-Null
    Get-ChildItem -LiteralPath $assetsPath -Force | Copy-Item -Destination $targetAssets -Recurse -Force
}
$metadata = [ordered]@{
    target = '.NET Framework 4.8 / Windows x64'
    webview2Sdk = '1.0.3485.44'
    webview2Runtime = 'Uses installed Microsoft Edge WebView2 Evergreen runtime'
    buildUtc = [DateTime]::UtcNow.ToString('o')
    files = @(Get-ChildItem -LiteralPath $outputPath -File -Recurse | Where-Object { $_.FullName -ne (Join-Path $outputPath 'build-manifest.json') } | Sort-Object FullName | ForEach-Object {
        @{ name=$_.FullName.Substring($outputPath.TrimEnd('\').Length + 1).Replace('\','/'); sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
    })
}
[IO.File]::WriteAllText((Join-Path $outputPath 'build-manifest.json'), ($metadata | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
Write-Output "Built DomisoWebHost: $outputPath"
