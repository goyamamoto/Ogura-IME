<#
.SYNOPSIS
The part of first-start.ps1 that runs in the signed-in user's session (run-in-session.ps1 starts it): what a user does
right after the install or after signing in.

.DESCRIPTION
Notepad is opened and brought to the front with Microsoft IME as the input method. Then Ogura is chosen for the session
(ActivateProfile with TF_IPPMF_FORSESSION, as Windows key + Space does), which activates it at once in every app that
has a window (Notepad, Explorer, a terminal, ...), and right after the edit app (tests\edit-app) is started, which makes
Ogura its own input method: several apps find no server at the same moment.

Then, as a user who wants kana: the IME On key and "ka" in Notepad, every 1.2 s, until "ka" comes out as kana (letters
are deleted and it is tried again); then one sentence in Notepad and one in the edit app, neither reopened. The status
file gets "choose Ogura" (the moment), "kana after <s> s", "notepad sentence: equal|differs" and "app sentence: ...".

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$Status,
    [Parameter(Mandatory = $true)][string]$App,
    [int]$KanaSeconds = 60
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
    public static string Text(IntPtr hwnd) { var text = new StringBuilder(8192); SendMessageW(hwnd, 0x000D, (IntPtr)8192, text); return text.ToString(); }
    public static void Empty(IntPtr hwnd) { SendMessageW(hwnd, 0x000C, IntPtr.Zero, ""); }
}
'@
function Type-Keys([string]$keys, $hkl) {
    foreach ($c in $keys.ToCharArray()) {
        $shift = $false
        $vk = [Keys]::KeyFor($c, $hkl, [ref]$shift)
        [Keys]::Press($vk, $hkl, $shift, $false)
        Start-Sleep -Milliseconds 100
    }
}
function Empty-Notepad($hkl) {
    [Keys]::Press([Keys]::VK_A, $hkl, $false, $true)
    [Keys]::Press([Keys]::VK_DELETE, $hkl, $false, $false)
    Start-Sleep -Milliseconds 300
}

$sentence = 'kyouhagithubnipushsita.'
# "kyou ha GitHub ni push shita." as Ogura writes it, kept out of this ASCII file
$expected = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('5LuK5pel44GvR2l0SHVi44GrcHVzaOOBl+OBn+OAgg=='))
$ka = [string][char]0x304B
$microsoftIme = @([Guid]'03B5835F-F03C-411B-9CE2-AA23E1171E36', [Guid]'A76C93D9-5523-4E90-AAFA-4DB112F9AC76')
$appProcess = $null
$notepad = $null
try {
    $hkl = [Keys]::Japanese()
    $before = @(Get-Process Notepad -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    Start-Process notepad.exe
    $notepad = $null
    for ($i = 0; $i -lt 100 -and -not $notepad; $i++) {
        Start-Sleep -Milliseconds 200
        $notepad = Get-Process Notepad -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    }
    if (-not $notepad) { throw 'Notepad did not open a window' }
    $hwnd = $notepad.MainWindowHandle
    Say ("notepad pid {0}" -f $notepad.Id)
    Start-Sleep -Milliseconds 1500
    if (-not (Bring-Front $hwnd)) { throw 'Notepad could not be brought to the front' }
    $document = $null
    for ($i = 0; $i -lt 50 -and -not $document; $i++) { $document = Find-Document $hwnd; if (-not $document) { Start-Sleep -Milliseconds 200 } }
    if (-not $document) { throw 'no document in Notepad' }
    if ((Read-Text $document) -ne '') { Empty-Notepad $hkl }

    # Microsoft IME first, so that choosing Ogura activates it anew in every app, also in a round after another
    $hr = [InputMethod]::Activate(0x0411, $microsoftIme[0], $microsoftIme[1])
    Start-Sleep -Milliseconds 1500
    Say ("Microsoft IME first: 0x{0:X8}" -f $hr)
    Say 'choose Ogura'
    $hr = [InputMethod]::Activate(0x0411, $OguraClass, $OguraProfile)
    Say ("ActivateProfile returned 0x{0:X8}" -f $hr)
    $appProcess = Start-Process -FilePath $App -PassThru
    Say ("edit app pid {0} started" -f $appProcess.Id)
    # Its window first: one that appears later takes the front, and the keys meant for Notepad would go to it
    for ($i = 0; $i -lt 100 -and $appProcess.MainWindowHandle -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 100; $appProcess.Refresh() }
    if (-not (Bring-Front $hwnd)) { Say 'Notepad not in front after choosing' }

    $start = Get-Date
    $kana = $false
    for ($try = 1; ((Get-Date) - $start).TotalSeconds -lt $KanaSeconds; $try++) {
        if ([Windows]::GetForegroundWindow() -ne $hwnd) { Say "try ${try}: Notepad not in front, brought again"; [void](Bring-Front $hwnd) }
        [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false)
        Start-Sleep -Milliseconds 100
        Type-Keys 'ka' $hkl
        Start-Sleep -Milliseconds 600
        $text = Clean (Read-Text $document)
        if ($text.Contains($ka)) { $kana = $true; break }
        Say ("try {0}: no kana" -f $try)
        Empty-Notepad $hkl
        Start-Sleep -Milliseconds 100
    }
    if ($kana) { Say ("kana after {0:N1} s" -f ((Get-Date) - $start).TotalSeconds) } else { Say "no kana in $KanaSeconds s" }
    # Enter commits the "ka"; the sentence on an empty document
    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
    Start-Sleep -Milliseconds 300
    Empty-Notepad $hkl
    Type-Keys $sentence $hkl
    Start-Sleep -Milliseconds 3000
    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
    $got = Clean (Wait-Settled $document)
    Say ("notepad sentence: {0}" -f $(if ($got -ceq $expected) { 'equal' } else { 'differs' }))

    $appHwnd = (Get-Process -Id $appProcess.Id).MainWindowHandle
    if (-not (Bring-Front $appHwnd)) { throw 'the edit app could not be brought to the front' }
    [EditControl]::Empty($appHwnd)
    [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false)
    Start-Sleep -Milliseconds 300
    Type-Keys $sentence $hkl
    Start-Sleep -Milliseconds 3000
    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
    Start-Sleep -Milliseconds 1500
    $got = [EditControl]::Text($appHwnd)
    Say ("app sentence: {0}" -f $(if ($got -ceq $expected) { 'equal' } else { 'differs' }))
    Say 'done'
} catch {
    Say "failed: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))"
} finally {
    if ($appProcess -and -not $appProcess.HasExited) { Stop-Process -Id $appProcess.Id -Force }
    if ($notepad -and -not $notepad.HasExited) { Stop-Process -Id $notepad.Id -Force }
}
