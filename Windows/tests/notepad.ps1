<#
.SYNOPSIS
What the Notepad tests share (dot-sourced): keys sent as the keyboard sends them, Notepad brought to the front and read
with UI Automation, Ogura made the input method.

The script that dot-sources it defines Say (a line for its status file) first.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class Keys {
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct INPUT {
        [FieldOffset(0)] public uint type;
        [FieldOffset(8)] public ushort wVk;
        [FieldOffset(10)] public ushort wScan;
        [FieldOffset(12)] public uint dwFlags;
        [FieldOffset(16)] public uint time;
        [FieldOffset(24)] public UIntPtr dwExtraInfo;
    }
    const uint INPUT_KEYBOARD = 1;
    const uint KEYEVENTF_EXTENDEDKEY = 1;
    const uint KEYEVENTF_KEYUP = 2;
    public const ushort VK_SHIFT = 0x10, VK_CONTROL = 0x11, VK_RETURN = 0x0D, VK_DELETE = 0x2E, VK_A = 0x41, VK_MENU = 0x12;
    public const ushort VK_IME_ON = 0x16;
    public const ushort VK_SPACE = 0x20, VK_ESCAPE = 0x1B, VK_PRIOR = 0x21, VK_LEFT = 0x25, VK_UP = 0x26, VK_RIGHT = 0x27, VK_DOWN = 0x28;

    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern short VkKeyScanExW(char c, IntPtr hkl);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyExW(uint code, uint type, IntPtr hkl);
    [DllImport("user32.dll")] static extern int GetKeyboardLayoutList(int count, [Out] IntPtr[] list);

    /// The Japanese keyboard layout (the low word of its HKL is 0x0411)
    public static IntPtr Japanese() {
        var list = new IntPtr[GetKeyboardLayoutList(0, null)];
        GetKeyboardLayoutList(list.Length, list);
        foreach (var hkl in list) { if (((long)hkl & 0xFFFF) == 0x0411) return hkl; }
        throw new InvalidOperationException("no Japanese keyboard layout");
    }

    static INPUT Key(ushort vk, IntPtr hkl, bool up) {
        var input = new INPUT();
        input.type = INPUT_KEYBOARD;
        input.wVk = vk;
        input.wScan = (ushort)MapVirtualKeyExW(vk, 0, hkl);   // MAPVK_VK_TO_VSC
        input.dwFlags = up ? KEYEVENTF_KEYUP : 0;
        // The keys of the cluster between the letters and the keypad are extended keys
        if (vk == VK_DELETE || (vk >= VK_PRIOR && vk <= VK_DOWN)) input.dwFlags |= KEYEVENTF_EXTENDEDKEY;
        return input;
    }

    static void Send(params INPUT[] inputs) {
        uint sent = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT)));
        if (sent != inputs.Length) throw new InvalidOperationException("SendInput sent " + sent + " of " + inputs.Length + ", error " + Marshal.GetLastWin32Error());
    }

    /// Delays waited for by the clock, not slept (see -FineTimer)
    public static bool Fine = false;

    public static void Pause(int milliseconds) {
        if (!Fine) { Thread.Sleep(milliseconds); return; }
        var watch = System.Diagnostics.Stopwatch.StartNew();
        while (watch.ElapsedMilliseconds < milliseconds) Thread.Yield();
    }

    /// A key pressed and released, with the modifiers held around it
    public static void Press(ushort vk, IntPtr hkl, bool shift, bool control) {
        var inputs = new System.Collections.Generic.List<INPUT>();
        if (control) inputs.Add(Key(VK_CONTROL, hkl, false));
        if (shift) inputs.Add(Key(VK_SHIFT, hkl, false));
        inputs.Add(Key(vk, hkl, false));
        inputs.Add(Key(vk, hkl, true));
        if (shift) inputs.Add(Key(VK_SHIFT, hkl, true));
        if (control) inputs.Add(Key(VK_CONTROL, hkl, true));
        // One by one, as a keyboard sends them
        foreach (var input in inputs) { Send(input); Pause(5); }
    }

    /// The key that makes the character on the layout, and whether it needs Shift
    public static ushort KeyFor(char c, IntPtr hkl, out bool shift) {
        short scan = VkKeyScanExW(c, hkl);
        if (scan == -1) throw new InvalidOperationException("no key for '" + c + "'");
        int state = (scan >> 8) & 0xFF;
        if ((state & ~1) != 0) throw new InvalidOperationException("'" + c + "' needs more than Shift");
        shift = (state & 1) != 0;
        return (ushort)(scan & 0xFF);
    }
}

public static class Windows {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int command);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint attach, uint to, bool on);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern void SwitchToThisWindow(IntPtr hwnd, bool altTab);
    [DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr hwnd, uint message, UIntPtr wparam, IntPtr lparam, uint flags, uint timeout, out UIntPtr result);

    /// How long the window takes to answer a message that asks nothing (WM_NULL), in milliseconds; -1: not in 5 s
    public static int Ping(IntPtr hwnd) {
        var watch = System.Diagnostics.Stopwatch.StartNew();
        UIntPtr result;
        // SMTO_ABORTIFHUNG
        IntPtr answered = SendMessageTimeoutW(hwnd, 0, UIntPtr.Zero, IntPtr.Zero, 2, 5000, out result);
        return answered == IntPtr.Zero ? -1 : (int)watch.ElapsedMilliseconds;
    }

    /// Brings the window to the front: directly when allowed, else with this thread's input joined to the foreground
    /// window's for the moment, else after a key of this process's own (the last input event allows it), else as
    /// Alt+Tab switches, else with Alt held (a notification that took the front, OneDrive's say, holds the foreground
    /// lock against the others)
    public static bool Front(IntPtr hwnd) {
        ShowWindow(hwnd, 9);   // SW_RESTORE
        if (SetForegroundWindow(hwnd) && GetForegroundWindow() == hwnd) return true;
        uint pid;
        uint foreground = GetWindowThreadProcessId(GetForegroundWindow(), out pid);
        uint mine = GetCurrentThreadId();
        if (foreground != 0 && foreground != mine) {
            AttachThreadInput(mine, foreground, true);
            SetForegroundWindow(hwnd);
            AttachThreadInput(mine, foreground, false);
            if (GetForegroundWindow() == hwnd) return true;
        }
        // Shift pressed and released: no menu, no character
        keybd_event(0x10, 0, 0, UIntPtr.Zero);
        keybd_event(0x10, 0, 2, UIntPtr.Zero);
        SetForegroundWindow(hwnd);
        if (GetForegroundWindow() == hwnd) return true;
        SwitchToThisWindow(hwnd, true);
        Thread.Sleep(300);
        if (GetForegroundWindow() == hwnd) return true;
        // With Alt held the system lets the foreground change; Escape then leaves the menu mode Alt's release may start
        keybd_event(0x12, 0, 0, UIntPtr.Zero);
        SetForegroundWindow(hwnd);
        keybd_event(0x12, 0, 2, UIntPtr.Zero);
        Thread.Sleep(100);
        keybd_event(0x1B, 0, 0, UIntPtr.Zero);
        keybd_event(0x1B, 0, 2, UIntPtr.Zero);
        Thread.Sleep(300);
        return GetForegroundWindow() == hwnd;
    }
}

[StructLayout(LayoutKind.Sequential)]
public struct TF_INPUTPROCESSORPROFILE {
    public uint dwProfileType;
    public ushort langid;
    public Guid clsid;
    public Guid guidProfile;
    public Guid catid;
    public IntPtr hklSubstitute;
    public uint dwCaps;
    public IntPtr hkl;
    public uint dwFlags;
}

[ComImport, Guid("71c6e74c-0f28-11d8-a82a-00065b84435c"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ITfInputProcessorProfileMgr {
    [PreserveSig] int ActivateProfile(uint profileType, ushort langid, ref Guid clsid, ref Guid profile, IntPtr hkl, uint flags);
    [PreserveSig] int DeactivateProfile(uint profileType, ushort langid, ref Guid clsid, ref Guid profile, IntPtr hkl, uint flags);
    [PreserveSig] int GetProfile(uint profileType, ushort langid, ref Guid clsid, ref Guid profile, IntPtr hkl, out TF_INPUTPROCESSORPROFILE result);
    [PreserveSig] int EnumProfiles(ushort langid, out IntPtr result);
    [PreserveSig] int ReleaseInputProcessor(ref Guid clsid, uint flags);
    [PreserveSig] int RegisterProfile();
    [PreserveSig] int UnregisterProfile();
    [PreserveSig] int GetActiveProfile(ref Guid category, out TF_INPUTPROCESSORPROFILE result);
}

public static class InputMethod {
    static readonly Guid ProfilesClass = new Guid("33C53A50-F456-4884-B049-85FD643ECFED");   // CLSID_TF_InputProcessorProfiles
    static readonly Guid Keyboard = new Guid("34745C63-B2F0-4784-8B67-5E12C8701A31");        // GUID_TFCAT_TIP_KEYBOARD
    const uint TF_PROFILETYPE_INPUTPROCESSOR = 1;
    const uint TF_IPPMF_FORSESSION = 0x20000000;
    const uint TF_IPPMF_DONTCARECURRENTINPUTLANGUAGE = 0x4;

    static ITfInputProcessorProfileMgr Manager() {
        return (ITfInputProcessorProfileMgr)Activator.CreateInstance(Type.GetTypeFromCLSID(ProfilesClass));
    }

    /// The text service's profile made the input method of the session
    public static int Activate(ushort langid, Guid clsid, Guid profile) {
        return Manager().ActivateProfile(TF_PROFILETYPE_INPUTPROCESSOR, langid, ref clsid, ref profile, IntPtr.Zero,
            TF_IPPMF_FORSESSION | TF_IPPMF_DONTCARECURRENTINPUTLANGUAGE);
    }

    /// The keyboard input method active for this thread: "<langid>:<clsid><profile>"
    public static string Active() {
        var category = Keyboard;
        TF_INPUTPROCESSORPROFILE profile;
        int hr = Manager().GetActiveProfile(ref category, out profile);
        if (hr != 0) return "error 0x" + hr.ToString("X8");
        return string.Format("{0:X4}:{{{1}}}{{{2}}} type {3}", profile.langid, profile.clsid.ToString().ToUpper(), profile.guidProfile.ToString().ToUpper(), profile.dwProfileType);
    }
}
'@

$OguraClass = [Guid]'81E17460-64D2-4EE7-B7F2-979C2BC901E1'
$OguraProfile = [Guid]'F4B586D6-2A87-4D9D-A470-CCD635E6907E'

# The document of a Notepad window: the document element with a text pattern. Not the first element with a text
# pattern: that was once the tab's title (a TextBlock, "Untitled" or the document's first line), which made a run of
# the key table read the title instead of the text
function Find-Document([IntPtr]$hwnd) {
    $window = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
    $AE = [System.Windows.Automation.AutomationElement]
    $condition = New-Object System.Windows.Automation.AndCondition(
        (New-Object System.Windows.Automation.PropertyCondition($AE::IsTextPatternAvailableProperty, $true)),
        (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::Document)))
    $window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
}

function Read-Text($document) {
    $pattern = $document.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
    $pattern.DocumentRange.GetText(-1)
}

# Waits until the text has stayed the same for SettleMs (at most 15 s); returns it
function Wait-Settled($document) {
    $last = Read-Text $document
    $since = Get-Date
    $start = Get-Date
    while (((Get-Date) - $since).TotalMilliseconds -lt $SettleMs -and ((Get-Date) - $start).TotalSeconds -lt 15) {
        Start-Sleep -Milliseconds 100
        $now = Read-Text $document
        if ($now -ne $last) { $last = $now; $since = Get-Date }
    }
    $last
}

function Wait-File([string]$path, [int]$seconds) {
    $start = Get-Date
    while (-not (Test-Path -LiteralPath $path)) {
        if (((Get-Date) - $start).TotalSeconds -gt $seconds) { throw "no $path after $seconds s" }
        Start-Sleep -Milliseconds 200
    }
}

# To the front, and as a last way UI Automation's focus (which sets the foreground from the target's side)
function Bring-Front([IntPtr]$hwnd) {
    if ([Windows]::Front($hwnd)) { return $true }
    try { [System.Windows.Automation.AutomationElement]::FromHandle($hwnd).SetFocus() } catch { }
    Start-Sleep -Milliseconds 300
    if ([Windows]::GetForegroundWindow() -eq $hwnd) { return $true }
    # A notification that keeps the front (Windows' toasts that ask for an answer do): moved to the notification centre
    # with its own button, which answers nothing, and the front tried again
    $front = [System.Windows.Automation.AutomationElement]::FromHandle([Windows]::GetForegroundWindow())
    $dismiss = $front.FindFirst([System.Windows.Automation.TreeScope]::Descendants,
        (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'DismissButton')))
    if (-not $dismiss) { return $false }
    Say ("a notification held the front ({0}): moved to the notification centre" -f $front.Current.Name)
    $dismiss.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 1000
    [Windows]::Front($hwnd)
}

# Notepad's text without the line end it may keep at the end
function Clean([string]$text) { $text.TrimEnd("`r", "`n") }

# Waits until a conversion server's pipe is there (\\.\pipe\ogura-engine-<SID>), at most the seconds given
function Wait-Server([int]$seconds) {
    $start = Get-Date
    while (-not @([System.IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -like '*ogura-engine-*' })) {
        if (((Get-Date) - $start).TotalSeconds -gt $seconds) { throw "no server pipe after $seconds s" }
        Start-Sleep -Milliseconds 200
    }
    $waited = ((Get-Date) - $start).TotalSeconds
    Say ("server pipe there after {0:N1} s" -f $waited)
    $waited
}

# Starts Notepad, brings it to the front, empties its document and makes Ogura the input method. Returns the process,
# its window and its document
function Open-Notepad($hkl) {
    $before = @(Get-Process Notepad -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    Start-Process notepad.exe
    $notepad = $null
    for ($i = 0; $i -lt 100 -and -not $notepad; $i++) {
        Start-Sleep -Milliseconds 200
        $notepad = Get-Process Notepad -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    }
    if (-not $notepad) { throw 'Notepad did not open a window' }
    $hwnd = $notepad.MainWindowHandle
    Say ("notepad pid {0} {1} window 0x{2:X}" -f $notepad.Id, $notepad.Path, [long]$hwnd)
    Start-Sleep -Milliseconds 1500
    if (-not (Bring-Front $hwnd)) { throw ('Notepad could not be brought to the front; the front window is 0x{0:X}' -f [long][Windows]::GetForegroundWindow()) }
    $document = $null
    for ($i = 0; $i -lt 50 -and -not $document; $i++) { $document = Find-Document $hwnd; if (-not $document) { Start-Sleep -Milliseconds 200 } }
    if (-not $document) { throw 'no document with a text pattern in Notepad' }
    Say ("document: {0} '{1}'" -f $document.Current.ControlType.ProgrammaticName, $document.Current.ClassName)

    # A document restored from an earlier session is emptied (before Ogura: the keys are the app's)
    if ((Read-Text $document) -ne '') {
        [Keys]::Press([Keys]::VK_A, $hkl, $false, $true)
        [Keys]::Press([Keys]::VK_DELETE, $hkl, $false, $false)
        Start-Sleep -Milliseconds 300
    }

    Say ("active input method before: {0}" -f [InputMethod]::Active())
    $hr = [InputMethod]::Activate(0x0411, $OguraClass, $OguraProfile)
    Say ("ActivateProfile: 0x{0:X8}; active now: {1}" -f $hr, [InputMethod]::Active())
    if ($hr -ne 0) { throw ("ActivateProfile failed: 0x{0:X8}" -f $hr) }
    if (-not (Bring-Front $hwnd)) { throw 'Notepad could not be brought to the front again' }
    # The text service is activated in Notepad's thread, and starts the server when none runs
    Start-Sleep -Milliseconds 1000
    # Ogura follows the thread's open/close compartment, which Windows leaves closed in a new Notepad (Latin letters, A
    # in the taskbar): the IME On key (VK_IME_ON, the Japanese layout's Lang1) turns it to hiragana, as a user would.
    # Not before the server listens: a key without a server is the app's (on a clean install the server can start
    # later than the wait above, and the IME On key would then go to Notepad)
    # A text service that found no server waits 3 s before it tries again (connection.rs, RETRY_TIME)
    if ((Wait-Server 60) -gt 0.5) { Start-Sleep -Milliseconds 3500 }
    [Keys]::Press([Keys]::VK_IME_ON, $hkl, $false, $false)
    Start-Sleep -Milliseconds 300
    [pscustomobject]@{ Process = $notepad; Window = $hwnd; Document = $document }
}
