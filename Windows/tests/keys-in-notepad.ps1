<#
.SYNOPSIS
Presses keys in Notepad by scan code, as a keyboard sends them, and records after each step what Notepad shows and
what the text service's key log says it was given and did (the key sent to the server, its answer, the open/close
compartment).

.DESCRIPTION
Runs in the signed-in user's session (run-in-session.ps1). Ogura is made the input method; its key log is to be on
(HKCU\Software\Ogura, value KeyLog: the file's path, given here as -KeyLog too).

The steps come from a file, one a line (ASCII; '#' starts a comment):

  row <name>          a new row: Escape twice, the document emptied, and the IME On key (scan 0x72, VK_IME_ON: the
                      Japanese keyboard layout's Lang1) to start in hiragana
  scan <hex> [shift] [ext] [alt]   a key pressed and released by its scan code (KEYEVENTF_SCANCODE), with Shift or
                      Alt held around it; ext: an extended key (E0)
  vk <hex> [shift]    a key pressed by its virtual-key code (and the scan code the layout gives it)
  type <letters>      letters typed as in the other Notepad tests
  wait <name>         waits until the file <name> appears beside the status file (a key sent from outside the
                      session meanwhile), then deletes it
  probe <label>       records: the text, and the key log since the last record
  shot <label>        as probe, and a picture of the screen (-ShotDir)
  pause <ms>

Each record is a JSON line in -Out.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$Steps,
    [Parameter(Mandatory = $true)][string]$Out,
    [Parameter(Mandatory = $true)][string]$Status,
    [Parameter(Mandatory = $true)][string]$KeyLog,
    [string]$ShotDir = '',
    # How long to let the server's answer and updates come after a key
    [int]$AfterKeyMs = 400,
    [int]$SettleMs = 600
)

$ErrorActionPreference = 'Stop'

function Say([string]$text) {
    Add-Content -LiteralPath $Status -Value ("{0:HH:mm:ss.fff} {1}" -f (Get-Date), $text) -Encoding UTF8
}

. (Join-Path $PSScriptRoot 'notepad.ps1')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class Scan {
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct INPUT {
        [FieldOffset(0)] public uint type;
        [FieldOffset(8)] public ushort wVk;
        [FieldOffset(10)] public ushort wScan;
        [FieldOffset(12)] public uint dwFlags;
        [FieldOffset(16)] public uint time;
        [FieldOffset(24)] public UIntPtr dwExtraInfo;
    }
    const uint KEYEVENTF_EXTENDEDKEY = 1, KEYEVENTF_KEYUP = 2, KEYEVENTF_SCANCODE = 8;
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);

    static void Send(ushort scan, bool extended, bool up) {
        var input = new INPUT();
        input.type = 1;
        input.wScan = scan;
        input.dwFlags = KEYEVENTF_SCANCODE | (extended ? KEYEVENTF_EXTENDEDKEY : 0) | (up ? KEYEVENTF_KEYUP : 0);
        if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(INPUT))) != 1)
            throw new InvalidOperationException("SendInput failed: " + Marshal.GetLastWin32Error());
        System.Threading.Thread.Sleep(5);
    }

    /// A key by scan code, with the left Shift (0x2A) or the left Alt (0x38) held around it
    public static void Press(ushort scan, bool extended, bool shift, bool alt) {
        if (shift) Send(0x2A, false, false);
        if (alt) Send(0x38, false, false);
        Send(scan, extended, false);
        Send(scan, extended, true);
        if (alt) Send(0x38, false, true);
        if (shift) Send(0x2A, false, true);
    }
}

public static class ScreenCopy {
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr target, int x, int y, int width, int height, IntPtr source, int sx, int sy, uint operation);
    public static bool Copy(IntPtr target, int x, int y, int width, int height) {
        IntPtr screen = GetDC(IntPtr.Zero);
        bool copied = BitBlt(target, 0, 0, width, height, screen, x, y, 0x00CC0020 | 0x40000000);
        ReleaseDC(IntPtr.Zero, screen);
        return copied;
    }
}
'@

function Save-Screen([string]$path) {
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $target = $graphics.GetHdc()
    $copied = [ScreenCopy]::Copy($target, $bounds.X, $bounds.Y, $bounds.Width, $bounds.Height)
    $graphics.ReleaseHdc($target)
    $graphics.Dispose()
    if (-not $copied) { throw "the screen could not be copied" }
    $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
}

# The key log's lines written since the last call
$script:logOffset = 0
function Read-NewLog {
    if (-not (Test-Path -LiteralPath $KeyLog)) { return @() }
    $stream = New-Object System.IO.FileStream($KeyLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $stream.Seek($script:logOffset, [System.IO.SeekOrigin]::Begin) | Out-Null
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        $text = $reader.ReadToEnd()
        $script:logOffset = $stream.Position
    } finally { $stream.Dispose() }
    @($text -split "`r`n" | Where-Object { $_ -ne '' })
}

if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }
if ($ShotDir) { New-Item -ItemType Directory -Force -Path $ShotDir | Out-Null }
$folder = [System.IO.Path]::GetDirectoryName($Status)

try {
    $hkl = [Keys]::Japanese()
    Say ("keyboard type {0}, layout 0x{1:X}" -f [System.Windows.Forms.InputLanguage]::CurrentInputLanguage.LayoutName, [long]$hkl)
    $session = Open-Notepad $hkl
    $hwnd = $session.Window
    $document = $session.Document
    Read-NewLog | Out-Null
    $row = ''
    $index = 0
    foreach ($raw in (Get-Content -LiteralPath $Steps -Encoding UTF8)) {
        $line = $raw.Trim()
        if ($line -eq '' -or $line.StartsWith('#')) { continue }
        $words = @($line -split '\s+')
        $verb = $words[0]
        # Always an array: one element alone would be a string, and $rest[0] its first character
        $rest = @(if ($words.Count -gt 1) { $words[1..($words.Count - 1)] })
        $index++
        if ([Windows]::GetForegroundWindow() -ne $hwnd) {
            if (-not (Bring-Front $hwnd)) { throw "Notepad is not in front at step $index ($line)" }
        }
        switch ($verb) {
            'row' {
                $row = $rest -join ' '
                # Back to a known state: nothing being typed, an empty document, hiragana. (IMC_SETOPENSTATUS sent to
                # Notepad's IME window from this process changed nothing: the IME On key is used, as a user would)
                [Keys]::Press([Keys]::VK_ESCAPE, $hkl, $false, $false); Start-Sleep -Milliseconds 150
                [Keys]::Press([Keys]::VK_ESCAPE, $hkl, $false, $false); Start-Sleep -Milliseconds 150
                if ((Read-Text $document) -ne '') {
                    [Keys]::Press([Keys]::VK_A, $hkl, $false, $true)
                    [Keys]::Press([Keys]::VK_DELETE, $hkl, $false, $false)
                    Start-Sleep -Milliseconds 200
                }
                [Scan]::Press(0x72, $false, $false, $false)
                Start-Sleep -Milliseconds $AfterKeyMs
                Read-NewLog | Out-Null
                Say "row $row"
            }
            'scan' {
                $code = [Convert]::ToUInt16($rest[0], 16)
                [Scan]::Press($code, ($rest -contains 'ext'), ($rest -contains 'shift'), ($rest -contains 'alt'))
                Start-Sleep -Milliseconds $AfterKeyMs
            }
            'vk' {
                $code = [Convert]::ToUInt16($rest[0], 16)
                [Keys]::Press($code, $hkl, ($rest -contains 'shift'), $false)
                Start-Sleep -Milliseconds $AfterKeyMs
            }
            'type' {
                foreach ($c in ($rest -join ' ').ToCharArray()) {
                    $shift = $false
                    $vk = [Keys]::KeyFor($c, $hkl, [ref]$shift)
                    [Keys]::Press($vk, $hkl, $shift, $false)
                    Start-Sleep -Milliseconds 100
                }
                Start-Sleep -Milliseconds $AfterKeyMs
            }
            'wait' {
                $flag = Join-Path $folder $rest[0]
                Say "waiting $($rest[0])"
                Wait-File $flag 300
                Remove-Item -LiteralPath $flag -Force
                Start-Sleep -Milliseconds $AfterKeyMs
            }
            'pause' { Start-Sleep -Milliseconds ([int]$rest[0]) }
            { $_ -eq 'probe' -or $_ -eq 'shot' } {
                $label = $rest -join ' '
                $text = Wait-Settled $document
                $record = [ordered]@{
                    row = $row
                    step = $index
                    label = $label
                    text = (Clean $text)
                    log = @(Read-NewLog)
                }
                if ($verb -eq 'shot' -and $ShotDir) {
                    $file = Join-Path $ShotDir ("{0:D3}-{1}.png" -f $index, ($label -replace '[^A-Za-z0-9_-]', '_'))
                    Save-Screen $file
                    $record.shot = $file
                }
                Add-Content -LiteralPath $Out -Value ($record | ConvertTo-Json -Compress -Depth 4) -Encoding UTF8
                Say ("{0} {1}: {2} characters" -f $row, $label, $record.text.Length)
            }
            default { throw "unknown step: $line" }
        }
    }
    $session.Process | Stop-Process -Force -ErrorAction SilentlyContinue
    Say 'done'
} catch {
    Say ("failed: {0}" -f ($_ | Out-String).Replace("`r", ' ').Replace("`n", ' '))
}
