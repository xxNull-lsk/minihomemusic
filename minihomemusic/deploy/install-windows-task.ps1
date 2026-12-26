param(
    [string]$BinaryPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'minihomemusic.exe'),
    [string]$ConfigPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'conf\setting.json'),
    [string]$MusicPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'music'),
    [string]$TaskName = 'MiniHomeMusic'
)

$BinaryFull = (Resolve-Path -LiteralPath $BinaryPath).Path
$ConfigFull = [System.IO.Path]::GetFullPath($ConfigPath)
$MusicFull = [System.IO.Path]::GetFullPath($MusicPath)

$ConfigDir = Split-Path -Parent $ConfigFull
if (-not (Test-Path -LiteralPath $ConfigDir)) {
    New-Item -ItemType Directory -Path $ConfigDir -Force | Out-Null
}
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
if (-not (Test-Path -LiteralPath $ConfigFull)) {
    $ConfigJson = @{ music_path = $MusicFull } | ConvertTo-Json
    [System.IO.File]::WriteAllText($ConfigFull, $ConfigJson + [Environment]::NewLine, $Utf8NoBom)
} elseif ($PSBoundParameters.ContainsKey('MusicPath')) {
    $ConfigObject = Get-Content -LiteralPath $ConfigFull -Raw | ConvertFrom-Json
    $ConfigObject | Add-Member -NotePropertyName music_path -NotePropertyValue $MusicFull -Force
    $ConfigJson = $ConfigObject | ConvertTo-Json -Depth 100
    [System.IO.File]::WriteAllText($ConfigFull, $ConfigJson + [Environment]::NewLine, $Utf8NoBom)
}

$Action = New-ScheduledTaskAction `
    -Execute $BinaryFull `
    -Argument "-config `"$ConfigFull`"" `
    -WorkingDirectory (Split-Path -Parent $BinaryFull)
$Trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1)

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger $Trigger `
    -Settings $Settings `
    -Description 'MiniHomeMusic（小家音乐台）' `
    -Force | Out-Null

Write-Host "已创建登录时自动启动的计划任务：$TaskName"
Write-Host "立即启动：Start-ScheduledTask -TaskName `"$TaskName`""
Write-Host "查看状态：Get-ScheduledTask -TaskName `"$TaskName`" | Get-ScheduledTaskInfo"
