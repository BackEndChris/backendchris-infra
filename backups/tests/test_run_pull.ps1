# Tests run-pull.ps1 and install-task.ps1 -Preview. Registers no task and shows no notification.
# Windows PowerShell or pwsh; on Linux pass -Bash /usr/bin/bash.
param([string]$Bash = (Join-Path $env:ProgramFiles 'Git\bin\bash.exe'))
$ErrorActionPreference = 'Stop'
$pc = Join-Path (Join-Path $PSScriptRoot '..') 'pc'
$root = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-run-pull-" + [guid]::NewGuid().ToString('N'))
$bin = Join-Path $root 'bin'
New-Item -ItemType Directory -Force -Path $bin | Out-Null
$script:n = 0; $script:failed = 0
function Test-That([string]$What, [bool]$Ok) {
    $script:n++
    if ($Ok) { "ok    $What" } else { $script:failed++; "FAIL  $What" }
}
function Invoke-Runner([string]$PullScript) {
    [System.IO.File]::WriteAllText((Join-Path $bin 'pull.sh'), $PullScript.Replace("`r", ''))
    $shell = (Get-Process -Id $PID).Path
    & $shell -NoProfile -File (Join-Path $pc 'run-pull.ps1') -Root $root -Bash $Bash -NoNotify | Out-Null
    return $LASTEXITCODE
}
$alert = Join-Path $root 'ALERT.txt'
$log = Join-Path $root 'pull.log'
try {
    $code = Invoke-Runner "echo 'stored bc-backup-x'; echo OK; exit 0`n"
    Test-That 'success: exit 0, no alert' ($code -eq 0 -and -not (Test-Path $alert))
    Test-That 'success: logged' ([bool](Select-String -Path $log -Pattern 'stored bc-backup-x' -Quiet))
    $code = Invoke-Runner "echo 'FAIL  x: transfer failed' >&2; exit 1`n"
    Test-That 'failure: exit 1' ($code -eq 1)
    Test-That 'failure: alert names the problem' ((Test-Path $alert) -and [bool](Select-String -Path $alert -Pattern 'transfer failed' -Quiet))
    $code = Invoke-Runner "echo 'ALARM  no backup copy from the last 26 hours'; exit 2`n"
    Test-That 'stale: exit 2 with alert' ($code -eq 2 -and [bool](Select-String -Path $alert -Pattern 'no backup copy' -Quiet))
    $code = Invoke-Runner "echo OK; exit 0`n"
    Test-That 'recovery: the alert is cleared' ($code -eq 0 -and -not (Test-Path $alert))

    if (Get-Command New-ScheduledTaskAction -ErrorAction SilentlyContinue) {
        $key = Join-Path $root 'key'; Set-Content -Path $key -Value 'x'
        $preview = & (Join-Path $pc 'install-task.ps1') -ServerAddress 192.0.2.1 -KeyFile $key -Root (Join-Path $root 'inst') -Preview
        Test-That 'task preview describes daily, logon and missed runs' (($preview -join ' ') -match 'daily at 10:00 and at logon, runs when missed, not elevated')
        Test-That 'task preview changes nothing' (-not (Test-Path (Join-Path $root 'inst')))
    }
    else { 'skip  install-task preview (no ScheduledTasks module here)' }
}
finally { Remove-Item -LiteralPath $root -Recurse -Force }
"$($script:n) checks, $($script:failed) failed"
exit $script:failed
