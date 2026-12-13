<#
.SYNOPSIS
Runs a PowerShell script in the signed-in user's interactive session, from a session that is not interactive (SSH), and
waits for it.

.DESCRIPTION
SendInput and the windows the user sees belong to the interactive session; an SSH session has neither. A scheduled task
that runs "only when the user is logged on" (schtasks /it) runs there, as the same user, at the medium integrity level
(/rl LIMITED), as apps the user starts do. This makes such a task for one run, starts it, waits until the script's
status file ends with "done" or "failed", and deletes the task.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-in-session.ps1 -Script tests\type-in-notepad.ps1 `
    -Status C:\ogura\typed\status.txt -Arguments '-Rows C:\ogura\rows.tsv -Out C:\ogura\typed\out.jsonl -Status C:\ogura\typed\status.txt'
#>
param(
    [Parameter(Mandatory = $true)][string]$Script,
    # The script's own arguments, as one string
    [string]$Arguments = '',
    # The status file the script writes; its last line "done" or "failed..." ends the wait
    [Parameter(Mandatory = $true)][string]$Status,
    [int]$TimeoutSeconds = 1800,
    [string]$TaskName = 'OguraTestInSession',
    # LIMITED: the medium level, as apps the user starts. HIGHEST: elevated, as an app run as administrator (the user is
    # an administrator), in the same session, without a UAC prompt
    [ValidateSet('LIMITED', 'HIGHEST')][string]$RunLevel = 'LIMITED'
)

$ErrorActionPreference = 'Stop'
$Script = (Resolve-Path -LiteralPath $Script).Path
$launcher = Join-Path ([System.IO.Path]::GetDirectoryName($Status)) "$TaskName.cmd"
# The task's command line is short (schtasks takes 261 characters): the call is in a .cmd file beside the status file
$line = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Script`" $Arguments"
[System.IO.File]::WriteAllText($launcher, "@echo off`r`n$line`r`n", (New-Object System.Text.ASCIIEncoding))
if (Test-Path -LiteralPath $Status) { Remove-Item -LiteralPath $Status -Force }

# A start time is required with /sc once; the task is started by /run, not by the time
& schtasks.exe /create /tn $TaskName /tr "`"$launcher`"" /sc once /st 23:59 /it /rl $RunLevel /f | Out-Null
if ($LASTEXITCODE -ne 0) { throw "schtasks /create failed: exit $LASTEXITCODE" }
try {
    & schtasks.exe /run /tn $TaskName | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "schtasks /run failed: exit $LASTEXITCODE" }
    $start = Get-Date
    $last = ''
    while ($true) {
        Start-Sleep -Seconds 1
        if (Test-Path -LiteralPath $Status) {
            $lines = @(Get-Content -LiteralPath $Status -Encoding UTF8)
            if ($lines.Count -gt 0) { $last = $lines[-1] }
            if ($last -match ' (done|failed)') { break }
        }
        if (((Get-Date) - $start).TotalSeconds -gt $TimeoutSeconds) { throw "no end after $TimeoutSeconds s; last status: $last" }
    }
    Get-Content -LiteralPath $Status -Encoding UTF8
    if ($last -match ' failed') { exit 1 }
} finally {
    & schtasks.exe /delete /tn $TaskName /f | Out-Null
}
