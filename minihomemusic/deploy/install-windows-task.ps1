param(
    [string]$BinaryPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'minihomemusic.exe'),
    [string]$ConfigPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'conf\setting.json'),
    [string]$MusicPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'music'),
    [string]$TaskName = 'MiniHomeMusic'
)

$BinaryFull = (Resolve-Path -LiteralPath $BinaryPath).Path
$ConfigFull = [System.IO.Path]::GetFullPath($ConfigPath)
$MusicFull = [System.IO.Path]::GetFullPath($MusicPath)

$Action = New-ScheduledTaskAction `
    -Execute $BinaryFull `
    -Argument "-config `"$ConfigFull`" -music `"$MusicFull`"" `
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
