# An app opened from this script's level (run-in-session.ps1 -RunLevel LIMITED gives a medium app, HIGHEST an elevated
# one, as an app run as administrator), Ogura made the input method, hiragana on, keys typed, Enter, and the text read
# back with UI Automation, for elevated-start.ps1. -App notepad or terminal (Windows Terminal with PowerShell). -Keep
# leaves the app open (its pid is in the status). -EndServer: once the app has typed, the server is ended, a key pressed
# (the text service starts a server at it), and after a pause the keys typed again (the start at a key, from the app).
# ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page
param([Parameter(Mandatory = $true)][ValidateSet('notepad', 'terminal', 'edit', 'settings', 'explorer')][string]$App, [Parameter(Mandatory = $true)][string]$Status,
    [string]$Keys = 'aiueo', [switch]$Keep, [switch]$EndServer,
    # The edit-control app (tests\edit-app) for -App edit: the x64 one tests the x64 text service on an ARM64 machine
    [string]$Path = '')
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Status, '', $utf8)
function Say([string]$line) { [System.IO.File]::AppendAllText($Status, ("{0} {1}`r`n" -f (Get-Date -Format 'HH:mm:ss.fff'), ($line -replace "`r?`n", ' ')), $utf8) }
$SettleMs = 1000
. "$PSScriptRoot\notepad.ps1"
. "$PSScriptRoot\process-level.ps1"
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
function Type-Keys { foreach ($c in $Keys.ToCharArray()) { $s = $false; [Keys]::Press([Keys]::KeyFor($c, $hkl, [ref]$s), $hkl, $s, $false); Start-Sleep -Milliseconds 150 } }
function Focused-Text {
    try {
        $e = [System.Windows.Automation.AutomationElement]::FocusedElement
        $value = $null
        try { $value = $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } catch { }
        if ($null -eq $value) { try { $value = $e.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern).DocumentRange.GetText(-1) } catch { } }
        ($value -replace '\s+', ' ').Trim()
    } catch { "no focused element: $($_.Exception.Message)" }
}
$opened = $null; $appProcess = $null
try {
    Say ("driver: powershell {0}: {1}" -f $PID, [ProcessLevel]::Level($PID))
    $hkl = [Keys]::Japanese()
    if ($App -eq 'explorer') {
        # The shell started again (elevated-start.ps1 ends it for the fallback check)
        Start-Process explorer.exe
        Start-Sleep -Seconds 5
        Say ("explorer: " + ((Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { "{0}: {1}" -f $_.Id, [ProcessLevel]::Level($_.Id) }) -join '; '))
        Say 'done'
        return
    }
    if ($App -eq 'settings') {
        # hello and an empty settings request, as the settings program sends them (nothing is changed)
        $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', "ogura-engine-$Sid", [System.IO.Pipes.PipeDirection]::InOut)
        $pipe.Connect(3000)
        $answers = @()
        foreach ($json in @('{"id":1,"kind":"hello","version":1}', '{"id":2,"kind":"settings","settings":{}}')) {
            $body = [System.Text.Encoding]::UTF8.GetBytes($json)
            $pipe.Write([BitConverter]::GetBytes([int]$body.Length), 0, 4); $pipe.Write($body, 0, $body.Length); $pipe.Flush()
            $head = New-Object byte[] 4; $got = 0
            while ($got -lt 4) { $n = $pipe.Read($head, $got, 4 - $got); if ($n -le 0) { throw 'the server closed the pipe' }; $got += $n }
            $length = [BitConverter]::ToInt32($head, 0); $answer = New-Object byte[] $length; $got = 0
            while ($got -lt $length) { $n = $pipe.Read($answer, $got, $length - $got); if ($n -le 0) { throw 'the server closed the pipe' }; $got += $n }
            $answers += [System.Text.Encoding]::UTF8.GetString($answer)
        }
        $pipe.Dispose()
        Say ("settings answers: " + ($answers -join ' | '))
        Say 'done'
        return
    }
    if ($App -eq 'edit') {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class EditText {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, StringBuilder lparam);
    public static string Get(IntPtr hwnd) { var t = new StringBuilder(8192); SendMessageW(hwnd, 0x000D, (IntPtr)8192, t); return t.ToString(); }
}
'@
        $appProcess = Start-Process -FilePath $Path -ArgumentList "`"$Status.app.txt`"" -PassThru
        $hwnd = [IntPtr]::Zero
        for ($i = 0; $i -lt 100 -and $hwnd -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 200; $appProcess.Refresh(); $hwnd = $appProcess.MainWindowHandle }
        if ($hwnd -eq [IntPtr]::Zero) { throw 'the edit app opened no window' }
        Say ("app: edit {0}: {1}" -f $appProcess.Id, [ProcessLevel]::Level($appProcess.Id))
        Bring-Front $hwnd | Out-Null
        $hr = [InputMethod]::Activate(0x0411, $OguraClass, $OguraProfile)
        Say ("ActivateProfile: 0x{0:X8}; active now: {1}" -f $hr, [InputMethod]::Active())
        Bring-Front $hwnd | Out-Null
        Start-Sleep -Milliseconds 1000
        if ((Wait-Server 60) -gt 0.5) { Start-Sleep -Milliseconds 3500 }
        $loaded = @((Get-Process -Id $appProcess.Id).Modules | Where-Object { $_.ModuleName -eq 'ogura_tsf.dll' } | ForEach-Object { $_.FileName })
        Say ("text service in the app: " + $(if ($loaded) { $loaded -join ', ' } else { 'none' }))
        [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false); Start-Sleep -Milliseconds 300
        Type-Keys
        Start-Sleep -Milliseconds 800
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        Start-Sleep -Seconds 2
        Say ("typed: '{0}'" -f ([EditText]::Get($hwnd)))
    } elseif ($App -eq 'notepad') {
        $opened = Open-Notepad $hkl
        $appProcess = $opened.Process
        Say ("app: Notepad {0}: {1}" -f $appProcess.Id, [ProcessLevel]::Level($appProcess.Id))
        Type-Keys
        Start-Sleep -Milliseconds 800
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        $text = Clean (Wait-Settled $opened.Document)
        Say ("typed: '{0}'" -f $text)
    } else {
        $before = @(Get-Process WindowsTerminal -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
        Start-Process wt.exe -ArgumentList '-w', 'new', 'powershell.exe', '-NoProfile', '-NoExit'
        Start-Sleep -Seconds 5
        $front = [Windows]::GetForegroundWindow()
        $appProcess = Get-Process WindowsTerminal -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id } | Select-Object -First 1
        if (-not $appProcess) { $appProcess = Get-Process WindowsTerminal | Where-Object { $_.MainWindowHandle -eq $front } | Select-Object -First 1; Say 'no new WindowsTerminal process: the window opened in one already running' }
        Say ("app: WindowsTerminal {0}: {1}; new process {2}" -f $appProcess.Id, [ProcessLevel]::Level($appProcess.Id), ($before -notcontains $appProcess.Id))
        $hr = [InputMethod]::Activate(0x0411, $OguraClass, $OguraProfile)
        Say ("ActivateProfile: 0x{0:X8}; active now: {1}" -f $hr, [InputMethod]::Active())
        Bring-Front $front | Out-Null
        Start-Sleep -Milliseconds 1500
        # The server started by the activation, when none ran
        if (-not @([System.IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -like '*ogura-engine-*' })) { Start-Sleep -Seconds 5 }
        Start-Sleep -Milliseconds 3500
        [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false)
        Start-Sleep -Milliseconds 300
        Type-Keys
        Start-Sleep -Milliseconds 800
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        Start-Sleep -Seconds 2
        $text = Focused-Text
        Say ("typed (the terminal's text, its last 60 characters): '{0}'" -f $(if ($text.Length -gt 60) { $text.Substring($text.Length - 60) } else { $text }))
    }
    if ($EndServer) {
        foreach ($s in @(Get-Process ogura-server -ErrorAction SilentlyContinue)) { Say ("ending server {0}: {1}" -f $s.Id, [ProcessLevel]::Level($s.Id)); $s.Kill(); $s.WaitForExit(5000) | Out-Null }
        Start-Sleep -Milliseconds 500
        # The first key finds no server: the text service starts one at it (the key itself is the app's)
        [Keys]::Press([Keys]::VK_SPACE, $hkl, $false, $false)
        Start-Sleep -Seconds 6
        [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false); Start-Sleep -Milliseconds 300
        Type-Keys
        Start-Sleep -Milliseconds 800
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        Start-Sleep -Seconds 2
        $again = if ($App -eq 'notepad') { Clean (Wait-Settled $opened.Document) } else { Focused-Text }
        Say ("typed after the server's end (last 60 characters): '{0}'" -f $(if ($again.Length -gt 60) { $again.Substring($again.Length - 60) } else { $again }))
    }
    $server = @(Get-Process ogura-server -ErrorAction SilentlyContinue)
    Say ("server after: " + (($server | ForEach-Object { "{0}: {1}" -f $_.Id, [ProcessLevel]::Level($_.Id) }) -join '; '))
    if ($Keep) { Say ("kept open: pid {0}" -f $appProcess.Id) }
    Say 'done'
} catch {
    Say ("failed: {0}" -f $_.Exception.Message)
} finally {
    if (-not $Keep -and $appProcess -and -not $appProcess.HasExited) {
        if ($App -eq 'notepad' -or ($before -notcontains $appProcess.Id)) { $appProcess.Kill() }
    }
}
