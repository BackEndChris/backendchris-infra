# Copies the pull scripts to %USERPROFILE%\bc-backups\bin and registers the scheduled task
# "backendchris backup pull": daily and at logon, and as soon as possible after a missed start.
# It runs as you, without elevation, only while you are logged on.
#
#   install-task.ps1 -ServerAddress <address> -KeyFile <private key of backup-pull> [-Preview]
#   install-task.ps1 -Remove
param(
    [string]$ServerAddress,
    [string]$KeyFile,
    [string]$Root = (Join-Path $env:USERPROFILE 'bc-backups'),
    [string]$At = '10:00',
    [switch]$Preview,
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
$name = 'backendchris backup pull'
if ($Remove) {
    Unregister-ScheduledTask -TaskName $name -Confirm:$false
    "Removed the task. Backup copies in $Root are untouched."
    return
}
if (-not $ServerAddress -or -not $KeyFile) { throw 'give -ServerAddress and -KeyFile' }
if (-not (Test-Path -LiteralPath $KeyFile)) { throw "no such key file: $KeyFile" }

$bin = Join-Path $Root 'bin'
$runner = Join-Path $bin 'run-pull.ps1'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" -Root `"$Root`""
$triggers = @(
    (New-ScheduledTaskTrigger -Daily -At $At),
    (New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME")
)
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 20)
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

if ($Preview) {
    "Task '$name': daily at $At and at logon, runs when missed, not elevated."
    "Command: powershell.exe $($action.Arguments)"
    "Nothing was copied or registered."
    return
}
New-Item -ItemType Directory -Force -Path $bin | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'pull.sh'), $PSCommandPath.Replace('install-task.ps1', 'run-pull.ps1'), (Join-Path $PSScriptRoot '..\lib.sh') -Destination $bin -Force
$conf = @("HOST=$ServerAddress", "KEY=$($KeyFile -replace '\\', '/')", "DEST=$((Join-Path $Root 'archives') -replace '\\', '/')")
[System.IO.File]::WriteAllText((Join-Path $Root 'pull.conf'), (($conf -join "`n") + "`n"))
Register-ScheduledTask -TaskName $name -Action $action -Trigger $triggers -Settings $settings -Principal $principal -Force | Out-Null
"Registered '$name'. Run it now with: Start-ScheduledTask -TaskName '$name'"
