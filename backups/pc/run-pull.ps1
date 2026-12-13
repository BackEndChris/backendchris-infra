# Run by the scheduled task: pull.sh, a log, and a Windows notification when something is wrong.
# -NoNotify and -Bash exist for testing.
param(
    [string]$Root = (Join-Path $env:USERPROFILE 'bc-backups'),
    [string]$Bash = (Join-Path $env:ProgramFiles 'Git\bin\bash.exe'),
    [switch]$NoNotify
)
$ErrorActionPreference = 'Stop'
$log = Join-Path $Root 'pull.log'
$alert = Join-Path $Root 'ALERT.txt'
$code = 1
$output = @()
try {
    $script = (Join-Path $Root 'bin\pull.sh') -replace '\\', '/'
    $conf = (Join-Path $Root 'pull.conf') -replace '\\', '/'
    $ErrorActionPreference = 'Continue'   # stderr from bash is output, not a PowerShell error
    $output = & $Bash $script $conf 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
}
catch { $output = @("FAIL  could not run the pull: $($_.Exception.Message)") }
$ErrorActionPreference = 'Stop'
Add-Content -Path $log -Value $output -Encoding UTF8
# Keep the log small.
$lines = @(Get-Content -Path $log)
if ($lines.Count -gt 2000) { Set-Content -Path $log -Value $lines[-1000..-1] -Encoding UTF8 }

if ($code -eq 0) {
    if (Test-Path $alert) { Remove-Item -LiteralPath $alert }
    exit 0
}
$why = @($output | Where-Object { $_ -match '^(FAIL|ALARM)' }) -join "`n"
if (-not $why) { $why = "the pull ended with code $code" }
Set-Content -Path $alert -Value @((Get-Date -Format s), $why) -Encoding UTF8
if (-not $NoNotify) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $icon = New-Object System.Windows.Forms.NotifyIcon
    $icon.Icon = [System.Drawing.SystemIcons]::Warning
    $icon.Visible = $true
    $text = if ($why.Length -gt 250) { $why.Substring(0, 250) } else { $why }
    $icon.ShowBalloonTip(20000, 'backendchris backup problem', $text, 'Warning')
    Start-Sleep -Seconds 20
    $icon.Dispose()
}
exit $code
