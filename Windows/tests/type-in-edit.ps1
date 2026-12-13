<#
.SYNOPSIS
Types sentences into a plain edit control (tests\edit-app) with Ogura, as key presses on the keyboard, and reads back
what the control holds: the classic Win32 path, where TSF tests each key (OnTestKeyDown) before it presses it.

.DESCRIPTION
Runs in the signed-in user's session, like type-in-notepad.ps1 (start it with run-in-session.ps1). The app makes Ogura
its own input method when it starts; build it for the machine of the text service installed (an x64 text service: the
x64 app, which runs under emulation on an ARM64 PC):

  cd tests\edit-app
  $env:RUSTFLAGS = '-C target-feature=+crt-static'
  cargo build --release                                   # ARM64 (on an ARM64 machine)
  cargo build --release --target x86_64-pc-windows-msvc   # x64

For each row: the control emptied (WM_SETTEXT), the keys typed with SendInput (KeyDelayMs apart), a pause, Enter, and
the control's text read (WM_GETTEXT) once it stays the same. A key sent to the server twice shows as a doubled letter.

Rows: as type-in-notepad.ps1 (<index> TAB <keys> TAB <expected text>, UTF-8). Writes one JSON line per row to -Out
(index, keys, expected, paused, got, equal) and ends the status file with "<n> of <m> equal", then "done".

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$App,
    [Parameter(Mandatory = $true)][string]$Rows,
    [Parameter(Mandatory = $true)][string]$Out,
    [Parameter(Mandatory = $true)][string]$Status,
    [int]$KeyDelayMs = 100,
    [int]$PauseBeforeEnterMs = 3000,
    [int]$SettleMs = 1000
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Status, '', $utf8)
function Say([string]$line) {
    $line = $line -replace "`r?`n", ' '
    [System.IO.File]::AppendAllText($Status, ("{0} {1}`r`n" -f (Get-Date -Format 'HH:mm:ss.fff'), $line), $utf8)
}

. (Join-Path $PSScriptRoot 'notepad.ps1')
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class EditControl {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, StringBuilder lparam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, string lparam);
    const uint WM_SETTEXT = 0x000C, WM_GETTEXT = 0x000D;
    public static string Text(IntPtr hwnd) { var text = new StringBuilder(8192); SendMessageW(hwnd, WM_GETTEXT, (IntPtr)8192, text); return text.ToString(); }
    public static void Empty(IntPtr hwnd) { SendMessageW(hwnd, WM_SETTEXT, IntPtr.Zero, ""); }
}
'@

$process = $null
try {
    $hkl = [Keys]::Japanese()
    $rowsIn = @([System.IO.File]::ReadAllLines($Rows, $utf8) | Where-Object { $_ -and -not $_.StartsWith('#') })
    Say "$($rowsIn.Count) rows"
    $appStatus = "$Out.app.txt"
    if (Test-Path -LiteralPath $appStatus) { Remove-Item -LiteralPath $appStatus }
    $process = Start-Process -FilePath $App -ArgumentList "`"$appStatus`"" -PassThru
    $hwnd = [IntPtr]::Zero
    for ($i = 0; $i -lt 100 -and $hwnd -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 200; $process.Refresh(); $hwnd = $process.MainWindowHandle }
    if ($hwnd -eq [IntPtr]::Zero) { throw 'the app opened no window' }
    Start-Sleep -Milliseconds 500
    Say ("app pid {0} {1}: {2}" -f $process.Id, $App, ((Get-Content -LiteralPath $appStatus -ErrorAction SilentlyContinue) -join ' '))
    if (-not (Bring-Front $hwnd)) { throw 'the app could not be brought to the front' }
    Start-Sleep -Milliseconds 1000
    if ((Wait-Server 60) -gt 0.5) { Start-Sleep -Milliseconds 3500 }
    $loaded = @((Get-Process -Id $process.Id).Modules | Where-Object { $_.ModuleName -eq 'ogura_tsf.dll' } | ForEach-Object { $_.FileName })
    Say ("text service in the app: " + $(if ($loaded) { $loaded -join ', ' } else { 'none' }))
    [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false)
    Start-Sleep -Milliseconds 300

    $equalCount = 0
    if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out }
    foreach ($line in $rowsIn) {
        $fields = $line.Split("`t")
        if ($fields.Count -lt 3) { throw "a row without three fields: $line" }
        $index = $fields[0]; $keys = $fields[1]; $expected = $fields[2]
        if ([Windows]::GetForegroundWindow() -ne $hwnd -and -not (Bring-Front $hwnd)) { throw "the app is not in front before row $index" }
        [EditControl]::Empty($hwnd)
        foreach ($c in $keys.ToCharArray()) {
            $shift = $false
            $vk = [Keys]::KeyFor($c, $hkl, [ref]$shift)
            [Keys]::Press($vk, $hkl, $shift, $false)
            [Keys]::Pause($KeyDelayMs)
        }
        Start-Sleep -Milliseconds $PauseBeforeEnterMs
        $paused = [EditControl]::Text($hwnd)
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        $got = [EditControl]::Text($hwnd); $since = Get-Date; $start = Get-Date
        while (((Get-Date) - $since).TotalMilliseconds -lt $SettleMs -and ((Get-Date) - $start).TotalSeconds -lt 15) {
            Start-Sleep -Milliseconds 100
            $now = [EditControl]::Text($hwnd)
            if ($now -cne $got) { $got = $now; $since = Get-Date }
        }
        $equal = $got -ceq $expected
        if ($equal) { $equalCount++ }
        $record = [ordered]@{ row = $index; keys = $keys; expected = $expected; paused = $paused; got = $got; equal = $equal }
        [System.IO.File]::AppendAllText($Out, (($record | ConvertTo-Json -Compress) + "`n"), $utf8)
        Say ("row {0}: {1}" -f $index, $(if ($equal) { 'equal' } else { 'differs' }))
    }
    Say "$equalCount of $($rowsIn.Count) equal"
    Say 'done'
} catch {
    Say "failed: $($_.Exception.Message)"
} finally {
    if ($process -and -not $process.HasExited) { Stop-Process -Id $process.Id -Force }
}
