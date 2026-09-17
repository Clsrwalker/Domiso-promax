param([switch]$SelfTest)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -Path (Join-Path $PSScriptRoot 'Watcher.cs')
[System.Windows.Forms.Application]::EnableVisualStyles()

if ($SelfTest) {
    $testRoot = Join-Path ([IO.Path]::GetTempPath()) ('lyrio-midi-archive-' + [guid]::NewGuid().ToString('N'))
    $source = Join-Path $testRoot 'Downloads'
    $target = Join-Path ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\artifacts'))) ('midi-archive-test-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $source,$target | Out-Null
} else {
    $source = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders').'{374DE290-123F-4565-9164-39C4925E467B}')
    $target = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\txt\00_MIDI'))
    $created = $false
    $script:mutex = New-Object Threading.Mutex($true, 'Local\LyrioMidiArchiver', [ref]$created)
    if (-not $created) { [System.Windows.Forms.MessageBox]::Show('MIDI 自动归档已在运行，请从右下角托盘打开。','MIDI 自动归档') | Out-Null; exit }
}
$archive = New-Object LyrioMidiArchive.Watcher($source,$target)
$form = New-Object Windows.Forms.Form
$form.Text = 'MIDI 自动归档'
$form.ClientSize = New-Object Drawing.Size(580,350)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.BackColor = [Drawing.Color]::FromArgb(247,248,250)
$form.Font = New-Object Drawing.Font('Microsoft YaHei UI',10)

function Add-Label($text,$x,$y,$width,$height) {
    $label = New-Object Windows.Forms.Label
    $label.Text=$text; $label.Location=New-Object Drawing.Point($x,$y); $label.Size=New-Object Drawing.Size($width,$height)
    $form.Controls.Add($label)
    return $label
}
$title=Add-Label 'MIDI 自动归档' 26 22 520 35
$title.Font=New-Object Drawing.Font('Microsoft YaHei UI',18,[Drawing.FontStyle]::Bold)
$hint=Add-Label '下载完成后，自动放进你的 MIDI 文件夹。' 28 67 520 30
$hint.ForeColor=[Drawing.Color]::DimGray
$toggle=New-Object Windows.Forms.CheckBox
$toggle.Text='开启自动归档 MIDI'; $toggle.Location=New-Object Drawing.Point(30,110); $toggle.Size=New-Object Drawing.Size(320,36)
$toggle.Font=New-Object Drawing.Font('Microsoft YaHei UI',12)
$form.Controls.Add($toggle)
$status=Add-Label '已关闭 · 不监听下载文件夹' 30 153 520 28
$folder=Add-Label ('归档到：' + $target) 30 191 520 44
$folder.AutoEllipsis=$true
$last=Add-Label '本次已归档 0 个文件' 30 242 520 26
$open=New-Object Windows.Forms.Button
$open.Text='打开 MIDI 文件夹'; $open.Location=New-Object Drawing.Point(30,290); $open.Size=New-Object Drawing.Size(180,36)
$form.Controls.Add($open)
$quit=New-Object Windows.Forms.Button
$quit.Text='退出'; $quit.Location=New-Object Drawing.Point(440,290); $quit.Size=New-Object Drawing.Size(110,36)
$form.Controls.Add($quit)
$tray=New-Object Windows.Forms.NotifyIcon
$tray.Icon=[Drawing.SystemIcons]::Application; $tray.Text='MIDI 自动归档 · 已关闭'
$menu=New-Object Windows.Forms.ContextMenuStrip
$showItem=$menu.Items.Add('打开窗口')
$switchItem=$menu.Items.Add('开启自动归档')
$exitItem=$menu.Items.Add('退出')
$tray.ContextMenuStrip=$menu
$script:exiting=$false
$script:logPath=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'LyrioMidiArchiver\archive.log'
if ($SelfTest) { $script:logPath=Join-Path $testRoot 'archive.log' }
$timer=New-Object Windows.Forms.Timer
$timer.Interval=1000
$timer.Add_Tick({
    foreach ($message in $archive.Tick()) {
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:logPath)) | Out-Null
        if ((Test-Path -LiteralPath $script:logPath) -and (Get-Item -LiteralPath $script:logPath).Length -gt 1048576) { Move-Item -LiteralPath $script:logPath -Destination ($script:logPath+'.previous') -Force }
        [IO.File]::AppendAllText($script:logPath, ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date),$message)+[Environment]::NewLine,[Text.Encoding]::UTF8)
        $last.Text=$message
    }
    if ($archive.Enabled) { $status.Text='已开启 · 本次归档 ' + $archive.Moved + ' 个 · 等待下载完成 ' + $archive.Waiting + ' 个' }
})
$toggle.Add_CheckedChanged({
    try {
        $archive.Enable($toggle.Checked)
        if ($toggle.Checked) { $timer.Start(); $status.Text='已开启 · 等待 MIDI 下载'; $tray.Text='MIDI 自动归档 · 已开启'; $switchItem.Text='关闭自动归档' }
        else { $timer.Stop(); $status.Text='已关闭 · 不监听下载文件夹'; $tray.Text='MIDI 自动归档 · 已关闭'; $switchItem.Text='开启自动归档' }
    } catch { $toggle.Checked=$false; $status.Text='无法开启：'+$_.Exception.Message }
})
$open.Add_Click({ [IO.Directory]::CreateDirectory($target) | Out-Null; Start-Process explorer.exe -ArgumentList ('"'+$target+'"') })
$showWindow={ $form.Show(); $form.WindowState='Normal'; $form.Activate() }
$showItem.Add_Click($showWindow); $tray.Add_DoubleClick($showWindow)
$switchItem.Add_Click({ $toggle.Checked=-not $toggle.Checked })
$exitAction={ $script:exiting=$true; $form.Close() }
$quit.Add_Click($exitAction); $exitItem.Add_Click($exitAction)
$form.Add_FormClosing({ param($sender,$e) if (-not $script:exiting) { $e.Cancel=$true; $form.Hide(); $tray.ShowBalloonTip(2000,'MIDI 自动归档','已收起到托盘。退出请使用窗口或托盘的“退出”。',[Windows.Forms.ToolTipIcon]::Info) } })

try {
    if ($SelfTest) {
        $bytes=[byte[]](77,84,104,100,0,0,0,6,0,0,0,1,0,96,77,84,114,107,0,0,0,4,0,255,47,0)
        [IO.File]::WriteAllBytes((Join-Path $source 'test.mid'),$bytes)
        [IO.File]::WriteAllBytes((Join-Path $target 'test.mid'),$bytes)
        [IO.File]::WriteAllText((Join-Path $source 'keep.txt'),'keep')
        $toggle.Checked=$true
        if (-not $archive.Enabled) { throw 'UI toggle did not enable watcher' }
        $deadline=(Get-Date).AddSeconds(12)
        while ((Get-Date) -lt $deadline -and $archive.Moved -lt 1) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
        if (-not (Test-Path (Join-Path $target 'test (1).mid'))) { throw 'Collision-safe archive failed' }
        if (-not (Test-Path (Join-Path $source 'keep.txt'))) { throw 'Non-MIDI was moved' }
        $lockPath=Join-Path $source 'locked.midi'
        $lock=[IO.File]::Open($lockPath,[IO.FileMode]::Create,[IO.FileAccess]::Write,[IO.FileShare]::None)
        $lock.Write($bytes,0,$bytes.Length); $lock.Flush()
        $deadline=(Get-Date).AddSeconds(5)
        while ((Get-Date) -lt $deadline) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
        if (-not (Test-Path $lockPath)) { throw 'Locked download was moved' }
        $lock.Dispose()
        $deadline=(Get-Date).AddSeconds(8)
        while ((Get-Date) -lt $deadline -and $archive.Moved -lt 2) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
        if (-not (Test-Path (Join-Path $target 'locked.midi'))) { throw 'Completed download was not moved' }
        $temporaryDownload=Join-Path $source 'renamed.mid.crdownload'
        [IO.File]::WriteAllBytes($temporaryDownload,$bytes)
        Move-Item -LiteralPath $temporaryDownload -Destination (Join-Path $source 'renamed.mid')
        $deadline=(Get-Date).AddSeconds(8)
        while ((Get-Date) -lt $deadline -and $archive.Moved -lt 3) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
        if (-not (Test-Path (Join-Path $target 'renamed.mid'))) { throw 'Browser rename completion failed' }
        foreach ($name in @('test.mid','test (1).mid','locked.midi','renamed.mid')) {
            if ([Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $target $name))) -ne [Convert]::ToBase64String($bytes)) { throw 'Moved content changed' }
        }
        $toggle.Checked=$false
        [IO.File]::WriteAllBytes((Join-Path $source 'disabled.mid'),$bytes)
        $archive.Tick() | Out-Null
        if ($archive.Enabled -or -not (Test-Path (Join-Path $source 'disabled.mid'))) { throw 'Off switch failed' }
        $form.Show()
        [Windows.Forms.Application]::DoEvents()
        $bitmap=New-Object Drawing.Bitmap($form.Width,$form.Height)
        $form.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle(0,0,$form.Width,$form.Height)))
        $bitmap.Save((Join-Path $testRoot 'ui.png')); $bitmap.Dispose()
        $form.Hide()
        Write-Output ('PASS: UI toggle, startup scan, duplicate preservation, non-MIDI exclusion, locked-download delay, cross-volume move, browser rename, byte integrity, disabled state. Artifacts: '+$testRoot)
    } else { $tray.Visible=$true; [Windows.Forms.Application]::Run($form) }
} finally { $timer.Stop(); $timer.Dispose(); $archive.Dispose(); $tray.Visible=$false; $tray.Dispose(); $form.Dispose(); if ($script:mutex) { $script:mutex.Dispose() } }
