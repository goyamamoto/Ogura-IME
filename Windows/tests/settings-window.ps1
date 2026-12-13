<#
.SYNOPSIS
The settings window from the taskbar's mode button (the hiragana A / Latin A), and settings changed in it taking effect in a Notepad that is
already open, at the next key.

.DESCRIPTION
Runs in the signed-in user's session (run-in-session.ps1), with Ogura installed (ogura-settings.exe beside the DLL) and
the store holding no setting. Steps, each written to the status file with what it saw:

  1. Notepad opened with Ogura; 'kisya' + Enter gives Japanese
  2. a right click on the mode button in the taskbar (found with UI Automation: a button named with the hiragana A or
     A, or Ogura's tooltip; else not found and the test stops): the settings window opens (Windows 11's taskbar asks
     for no menu); were a menu shown instead, its settings item is clicked (picture menu.png)
  3. the window: picture window.png. A second start of ogura-settings.exe must
     leave one process
  4. Cancel: a change made (a check box clicked) and Cancel: the store is unchanged (compared value by value)
  5. the Henkan/Muhenkan keys set to switch the mode, and OK: in the same Notepad, Muhenkan then 'ka' gives Latin
     letters, Henkan then 'ka' gives the kana ka (expected: 'ka' and the kana added)
  6. punctuation set to the full-width comma and period with Apply, then OK: 'kore,sore.' + Enter in the same Notepad
     gives the full-width comma and period
  7. the server ended, a key typed (the text service starts a server), then 'kore,sore.' + Enter again: still the
     full-width comma and period
     (the store told to the new server after its greeting)
Ends with the store's values removed again (the test's own changes).

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page; the Japanese
names are built from code points.
#>
param(
    [Parameter(Mandatory = $true)][string]$Status,
    [Parameter(Mandatory = $true)][string]$ShotDir,
    [int]$KeyDelayMs = 100,
    [int]$SettleMs = 1000
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Status, '', $utf8)
function Say([string]$line) {
    [System.IO.File]::AppendAllText($Status, ("{0} {1}`r`n" -f (Get-Date -Format 'HH:mm:ss.fff'), ($line -replace "`r?`n", ' ')), $utf8)
}
function J([int[]]$codes) { -join ($codes | ForEach-Object { [char]$_ }) }

. (Join-Path $PSScriptRoot 'notepad.ps1')
. (Join-Path $PSScriptRoot 'candidate-window.ps1')
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ScanKey {
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct INPUT {
        [FieldOffset(0)] public uint type;
        [FieldOffset(8)] public ushort wVk;
        [FieldOffset(10)] public ushort wScan;
        [FieldOffset(12)] public uint dwFlags;
        [FieldOffset(16)] public uint time;
        [FieldOffset(24)] public UIntPtr dwExtraInfo;
    }
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    /// A key pressed and released by its scan code (KEYEVENTF_SCANCODE), as keys-in-notepad.ps1 sends the Japanese keys
    public static void Press(ushort scan) {
        foreach (uint flags in new uint[] { 8u, 8u | 2u }) {
            var input = new INPUT();
            input.type = 1;
            input.wScan = scan;
            input.dwFlags = flags;
            SendInput(1, new[] { input }, Marshal.SizeOf(typeof(INPUT)));
            System.Threading.Thread.Sleep(5);
        }
    }
}
public static class Dialog {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string cls, string name);
    [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr dialog, int id);
    [DllImport("user32.dll")] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, IntPtr lparam);
    /// The settings window (its class), or zero
    public static IntPtr Window() { return FindWindowW("Ogura.Settings", null); }
    /// A button pressed (BM_CLICK): OK 1, Cancel 2, Apply 3, the check boxes 100 + their row
    public static void Click(int id) { SendMessageW(GetDlgItem(Window(), id), 0x00F5, IntPtr.Zero, IntPtr.Zero); }
    /// A list's choice set, and the window told as when the user picks it (CBN_SELCHANGE)
    public static void Choose(int id, int index) {
        IntPtr window = Window();
        IntPtr list = GetDlgItem(window, id);
        SendMessageW(list, 0x014E, (IntPtr)index, IntPtr.Zero);                                   // CB_SETCURSEL
        SendMessageW(window, 0x0111, (IntPtr)((1 << 16) | (id & 0xFFFF)), list);                  // WM_COMMAND, CBN_SELCHANGE
    }
}
public static class Mouse {
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    public static void Click(int x, int y, bool right) {
        SetCursorPos(x, y);
        System.Threading.Thread.Sleep(100);
        mouse_event(right ? 0x0008u : 0x0002u, 0, 0, 0, UIntPtr.Zero);
        mouse_event(right ? 0x0010u : 0x0004u, 0, 0, 0, UIntPtr.Zero);
    }
}
'@

$AE = [System.Windows.Automation.AutomationElement]
$Tree = [System.Windows.Automation.TreeScope]
$Hiragana = J @(0x3042)                                        # hiragana A
$SettingsItem = J @(0x8A2D, 0x5B9A, 0x2026)                    # 'settings...'
$Title = 'Ogura ' + (J @(0x306E, 0x8A2D, 0x5B9A))              # the window's title
$Cancel = J @(0x30AD, 0x30E3, 0x30F3, 0x30BB, 0x30EB)          # 'cancel'
$Apply = J @(0x9069, 0x7528)                                   # 'apply'
$Fullwidth = @{ comma = [char]0xFF0C; period = [char]0xFF0E }

function Find-Named($root, [string]$name, $type = $null) {
    $condition = New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, $name)
    if ($type) { $condition = New-Object System.Windows.Automation.AndCondition($condition, (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $type))) }
    $root.FindFirst($Tree::Descendants, $condition)
}
function Center($element) { $r = $element.Current.BoundingRectangle; @([int]($r.Left + $r.Width / 2), [int]($r.Top + $r.Height / 2)) }
function Store { $k = Get-ItemProperty HKCU:\Software\Ogura -ErrorAction SilentlyContinue; if (-not $k) { return '' }; (($k.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' -and $_.Name -notin 'KeyLog', 'StartLog' } | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' ') }
function Settings-Window { $AE::RootElement.FindFirst($Tree::Children, (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, $Title))) }
function Wait-Settings([int]$seconds) {
    $start = Get-Date
    while (((Get-Date) - $start).TotalSeconds -lt $seconds) { $w = Settings-Window; if ($w) { return $w }; Start-Sleep -Milliseconds 200 }
    $null
}
function Type-Text($document, [string]$keys, $hkl) {
    $before = Clean (Read-Text $document)
    Type-Keys $keys $hkl
    Start-Sleep -Milliseconds 1200
    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
    $after = Clean (Wait-Settled $document)
    $after.Substring([Math]::Min($before.Length, $after.Length))
}
function Press-Scan([int]$scan, $hkl) { [ScanKey]::Press([uint16]$scan) }
# A list by its row (3 keys, 4 punctuation, 5 learning, 6 model, 7 Henkan/Muhenkan) set to a choice
function Choose([int]$row, [int]$index) { [Dialog]::Choose(100 + $row, $index); Start-Sleep -Milliseconds 300 }
# OK 1, Cancel 2, Apply 3
function Click-Button([int]$id) { [Dialog]::Click($id); Start-Sleep -Milliseconds 800 }

$notepad = $null
try {
    $hkl = [Keys]::Japanese()
    $opened = Open-Notepad $hkl
    $notepad = $opened.Process; $hwnd = $opened.Window; $document = $opened.Document
    New-Item -ItemType Directory -Force $ShotDir | Out-Null
    Say ("store before: '{0}'" -f (Store))
    Say ("1. kisya: '{0}'" -f (Type-Text $document 'kisya' $hkl))

    # 2. The right click
    $tray = $AE::RootElement.FindFirst($Tree::Children, (New-Object System.Windows.Automation.PropertyCondition($AE::ClassNameProperty, 'Shell_TrayWnd')))
    $button = $null
    foreach ($name in @($Hiragana, 'A')) { if (-not $button) { $button = Find-Named $tray $name } }
    if (-not $button) {
        $all = $tray.FindAll($Tree::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        foreach ($e in $all) { if (-not $button -and ($e.Current.Name -like '*Ogura*' -or $e.Current.HelpText -like '*Ogura*')) { $button = $e } }
    }
    if (-not $button) { throw 'the mode button was not found in the taskbar' }
    $at = Center $button
    Say ("2. mode button '{0}' ({1}) at {2}" -f $button.Current.Name, $button.Current.ControlType.ProgrammaticName, ($at -join ','))
    [Mouse]::Click($at[0], $at[1], $true)
    # Windows 11's taskbar asks the button for no menu: the right click opens the window itself. A menu (the floating
    # language bar's) is clicked through when there is one
    $window = Wait-Settings 5
    if (-not $window) {
        Save-Screen "$ShotDir\menu.png"
        $item = Find-Named $AE::RootElement $SettingsItem
        Say ("   no window; menu item: {0}" -f $(if ($item) { "found ({0})" -f $item.Current.ControlType.ProgrammaticName } else { 'NOT found' }))
        if (-not $item) { [Keys]::Press([Keys]::VK_ESCAPE, $hkl, $false, $false); throw 'neither the window nor a menu' }
        $p = Center $item
        [Mouse]::Click($p[0], $p[1], $false)
        $window = Wait-Settings 10
    } else {
        Say '   the right click opened the window directly'
    }

    # 3. The window
    if (-not $window) { throw 'the settings window did not open' }
    Start-Sleep -Milliseconds 800
    $r = $window.Current.BoundingRectangle
    Say ("3. window '{0}' at {1},{2} {3}x{4}, process {5}" -f $window.Current.Name, $r.Left, $r.Top, $r.Width, $r.Height, $window.Current.ProcessId)
    Save-Screen "$ShotDir\window.png"
    $exe = (Get-Process -Id $window.Current.ProcessId).Path
    Start-Process -FilePath $exe
    Start-Sleep -Milliseconds 1500
    Say ("   after a second start: {0} ogura-settings process(es)" -f @(Get-Process ogura-settings -ErrorAction SilentlyContinue).Count)

    # 4. Cancel
    $before = Store
    # The third check box ('type half-width symbols') clicked
    [Dialog]::Click(102)
    Start-Sleep -Milliseconds 300
    Click-Button 2
    Say ("4. Cancel: store '{0}' -> '{1}': {2}" -f $before, (Store), $(if ((Store) -eq $before) { 'unchanged' } else { 'CHANGED' }))

    # 5. Henkan and Muhenkan switch the mode
    Start-Process -FilePath $exe
    $window = Wait-Settings 10
    Choose 7 1
    Click-Button 1
    Say ("5. store after OK: '{0}'" -f (Store))
    if (-not (Bring-Front $hwnd)) { throw 'Notepad could not be brought to the front' }
    Start-Sleep -Milliseconds 500
    $before = Clean (Read-Text $document)
    Press-Scan 0x7B $hkl; Start-Sleep -Milliseconds 400; Type-Keys 'ka' $hkl; Start-Sleep -Milliseconds 400
    Press-Scan 0x79 $hkl; Start-Sleep -Milliseconds 400; Type-Keys 'ka' $hkl; Start-Sleep -Milliseconds 800
    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
    $after = Clean (Wait-Settled $document)
    $added = $after.Substring([Math]::Min($before.Length, $after.Length))
    Say ("   muhenkan ka henkan ka: added '{0}' ({1})" -f $added, $(if ($added -ceq ('ka' + (J @(0x304B)))) { 'as expected' } else { 'NOT as expected' }))

    # 6. Punctuation with Apply
    Start-Process -FilePath $exe
    $window = Wait-Settings 10
    Choose 4 3
    Click-Button 3
    Say ("6. store after Apply: '{0}'" -f (Store))
    Click-Button 1
    if (-not (Bring-Front $hwnd)) { throw 'Notepad could not be brought to the front' }
    Start-Sleep -Milliseconds 500
    $text = Type-Text $document 'kore,sore.' $hkl
    Say ("   kore,sore.: '{0}' ({1})" -f $text, $(if ($text.Contains($Fullwidth.comma) -and $text.Contains($Fullwidth.period)) { 'western punctuation' } else { 'NOT western' }))

    # 7. A new server has the settings
    $old = @(Get-Process ogura-server -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    Stop-Process -Id $old -Force
    Start-Sleep -Milliseconds 500
    Type-Keys 'k' $hkl
    [Keys]::Press(0x08, $hkl, $false, $false)
    Wait-Server 15 | Out-Null
    Start-Sleep -Milliseconds 1000
    $text = Type-Text $document 'kore,sore.' $hkl
    $new = @(Get-Process ogura-server -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    Say ("7. server {0} ended, now {1}; kore,sore.: '{2}' ({3})" -f ($old -join ','), ($new -join ','), $text, $(if ($text.Contains($Fullwidth.comma) -and $text.Contains($Fullwidth.period)) { 'western punctuation' } else { 'NOT western' }))
    Say 'done'
} catch {
    Say ("failed: {0} (line {1})" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber)
} finally {
    foreach ($name in 'liveConversion', 'keys', 'halfWidthSpace', 'halfWidthSymbols', 'punctuation', 'learning', 'model', 'henkanKeys') {
        Remove-ItemProperty -Path HKCU:\Software\Ogura -Name $name -ErrorAction SilentlyContinue
    }
    Get-Process ogura-settings -ErrorAction SilentlyContinue | Stop-Process -Force
    if ($notepad -and -not $notepad.HasExited) { $notepad.Kill() }
}
