<#
.SYNOPSIS
The \ key of an English keyboard (101/102 keys) in Notepad: the full-width yen sign with hiragana and the backslash in
Latin letters, as Microsoft IME types it; Shift+\ the vertical bar.

.DESCRIPTION
Needs the English keyboard as Windows' hardware keyboard layout for Japanese, as alt-grave.ps1 does (docs/development.md),
and runs in the signed-in user's session (run-in-session.ps1) with Ogura installed. Keys are sent by scan code
(SendInput, KEYEVENTF_SCANCODE): scan 0x2B is \ (VK_OEM_5), scan 0x29 with Alt switches hiragana and Latin letters.

Checks, each a line PASS or FAIL in the status file, with the text added as code points:
  1. hiragana, nothing typed: \ then Enter gives U+FFE5
  2. hiragana, nothing typed: Shift+\ then Enter gives U+FF5C
  3. hiragana after ka: \ then Enter gives U+304B U+FFE5
  4. Latin letters (Alt+`): \ gives U+005C
  5. Latin letters: Shift+\ gives U+007C
Ends with "<n> of <m> checks passed" and "done".

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$Status,
    [int]$KeyDelayMs = 100,
    [int]$SettleMs = 800
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Status, '', $utf8)
function Say([string]$line) {
    [System.IO.File]::AppendAllText($Status, ("{0} {1}`r`n" -f (Get-Date -Format 'HH:mm:ss.fff'), ($line -replace "`r?`n", ' ')), $utf8)
}

. (Join-Path $PSScriptRoot 'notepad.ps1')
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class BackslashKeys {
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct INPUT { [FieldOffset(0)] public uint type; [FieldOffset(8)] public ushort wVk; [FieldOffset(10)] public ushort wScan; [FieldOffset(12)] public uint dwFlags; [FieldOffset(16)] public uint time; [FieldOffset(24)] public UIntPtr dwExtraInfo; }
    [DllImport("user32.dll")] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] public static extern int GetKeyboardType(int which);
    static void Send(ushort scan, bool up) { var i = new INPUT(); i.type = 1; i.wScan = scan; i.dwFlags = 8u | (up ? 2u : 0u); SendInput(1, new[] { i }, Marshal.SizeOf(typeof(INPUT))); System.Threading.Thread.Sleep(5); }
    /// A key by scan code with Shift (0x2A) and Alt (0x38) held around it as asked
    public static void Press(ushort scan, bool shift, bool alt) {
        if (shift) Send(0x2A, false);
        if (alt) Send(0x38, false);
        Send(scan, false); Send(scan, true);
        if (alt) Send(0x38, true);
        if (shift) Send(0x2A, true);
    }
}
'@

function J([int[]]$codes) { -join ($codes | ForEach-Object { [char]$_ }) }
function CodePoints([string]$s) { if ($s -eq '') { return '(nothing)' }; ($s.ToCharArray() | ForEach-Object { 'U+{0:X4}' -f [int]$_ }) -join ' ' }
$script:passed = 0; $script:checks = 0
function Check([string]$name, [string]$added, [string]$expected) {
    $script:checks++
    if ($added -ceq $expected) { $script:passed++; Say ("PASS {0}: {1}" -f $name, (CodePoints $added)) }
    else { Say ("FAIL {0}: {1}, expected {2}" -f $name, (CodePoints $added), (CodePoints $expected)) }
}
function Type-Ka($hkl) { foreach ($c in 'ka'.ToCharArray()) { $s = $false; [Keys]::Press([Keys]::KeyFor($c, $hkl, [ref]$s), $hkl, $s, $false); Start-Sleep -Milliseconds $KeyDelayMs } }
function Enter($hkl) { [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false); Start-Sleep -Milliseconds 600 }
function Backslash([bool]$shift) { [BackslashKeys]::Press(0x2B, $shift, $false); Start-Sleep -Milliseconds 400 }
# What the document gained since $before, without the line ends Enter adds
function Added($document, [string]$before) { $now = Clean (Wait-Settled $document); $now.Substring([Math]::Min($before.Length, $now.Length)).Trim("`r", "`n") }

$notepad = $null
try {
    $hkl = [Keys]::Japanese()
    Say ("keyboard: type {0}, subtype {1} (the English keyboard is subtype 0)" -f [BackslashKeys]::GetKeyboardType(0), [BackslashKeys]::GetKeyboardType(1))
    $opened = Open-Notepad $hkl
    $notepad = $opened.Process; $document = $opened.Document

    $before = Clean (Read-Text $document); Backslash $false; Enter $hkl
    Check '1 hiragana \' (Added $document $before) (J @(0xFFE5))
    $before = Clean (Read-Text $document); Backslash $true; Enter $hkl
    Check '2 hiragana Shift+\' (Added $document $before) (J @(0xFF5C))
    $before = Clean (Read-Text $document); Type-Ka $hkl; Start-Sleep -Milliseconds 300; Backslash $false; Enter $hkl
    Check '3 hiragana ka then \' (Added $document $before) (J @(0x304B, 0xFFE5))

    # Latin letters
    [BackslashKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400
    $before = Clean (Read-Text $document); Backslash $false
    Check '4 Latin \' (Added $document $before) (J @(0x5C))
    $before = Clean (Read-Text $document); Backslash $true
    Check '5 Latin Shift+\' (Added $document $before) (J @(0x7C))
    [BackslashKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400

    Say ("{0} of {1} checks passed" -f $script:passed, $script:checks)
    Say 'done'
} catch {
    Say ("failed: {0}" -f $_.Exception.Message)
} finally {
    if ($notepad -and -not $notepad.HasExited) { $notepad.Kill() }
}
