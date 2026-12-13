<#
.SYNOPSIS
What the candidate window tests share: finding Ogura's candidate window and reading it, pictures of the screen, typing
keys and opening the window. Dot-sourced after notepad.ps1.

The process is made per-monitor DPI aware first, so that window rectangles and pictures are in the screen's pixels at
any scaling (a process that is not reads them scaled).

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>

Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class CandidateWindow {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string name);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, StringBuilder lparam);
    [DllImport("user32.dll")] static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wparam, IntPtr lparam);
    [DllImport("user32.dll")] static extern int GetWindowLongW(IntPtr hwnd, int index);

    /// The text service's candidate window in the process, or zero
    public static IntPtr Of(uint process) {
        IntPtr found = IntPtr.Zero;
        while ((found = FindWindowExW(IntPtr.Zero, found, "Ogura.TextService.Candidates", null)) != IntPtr.Zero) {
            uint pid;
            GetWindowThreadProcessId(found, out pid);
            if (pid == process) return found;
        }
        return IntPtr.Zero;
    }

    public static RECT Rect(IntPtr hwnd) { RECT rect; GetWindowRect(hwnd, out rect); return rect; }

    /// Its text, by WM_GETTEXT (GetWindowText reads no text of another process's window without a caption)
    public static string Text(IntPtr hwnd) {
        int length = (int)SendMessageW(hwnd, 0x000E, IntPtr.Zero, IntPtr.Zero);   // WM_GETTEXTLENGTH
        var text = new StringBuilder(length + 1);
        SendMessageW(hwnd, 0x000D, (IntPtr)(length + 1), text);                   // WM_GETTEXT
        return text.ToString();
    }

    public static int ExtendedStyle(IntPtr hwnd) { return GetWindowLongW(hwnd, -20); }   // GWL_EXSTYLE
}

public static class ScreenCopy {
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr target, int x, int y, int width, int height, IntPtr source, int sx, int sy, uint operation);

    /// The screen's pixels into the device context, layered windows included
    public static bool Copy(IntPtr target, int x, int y, int width, int height) {
        IntPtr screen = GetDC(IntPtr.Zero);
        // SRCCOPY | CAPTUREBLT
        bool copied = BitBlt(target, 0, 0, width, height, screen, x, y, 0x00CC0020 | 0x40000000);
        ReleaseDC(IntPtr.Zero, screen);
        return copied;
    }
}

public static class Desktop {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern uint GetDpiForSystem();
    [DllImport("user32.dll")] static extern bool SystemParametersInfoW(uint action, uint param, ref RECT rect, uint flags);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int width, int height, uint flags);

    /// Per-monitor aware (V2): the process's when it can still be set, the thread's in any case
    public static void Aware() {
        IntPtr perMonitorV2 = new IntPtr(-4);
        SetProcessDpiAwarenessContext(perMonitorV2);
        SetThreadDpiAwarenessContext(perMonitorV2);
    }

    public static uint Dpi() { return GetDpiForSystem(); }

    /// The primary monitor's work area: left, top, right, bottom
    public static int[] WorkArea() {
        RECT rect = new RECT();
        SystemParametersInfoW(0x0030, 0, ref rect, 0);   // SPI_GETWORKAREA
        return new int[] { rect.Left, rect.Top, rect.Right, rect.Bottom };
    }

    public static int[] WindowRect(IntPtr hwnd) {
        RECT rect;
        GetWindowRect(hwnd, out rect);
        return new int[] { rect.Left, rect.Top, rect.Right, rect.Bottom };
    }

    /// Moves a window without activating it or changing its order
    public static bool Move(IntPtr hwnd, int x, int y, int width, int height) {
        return SetWindowPos(hwnd, IntPtr.Zero, x, y, width, height, 0x0004 | 0x0010);   // SWP_NOZORDER | SWP_NOACTIVATE
    }
}
'@
[Desktop]::Aware()

# The whole screen into a PNG, layered windows included (BitBlt with CAPTUREBLT: Graphics.CopyFromScreen of .NET
# Framework refuses that flag combined with SRCCOPY)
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

# What the candidate window shows now: visible, its rectangle, its candidates and which one is selected
function Read-Window([uint32]$process) {
    $window = [CandidateWindow]::Of($process)
    if ($window -eq [IntPtr]::Zero) { return [ordered]@{ found = $false; visible = $false } }
    $rect = [CandidateWindow]::Rect($window)
    $cells = @(([CandidateWindow]::Text($window)).Split("`t") | Where-Object { $_ -ne '' })
    $selected = -1
    for ($i = 0; $i -lt $cells.Count; $i++) { if ($cells[$i].StartsWith('*')) { $selected = $i; $cells[$i] = $cells[$i].Substring(1) } }
    [ordered]@{
        found = $true
        visible = [CandidateWindow]::IsWindowVisible($window)
        rect = @($rect.Left, $rect.Top, $rect.Right, $rect.Bottom)
        extended_style = ('0x{0:X8}' -f [CandidateWindow]::ExtendedStyle($window))
        cells = $cells
        selected = $selected
    }
}

# Where the text of the document is on the screen (UI Automation): left, top, right, bottom of all its lines
function Read-TextRect($document) {
    $pattern = $document.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
    $rects = $pattern.DocumentRange.GetBoundingRectangles()
    if ($rects.Count -eq 0) { return $null }
    $left = ($rects | ForEach-Object { $_.Left } | Measure-Object -Minimum).Minimum
    $top = ($rects | ForEach-Object { $_.Top } | Measure-Object -Minimum).Minimum
    $right = ($rects | ForEach-Object { $_.Right } | Measure-Object -Maximum).Maximum
    $bottom = ($rects | ForEach-Object { $_.Bottom } | Measure-Object -Maximum).Maximum
    @([int]$left, [int]$top, [int]$right, [int]$bottom)
}

function Type-Keys([string]$keys, $hkl) {
    foreach ($c in $keys.ToCharArray()) {
        $shift = $false
        $vk = [Keys]::KeyFor($c, $hkl, [ref]$shift)
        [Keys]::Press($vk, $hkl, $shift, $false)
        Start-Sleep -Milliseconds $KeyDelayMs
    }
}

# Space until the candidate window shows (at most twice); how many it took, 0 when it did not show
function Open-Candidates([uint32]$process, $hkl) {
    for ($spaces = 1; $spaces -le 2; $spaces++) {
        [Keys]::Press([Keys]::VK_SPACE, $hkl, $false, $false)
        $start = Get-Date
        while (((Get-Date) - $start).TotalMilliseconds -lt 1500) {
            Start-Sleep -Milliseconds 50
            if ((Read-Window $process).visible) { Start-Sleep -Milliseconds 300; return $spaces }
        }
    }
    0
}

# Presses a key and reads the window's visibility as often as it can for the milliseconds given: how many reads there
# were and in how many the window was hidden (a window repainted in place is never hidden)
function Watch-Visible([uint32]$process, [uint16]$vk, $hkl, [int]$milliseconds) {
    $window = [CandidateWindow]::Of($process)
    [Keys]::Press($vk, $hkl, $false, $false)
    $start = Get-Date
    $reads = 0; $hidden = 0
    while (((Get-Date) - $start).TotalMilliseconds -lt $milliseconds) {
        $reads++
        if (-not [CandidateWindow]::IsWindowVisible($window)) { $hidden++ }
    }
    [ordered]@{ reads = $reads; hidden = $hidden; same_window = ([CandidateWindow]::Of($process) -eq $window) }
}

# Ctrl+A and Delete, up to three times (a long text committed just before may still be arriving)
function Empty-Document($document, $hkl) {
    for ($try = 0; $try -lt 3; $try++) {
        [Keys]::Press([Keys]::VK_A, $hkl, $false, $true)
        [Keys]::Press([Keys]::VK_DELETE, $hkl, $false, $false)
        Start-Sleep -Milliseconds (300 + 700 * $try)
        if ((Clean (Read-Text $document)) -eq '') { return }
    }
    throw 'the document could not be emptied'
}

