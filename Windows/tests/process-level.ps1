# Process integrity levels for the elevated-start tests (dot-sourced): [ProcessLevel]::Level(pid) gives "medium
# (S-1-16-8192), elevation type limited, session 1" from the process's token (OpenProcess with
# PROCESS_QUERY_LIMITED_INFORMATION, TokenIntegrityLevel, TokenElevationType). $PipeName is this user's server pipe.
# ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class ProcessLevel {
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern bool ProcessIdToSessionId(int pid, out int session);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int cls, IntPtr info, int size, out int needed);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthority(IntPtr sid, uint n);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthorityCount(IntPtr sid);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr OpenMutexW(uint access, bool inherit, string name);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern uint GetSecurityInfo(SafeFileHandle h, int type, uint info, IntPtr o, IntPtr g, IntPtr d, IntPtr s, out IntPtr sd);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool ConvertSecurityDescriptorToStringSecurityDescriptorW(IntPtr sd, uint rev, uint info, out IntPtr text, out int len);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool GetFileSecurityW(string name, uint info, IntPtr sd, int size, out int needed);

    static string Rid(int rid) {
        switch (rid) { case 0x1000: return "low"; case 0x2000: return "medium"; case 0x2100: return "medium-plus"; case 0x3000: return "high"; case 0x4000: return "system"; default: return "0x" + rid.ToString("X"); }
    }
    static string TokenText(IntPtr token) {
        int size;
        GetTokenInformation(token, 25, IntPtr.Zero, 0, out size);          // TokenIntegrityLevel
        IntPtr b = Marshal.AllocHGlobal(size);
        string text;
        if (!GetTokenInformation(token, 25, b, size, out size)) text = "integrity ? (error " + Marshal.GetLastWin32Error() + ")";
        else {
            IntPtr sid = Marshal.ReadIntPtr(b);
            int count = Marshal.ReadByte(GetSidSubAuthorityCount(sid));
            int rid = Marshal.ReadInt32(GetSidSubAuthority(sid, (uint)(count - 1)));
            text = Rid(rid) + " (" + new SecurityIdentifier(sid).Value + ")";
        }
        Marshal.FreeHGlobal(b);
        IntPtr e = Marshal.AllocHGlobal(4);
        if (GetTokenInformation(token, 18, e, 4, out size)) {                // TokenElevationType: 1 default, 2 full, 3 limited
            int t = Marshal.ReadInt32(e); text += ", elevation type " + (t == 1 ? "default" : t == 2 ? "full" : t == 3 ? "limited" : t.ToString());
        }
        Marshal.FreeHGlobal(e);
        return text;
    }
    /// A process's integrity level, elevation type and session
    public static string Level(int pid) {
        int session; ProcessIdToSessionId(pid, out session);
        IntPtr p = OpenProcess(0x1000, false, pid);
        if (p == IntPtr.Zero) return "session " + session + ", OpenProcess error " + Marshal.GetLastWin32Error();
        IntPtr token;
        string text;
        if (!OpenProcessToken(p, 8, out token)) text = "OpenProcessToken error " + Marshal.GetLastWin32Error();
        else { text = TokenText(token); CloseHandle(token); }
        CloseHandle(p);
        return text + ", session " + session;
    }
    /// The server's check of a client (LinuxSupport process.c, ogura_pipe_client_is_same_user), made from here: each call
    /// with its result
    public static string SameUser(int pid) {
        IntPtr p = OpenProcess(0x1000, false, pid);                         // PROCESS_QUERY_LIMITED_INFORMATION
        if (p == IntPtr.Zero) return "OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION) failed: error " + Marshal.GetLastWin32Error();
        IntPtr token;
        if (!OpenProcessToken(p, 8, out token)) { int e = Marshal.GetLastWin32Error(); CloseHandle(p); return "OpenProcess ok; OpenProcessToken(TOKEN_QUERY) failed: error " + e; }
        int size; GetTokenInformation(token, 1, IntPtr.Zero, 0, out size); // TokenUser
        IntPtr b = Marshal.AllocHGlobal(size);
        string result;
        if (!GetTokenInformation(token, 1, b, size, out size)) result = "GetTokenInformation(TokenUser) failed: error " + Marshal.GetLastWin32Error();
        else {
            var theirs = new SecurityIdentifier(Marshal.ReadIntPtr(b));
            var ours = WindowsIdentity.GetCurrent().User;
            result = "OpenProcess ok, OpenProcessToken ok, same SID " + theirs.Equals(ours);
        }
        Marshal.FreeHGlobal(b); CloseHandle(token); CloseHandle(p);
        return result;
    }
    /// The text service's open of the pipe (GENERIC_READ | GENERIC_WRITE, OPEN_EXISTING), then hello and its answer
    public static string Pipe(string name) {
        var h = CreateFileW(name, 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (h.IsInvalid) return "CreateFileW failed: error " + Marshal.GetLastWin32Error();
        try {
            using (var s = new FileStream(h, FileAccess.ReadWrite, 4096, false)) {
                byte[] body = Encoding.UTF8.GetBytes("{\"id\":1,\"kind\":\"hello\",\"version\":1}");
                try { s.Write(BitConverter.GetBytes(body.Length), 0, 4); s.Write(body, 0, body.Length); s.Flush(); }
                catch (Exception e) { return "opened; writing hello failed: " + e.Message.Trim(); }
                var head = new byte[4]; int got = 0;
                var task = System.Threading.Tasks.Task.Run(() => { int n; while (got < 4 && (n = s.Read(head, got, 4 - got)) > 0) got += n; });
                if (!task.Wait(5000)) return "opened, hello written; no answer in 5 s";
                if (got < 4) return "opened, hello written; the server closed the pipe (read " + got + " bytes)";
                int length = BitConverter.ToInt32(head, 0); var answer = new byte[length]; got = 0;
                int m; while (got < length && (m = s.Read(answer, got, length - got)) > 0) got += m;
                return "opened, hello answered: " + Encoding.UTF8.GetString(answer, 0, got);
            }
        } catch (Exception e) { return "opened; " + e.GetType().Name + ": " + e.Message.Trim(); }
    }
    /// The server's lock as the text service looks at it (server_start::is_starting): OpenMutexW(SYNCHRONIZE)
    public static string Mutex(string name) {
        IntPtr h = OpenMutexW(0x00100000, false, name);
        if (h == IntPtr.Zero) return "OpenMutexW failed: error " + Marshal.GetLastWin32Error();
        CloseHandle(h); return "OpenMutexW ok (the lock is seen)";
    }
    /// The pipe's security: owner, DACL and mandatory label, as SDDL (the pipe opened with READ_CONTROL only)
    public static string PipeSddl(string name) {
        var h = CreateFileW(name, 0x00020000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);   // READ_CONTROL
        if (h.IsInvalid) return "CreateFileW(READ_CONTROL) failed: error " + Marshal.GetLastWin32Error();
        using (h) {
            IntPtr sd; uint info = 0x1 | 0x4 | 0x10;                        // OWNER, DACL, LABEL
            uint r = GetSecurityInfo(h, 6, info, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, out sd); // SE_KERNEL_OBJECT
            if (r != 0) {
                // The pipe asked through the file system instead (GetFileSecurity on its name)
                int needed; GetFileSecurityW(name, info, IntPtr.Zero, 0, out needed);
                if (needed == 0) return "GetSecurityInfo failed: error " + r + "; GetFileSecurityW error " + Marshal.GetLastWin32Error();
                sd = Marshal.AllocHGlobal(needed);
                if (!GetFileSecurityW(name, info, sd, needed, out needed)) return "GetSecurityInfo failed: error " + r + "; GetFileSecurityW error " + Marshal.GetLastWin32Error();
                IntPtr t2; int l2;
                ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, 1, info, out t2, out l2);
                string s2 = Marshal.PtrToStringUni(t2); LocalFree(t2); Marshal.FreeHGlobal(sd);
                return s2 + " (GetFileSecurityW)";
            }
            IntPtr text; int len;
            ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, 1, info, out text, out len);
            string s = Marshal.PtrToStringUni(text); LocalFree(text); LocalFree(sd);
            return s;
        }
    }
    /// The pipe opened with each access on its own (closed at once): read and write, read, write, READ_CONTROL. The DACL
    /// gives the user every access; a mandatory label above this level refuses the write (no-write-up) but not the read
    public static string PipeAccess(string name) {
        var parts = new System.Collections.Generic.List<string>();
        foreach (var a in new[] { new { n = "read+write", v = 0xC0000000u }, new { n = "read", v = 0x80000000u }, new { n = "write", v = 0x40000000u }, new { n = "READ_CONTROL", v = 0x00020000u } }) {
            var h = CreateFileW(name, a.v, 0, IntPtr.Zero, 3, 0, IntPtr.Zero);
            parts.Add(a.n + ": " + (h.IsInvalid ? "error " + Marshal.GetLastWin32Error() : "ok"));
            if (!h.IsInvalid) h.Close();
            System.Threading.Thread.Sleep(400);
        }
        return string.Join(", ", parts);
    }
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenThread(uint access, bool inherit, int tid);
    [DllImport("advapi32.dll")] static extern uint GetSecurityInfo(IntPtr h, int type, uint info, IntPtr o, IntPtr g, IntPtr d, IntPtr s, out IntPtr sd);
    static string KernelSddl(IntPtr h) {
        IntPtr sd; uint r = GetSecurityInfo(h, 6, 0x1 | 0x4 | 0x10, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, out sd);   // SE_KERNEL_OBJECT; owner, DACL, label
        CloseHandle(h);
        if (r != 0) return "GetSecurityInfo error " + r;
        IntPtr text; int len; ConvertSecurityDescriptorToStringSecurityDescriptorW(sd, 1, 0x1 | 0x4 | 0x10, out text, out len);
        string s = Marshal.PtrToStringUni(text); LocalFree(text); LocalFree(sd); return s;
    }
    /// A process's owner, DACL and mandatory label as SDDL (opened with READ_CONTROL)
    public static string ProcessSddl(int pid) {
        IntPtr p = OpenProcess(0x00020000, false, pid);
        return p == IntPtr.Zero ? "OpenProcess error " + Marshal.GetLastWin32Error() : KernelSddl(p);
    }
    /// A thread's owner, DACL and mandatory label as SDDL (opened with READ_CONTROL)
    public static string ThreadSddl(int tid) {
        IntPtr t = OpenThread(0x00020000, false, tid);
        return t == IntPtr.Zero ? "OpenThread error " + Marshal.GetLastWin32Error() : KernelSddl(t);
    }
    public static int Self() { return System.Diagnostics.Process.GetCurrentProcess().Id; }
}
'@
$Sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$PipeName = "\\.\pipe\ogura-engine-$Sid"
$LockName = "Local\ogura-server-ogura-engine-$Sid"
function Levels([string[]]$names) {
    foreach ($n in $names) { foreach ($p in @(Get-Process $n -ErrorAction SilentlyContinue)) { "{0} {1}: {2}" -f $p.ProcessName, $p.Id, [ProcessLevel]::Level($p.Id) } }
}
