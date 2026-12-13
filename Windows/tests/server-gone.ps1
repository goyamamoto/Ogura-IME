<#
.SYNOPSIS
An app left open recovers by itself when the server ends: type, end the server, type again, and Japanese comes back
without Ogura being activated again.

.DESCRIPTION
Criterion: after the server is ended, the text service of the open app starts a new one at the first key that finds
no pipe (connection.rs, ensure), and a reading typed after it is converted. Passes when
  1. before: 'kisya' + Enter in the app gives Japanese (not the letters)
  2. the server is ended (Stop-Process); within 10 s a new ogura-server.exe process exists, started by a key (one key
     typed, then up to 10 s waited)
  3. after: 'kisya' + Enter, typed at most 15 s after the server was ended, gives Japanese again
  4. at most one new server process was started for all the keys typed
Fails otherwise; the time from the end of the server to the first Japanese is printed.

Runs in the signed-in user's session (run-in-session.ps1), with Ogura installed and the x64 or ARM64 edit-control app
(tests\edit-app) given as -App. The keys and the app are those of type-in-edit.ps1.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$App,
    [Parameter(Mandatory = $true)][string]$Status,
    [int]$KeyDelayMs = 100
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Status, '', $utf8)
function Say([string]$line) {
    [System.IO.File]::AppendAllText($Status, ("{0} {1}`r`n" -f (Get-Date -Format 'HH:mm:ss.fff'), ($line -replace "`r?`n", ' ')), $utf8)
}

. (Join-Path $PSScriptRoot 'notepad.ps1')
. (Join-Path $PSScriptRoot 'candidate-window.ps1')
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class AppText {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, StringBuilder lparam);
    /// The app's window is the edit control itself (tests\edit-app)
    public static string Of(IntPtr hwnd) { var text = new StringBuilder(8192); SendMessageW(hwnd, 0x000D, (IntPtr)8192, text); return text.ToString(); }
}
'@

# The text the app got for kisya + Enter, and whether it is Japanese (no Latin letter in it)
function Type-Reading($hwnd, $hkl) {
    $before = [AppText]::Of($hwnd)
    Type-Keys 'kisya' $hkl
    Start-Sleep -Milliseconds 1500
    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
    Start-Sleep -Milliseconds 1500
    $after = [AppText]::Of($hwnd)
    $added = $after.Substring([Math]::Min($before.Length, $after.Length))
    [pscustomobject]@{ Added = $added; Japanese = ($added.Length -gt 0 -and $added -notmatch '[A-Za-z]') }
}

function Servers { @(Get-Process ogura-server -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }) }

$process = $null
$passed = $false
try {
    $hkl = [Keys]::Japanese()
    $process = Start-Process -FilePath $App -ArgumentList "`"$Status.app.txt`"" -PassThru
    $hwnd = [IntPtr]::Zero
    for ($i = 0; $i -lt 100 -and $hwnd -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 200; $process.Refresh(); $hwnd = $process.MainWindowHandle }
    if ($hwnd -eq [IntPtr]::Zero) { throw 'the app opened no window' }
    Start-Sleep -Milliseconds 500
    if (-not (Bring-Front $hwnd)) { throw 'the app could not be brought to the front' }
    Start-Sleep -Milliseconds 1000
    if ((Wait-Server 60) -gt 0.5) { Start-Sleep -Milliseconds 3500 }
    [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false)
    Start-Sleep -Milliseconds 300

    $first = Type-Reading $hwnd $hkl
    Say ("1. before: added '{0}', Japanese {1}" -f $first.Added, $first.Japanese)

    $old = Servers
    Stop-Process -Id $old -Force
    $ended = Get-Date
    Say ("2. ended the server(s) {0}" -f ($old -join ','))
    Start-Sleep -Milliseconds 500
    # One key: it finds no pipe and starts a server (the key itself goes to the app)
    Type-Keys 'k' $hkl
    $new = @()
    while (((Get-Date) - $ended).TotalSeconds -lt 10 -and $new.Count -eq 0) {
        Start-Sleep -Milliseconds 200
        $new = @(Servers | Where-Object { $old -notcontains $_ })
    }
    Say ("   new server(s) after {0:N1} s: {1}" -f ((Get-Date) - $ended).TotalSeconds, ($new -join ','))
    # The letter the key left in the app is taken away
    [Keys]::Press(0x08, $hkl, $false, $false)
    Wait-Server 10 | Out-Null
    Start-Sleep -Milliseconds 500

    $second = Type-Reading $hwnd $hkl
    $since = ((Get-Date) - $ended).TotalSeconds
    $count = @(Servers | Where-Object { $old -notcontains $_ }).Count
    Say ("3. after: added '{0}', Japanese {1}, {2:N1} s after the server was ended; new servers {3}" -f $second.Added, $second.Japanese, $since, $count)
    $passed = $first.Japanese -and $new.Count -ge 1 -and $second.Japanese -and $since -le 15 -and $count -le 1
    Say ($(if ($passed) { 'PASS' } else { 'FAIL' }))
    Say 'done'
} catch {
    Say ("failed: {0} (line {1})" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber)
} finally {
    if ($process -and -not $process.HasExited) { $process.Kill() }
}
