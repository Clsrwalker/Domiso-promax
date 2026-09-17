$mapRunning = $false
try {
    $mapExisting = Invoke-RestMethod -Uri 'http://127.0.0.1:8766/api/state' -TimeoutSec 2
    $mapRunning = $mapExisting.service -eq 'domiso-map'
} catch { }
if (-not $mapRunning) {
    $mapPython = (Get-Command python -ErrorAction Stop).Source
    $mapScript = Join-Path $PSScriptRoot 'server.py'
    $mapPythonArgs = '"' + $mapScript + '" --port 8766'
    Start-Process -FilePath $mapPython -ArgumentList $mapPythonArgs -WorkingDirectory $PSScriptRoot -WindowStyle Hidden
    for ($mapAttempt=0; $mapAttempt -lt 20; $mapAttempt++) {
        try {
            $mapExisting = Invoke-RestMethod -Uri 'http://127.0.0.1:8766/api/state' -TimeoutSec 1
            if ($mapExisting.service -eq 'domiso-map') { $mapRunning=$true; break }
        } catch { }
        Start-Sleep -Milliseconds 200
    }
}
if ($mapRunning) { Start-Process 'http://127.0.0.1:8766' }
else { Write-Error '地图未能启动，请检查 Python 和本机 8766 端口。' }
