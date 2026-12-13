<#
.SYNOPSIS
Alt+` of an English keyboard (101/102 keys) switches between hiragana and Latin letters, as Microsoft IME does, in
Notepad and in the edit-control app; ` alone, Alt+Shift and Alt+Shift+` do what they did; an Alt+letter menu
shortcut still reaches the app.

.DESCRIPTION
Needs Windows' hardware keyboard layout for Japanese set to the English keyboard (HKLM\SYSTEM\CurrentControlSet\
Services\i8042prt\Parameters: LayerDriver JPN = kbd101.dll, OverrideKeyboardIdentifier = PCAT_101KEY,
OverrideKeyboardType = 7, OverrideKeyboardSubtype = 0) and a restart, as Settings sets it; docs/development.md says how.
Runs in the signed-in user's session (run-in-session.ps1) with Ogura installed. Keys are sent by scan code (SendInput,
KEYEVENTF_SCANCODE), which the layout turns into virtual keys: scan 0x29 is ` alone (VK_OEM_3) and VK_KANJI with Alt.

Checks, each a line PASS or FAIL in the status file:
  1. Notepad: Alt+` then ka gives 'ka' and the taskbar's button says Latin letters; Alt+` again then ka gives the kana
     ka and the button says hiragana (the letters reach the document: no menu took them)
  2. Notepad, while typing: ka (the kana in the composition), Alt+`, ka: the kana committed, then 'ka'
  3. Notepad: ` alone then Enter gives the full-width backquote; Alt+Shift then ka and Alt+Shift+` then ka give the kana
  4. Notepad: Alt+F still opens the File menu (an Alt+letter shortcut is the app's), Escape closes it
  5. The edit-control app: Alt+` then ka gives 'ka'; Alt+` again then ka gives the kana
Ends with "<n> of <m> checks passed" and "done".

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$Status,
    [Parameter(Mandatory = $true)][string]$App,
    [string]$ShotDir = '',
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
. (Join-Path $PSScriptRoot 'candidate-window.ps1')
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ScanKeys {
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct INPUT { [FieldOffset(0)] public uint type; [FieldOffset(8)] public ushort wVk; [FieldOffset(10)] public ushort wScan; [FieldOffset(12)] public uint dwFlags; [FieldOffset(16)] public uint time; [FieldOffset(24)] public UIntPtr dwExtraInfo; }
    [DllImport("user32.dll")] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] public static extern int GetKeyboardType(int which);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, StringBuilder lparam);
    static void Send(ushort scan, bool up) { var i = new INPUT(); i.type = 1; i.wScan = scan; i.dwFlags = 8u | (up ? 2u : 0u); SendInput(1, new[] { i }, Marshal.SizeOf(typeof(INPUT))); System.Threading.Thread.Sleep(5); }
    /// A key by scan code with Shift (0x2A) and Alt (0x38) held around it as asked
    public static void Press(ushort scan, bool shift, bool alt) {
        if (shift) Send(0x2A, false);
        if (alt) Send(0x38, false);
        Send(scan, false); Send(scan, true);
        if (alt) Send(0x38, true);
        if (shift) Send(0x2A, true);
    }
    /// The edit app's text (its window is the edit control)
    public static string Text(IntPtr hwnd) { var t = new StringBuilder(8192); SendMessageW(hwnd, 0x000D, (IntPtr)8192, t); return t.ToString(); }
}
'@

$AE = [System.Windows.Automation.AutomationElement]
$Tree = [System.Windows.Automation.TreeScope]
function J([int[]]$codes) { -join ($codes | ForEach-Object { [char]$_ }) }
$Ka = J @(0x304B)
$Backquote = J @(0xFF40)
$script:passed = 0; $script:checks = 0
function Check([bool]$ok, [string]$text) { $script:checks++; if ($ok) { $script:passed++; Say "PASS $text" } else { Say "FAIL $text" } }
function Type-Ka($hkl) { foreach ($c in 'ka'.ToCharArray()) { $s = $false; [Keys]::Press([Keys]::KeyFor($c, $hkl, [ref]$s), $hkl, $s, $false); Start-Sleep -Milliseconds $KeyDelayMs } }
function Enter($hkl) { [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false); Start-Sleep -Milliseconds 600 }
# The taskbar's mode button: its name ends with Ogura's tooltip (Ogura: and the mode)
function Mode-Button {
    $tray = $AE::RootElement.FindFirst($Tree::Children, (New-Object System.Windows.Automation.PropertyCondition($AE::ClassNameProperty, 'Shell_TrayWnd')))
    foreach ($e in $tray.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) { if ($e.Current.Name -clike '*Ogura:*') { return $e.Current.Name } }
    ''
}
$Hiragana = J @(0x3072, 0x3089, 0x304C, 0x306A)   # the button's word for hiragana
function Added($document, [string]$before) { $now = Clean (Wait-Settled $document); $now.Substring([Math]::Min($before.Length, $now.Length)).Trim("`r", "`n") }

$notepad = $null; $process = $null
try {
    $hkl = [Keys]::Japanese()
    Say ("keyboard: type {0}, subtype {1} (the English keyboard is subtype 0)" -f [ScanKeys]::GetKeyboardType(0), [ScanKeys]::GetKeyboardType(1))
    $opened = Open-Notepad $hkl
    $notepad = $opened.Process; $hwnd = $opened.Window; $document = $opened.Document

    # 1. Alt+` twice
    $before = Clean (Read-Text $document)
    [ScanKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400
    $button = Mode-Button
    Type-Ka $hkl; Enter $hkl
    $added = Added $document $before
    Check ($added -ceq 'ka' -and $button -notlike "*$Hiragana*") ("1a Notepad Alt+`` then ka: '{0}', button '{1}'" -f $added, $button)
    if ($ShotDir) { Save-Screen "$ShotDir\notepad-latin.png" }
    $before = Clean (Read-Text $document)
    [ScanKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400
    $button = Mode-Button
    Type-Ka $hkl; Enter $hkl
    $added = Added $document $before
    Check ($added -ceq $Ka -and $button -like "*$Hiragana*") ("1b Notepad Alt+`` again then ka: '{0}', button '{1}'" -f $added, $button)
    if ($ShotDir) { Save-Screen "$ShotDir\notepad-hiragana.png" }

    # 2. While typing
    $before = Clean (Read-Text $document)
    Type-Ka $hkl; Start-Sleep -Milliseconds 400
    [ScanKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400
    Type-Ka $hkl; Enter $hkl
    $added = Added $document $before
    Check ($added -ceq ($Ka + 'ka')) ("2 Notepad ka, Alt+``, ka: '{0}'" -f $added)
    # Back to hiragana for what follows
    [ScanKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400

    # 3. ` alone, Alt+Shift, Alt+Shift+`
    $before = Clean (Read-Text $document)
    [ScanKeys]::Press(0x29, $false, $false); Start-Sleep -Milliseconds 300; Enter $hkl
    $added = Added $document $before
    Check ($added -ceq $Backquote) ("3a Notepad `` alone: '{0}'" -f $added)
    $before = Clean (Read-Text $document)
    [ScanKeys]::Press(0x2A, $false, $true); Start-Sleep -Milliseconds 400
    Type-Ka $hkl; Enter $hkl
    $added = Added $document $before
    Check ($added -ceq $Ka) ("3b Notepad Alt+Shift then ka: '{0}'" -f $added)
    $before = Clean (Read-Text $document)
    [ScanKeys]::Press(0x29, $true, $true); Start-Sleep -Milliseconds 400
    Type-Ka $hkl; Enter $hkl
    $added = Added $document $before
    Check ($added -ceq $Ka) ("3c Notepad Alt+Shift+`` then ka: '{0}'" -f $added)

    # 4. Alt+F opens the File menu
    [ScanKeys]::Press(0x21, $false, $true); Start-Sleep -Milliseconds 1200
    $menu = $AE::RootElement.FindFirst($Tree::Descendants, (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::Menu)))
    if ($ShotDir) { Save-Screen "$ShotDir\notepad-alt-f.png" }
    Check ([bool]$menu) ("4 Notepad Alt+F: a menu is open: {0}" -f [bool]$menu)
    [Keys]::Press([Keys]::VK_ESCAPE, $hkl, $false, $false); Start-Sleep -Milliseconds 300
    [Keys]::Press([Keys]::VK_ESCAPE, $hkl, $false, $false); Start-Sleep -Milliseconds 300
    $notepad.Kill(); $notepad = $null

    # 5. The edit app
    $process = Start-Process -FilePath $App -ArgumentList "`"$Status.app.txt`"" -PassThru
    $appWindow = [IntPtr]::Zero
    for ($i = 0; $i -lt 100 -and $appWindow -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 200; $process.Refresh(); $appWindow = $process.MainWindowHandle }
    if (-not (Bring-Front $appWindow)) { throw 'the edit app could not be brought to the front' }
    Start-Sleep -Milliseconds 1500
    [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false); Start-Sleep -Milliseconds 300
    $before = [ScanKeys]::Text($appWindow)
    [ScanKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400
    Type-Ka $hkl; Enter $hkl
    $now = [ScanKeys]::Text($appWindow); $added = $now.Substring([Math]::Min($before.Length, $now.Length)).Trim("`r", "`n")
    Check ($added -ceq 'ka') ("5a edit app Alt+`` then ka: '{0}'" -f $added)
    $before = [ScanKeys]::Text($appWindow)
    [ScanKeys]::Press(0x29, $false, $true); Start-Sleep -Milliseconds 400
    Type-Ka $hkl; Enter $hkl
    $now = [ScanKeys]::Text($appWindow); $added = $now.Substring([Math]::Min($before.Length, $now.Length)).Trim("`r", "`n")
    Check ($added -ceq $Ka) ("5b edit app Alt+`` again then ka: '{0}'" -f $added)
    Say ("{0} of {1} checks passed" -f $script:passed, $script:checks)
    Say 'done'
} catch {
    Say ("failed: {0} (line {1})" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber)
} finally {
    if ($notepad -and -not $notepad.HasExited) { $notepad.Kill() }
    if ($process -and -not $process.HasExited) { $process.Kill() }
}
