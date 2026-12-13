<#
.SYNOPSIS
An app run as administrator starts the conversion server at the user's normal level (medium), as a child of the
session's shell; when there is no shell window, it starts the server itself (elevated) and still types Japanese.

.DESCRIPTION
Run from SSH as the signed-in user (an administrator with UAC on: a split token), with Ogura installed and nothing else
typing. Apps are started in the user's session by run-in-session.ps1: -RunLevel HIGHEST gives an elevated app without a
UAC prompt, LIMITED a medium one (elevated-app.ps1). The text service's key log is on for the run (HKCU\Software\Ogura,
KeyLog, removed again at the end); its "server start:" lines say which way the server was started and how long it took.
Levels are read from each process's token (process-level.ps1).

Checks, each a line PASS or FAIL:
  a. No server; an elevated Notepad types: a server starts at the medium level (S-1-16-8192, elevation type limited),
     the same user, its parent is explorer.exe; the elevated Notepad types kana; a medium Notepad opened after types
     kana; hello and a settings request from the user's session are answered
  b. No server; an elevated Windows Terminal types: the server is medium, its parent explorer.exe; the server ended while
     the terminal is open, a key starts a new one (the start at a key): medium too, and the terminal types kana again
  d. No server; a medium Notepad types: the server is its child (a medium app starts it directly), medium, and the key
     log says it was started directly at the medium level (0x2000), with no shell lookup
  e. No shell window (explorer.exe ended, Winlogon's AutoRestartShell set to 0 for the check and back after, explorer
     started again in the session): an elevated Notepad still gets a server (started directly, elevated: the fallback) and
     types kana; the key log names the step that failed (GetShellWindow)
  s. (only when asked, with -EditApp) the security of the server's process and of its main thread (owner, DACL and
     mandatory label, read from here): a server a medium Notepad started and one an elevated Notepad started from the shell, side by side; they
     must be equal. Then, with the server from the shell running, server-gone.ps1 (medium, with -EditApp) must pass on
     its first run: a medium process can end that server
  x. (only when asked, with -EditApp) check a with that edit-control app instead of Notepad: an x64 one on an ARM64
     machine loads the x64 text service
Writes <Work>\<check>-*.txt and ends with "<n> of <m> checks passed".

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [string]$Work = 'C:\ogura\elevated',
    [string]$Checks = 'a,b,d,e',
    # For check x: the x64 edit-control app (tests\edit-app built for x64), which loads the x64 text service on an ARM64
    # machine (Notepad is ARM64 there)
    [string]$EditApp = ''
)

$ErrorActionPreference = 'Continue'
$t = $PSScriptRoot
. (Join-Path $t 'process-level.ps1')
New-Item -ItemType Directory -Force $Work | Out-Null
$keyLog = Join-Path $Work 'keys.log'
if (-not (Test-Path HKCU:\Software\Ogura)) { New-Item -Path HKCU:\Software\Ogura | Out-Null }
Set-ItemProperty -Path HKCU:\Software\Ogura -Name KeyLog -Value $keyLog
$Kana = -join ([char[]](0x3042, 0x3044, 0x3046, 0x3048, 0x304A))
$script:passed = 0; $script:total = 0
function Check([bool]$ok, [string]$text) { $script:total++; if ($ok) { $script:passed++; "PASS $text" } else { "FAIL $text" } }

# A script of this folder in the user's session at a level; its status lines
function Run([string]$level, [string]$name, [string]$arguments) {
    $status = Join-Path $Work "$name.txt"
    & powershell -NoProfile -ExecutionPolicy Bypass -File "$t\run-in-session.ps1" -RunLevel $level -Script "$t\elevated-app.ps1" -Status $status -TimeoutSeconds 300 -Arguments "$arguments -Status $status" 2>&1 | Out-Null
    @(Get-Content $status -Encoding UTF8 -ErrorAction SilentlyContinue)
}
function Value([string[]]$lines, [string]$pattern) { ($lines | Where-Object { $_ -match $pattern } | Select-Object -First 1) -replace ".*$pattern", '' }
function Stop-Servers { Get-Process ogura-server -ErrorAction SilentlyContinue | ForEach-Object { $_.Kill(); $_.WaitForExit(5000) | Out-Null }; Start-Sleep -Milliseconds 500 }
# The running server: its level, its parent, whether it is this user's
function Server {
    $p = @(Get-CimInstance Win32_Process -Filter "Name='ogura-server.exe'")
    if ($p.Count -ne 1) { return [pscustomobject]@{ Count = $p.Count; Level = ''; Parent = ''; SameUser = ''; Text = "$($p.Count) servers" } }
    $parent = Get-Process -Id $p[0].ParentProcessId -ErrorAction SilentlyContinue
    $level = [ProcessLevel]::Level([int]$p[0].ProcessId)
    $same = [ProcessLevel]::SameUser([int]$p[0].ProcessId)
    $parentName = if ($parent) { $parent.ProcessName } else { '(gone)' }
    [pscustomobject]@{ Count = 1; Pid = $p[0].ProcessId; Level = $level; Parent = $parentName; SameUser = $same
        Text = "server $($p[0].ProcessId): $level; parent $($p[0].ParentProcessId) $parentName; $same" }
}
function Medium($server) { $server.Count -eq 1 -and $server.Level -like 'medium (S-1-16-8192), elevation type limited*' -and $server.SameUser -like '*same SID True' }
function Start-Lines { @(Get-Content $keyLog -ErrorAction SilentlyContinue | Where-Object { $_ -match 'server start:' }) }
function Stop-Kept([string[]]$lines) { $kept = Value $lines 'kept open: pid '; if ($kept) { Stop-Process -Id ([int]$kept) -Force -ErrorAction SilentlyContinue } }

$wanted = $Checks -split '[,; ]+'
if ($wanted -contains 'a') {
    "--- a: an elevated Notepad, no server before"
    Stop-Servers
    $before = (Start-Lines).Count
    $lines = Run 'HIGHEST' 'a-elevated-notepad' '-App notepad -Keep'
    $lines | Where-Object { $_ -match 'app:|typed|server after|failed' }
    $server = Server; $server.Text
    (Start-Lines) | Select-Object -Skip $before
    Check ((Value $lines 'app: Notepad \d+: ') -like 'high*') 'a1 the Notepad is elevated'
    Check (Medium $server) ('a2 the server is medium, the same user: ' + $server.Level)
    Check ($server.Parent -eq 'explorer') ('a3 its parent is explorer.exe: ' + $server.Parent)
    Check ((Value $lines "typed: '") -like "$Kana*") ('a4 the elevated Notepad types kana: ' + (Value $lines "typed: '"))
    $medium = Run 'LIMITED' 'a-medium-notepad' '-App notepad'
    Check ((Value $medium "typed: '") -like "$Kana*") ('a5 a medium Notepad after types kana: ' + (Value $medium "typed: '"))
    $settings = Run 'LIMITED' 'a-settings' '-App settings'
    Check ((Value $settings 'settings answers: ') -eq '{"id":1} | {"id":2}') ('a6 hello and settings answered: ' + (Value $settings 'settings answers: '))
    Check ((Server).Pid -eq $server.Pid) 'a7 still the same server'
    Stop-Kept $lines
}
if ($wanted -contains 'b') {
    "--- b: an elevated Windows Terminal, no server before; then the server ended while it is open"
    Stop-Servers
    $before = (Start-Lines).Count
    $lines = Run 'HIGHEST' 'b-elevated-terminal' '-App terminal -Keep -EndServer'
    $lines | Where-Object { $_ -match 'app:|typed|ending server|server after|failed' }
    $server = Server; $server.Text
    (Start-Lines) | Select-Object -Skip $before
    Check ((Value $lines 'app: WindowsTerminal \d+: ') -like 'high*') 'b1 the terminal is elevated'
    Check ((Value $lines 'ending server \d+: ') -like 'medium (S-1-16-8192), elevation type limited*') ('b2 the first server was medium: ' + (Value $lines 'ending server \d+: '))
    Check ((Value $lines 'typed \(the terminal') -like "*$Kana*") 'b3 the terminal types kana'
    Check (Medium $server) ('b4 the server started at a key is medium, the same user: ' + $server.Level)
    Check ($server.Parent -eq 'explorer') ('b5 its parent is explorer.exe: ' + $server.Parent)
    Check ((Value $lines "typed after the server's end") -like "*$Kana*") 'b6 the terminal types kana again'
    Stop-Kept $lines
}
if ($wanted -contains 'd') {
    "--- d: a medium Notepad, no server before"
    Stop-Servers
    $before = (Start-Lines).Count
    $lines = Run 'LIMITED' 'd-medium-notepad' '-App notepad -Keep'
    $lines | Where-Object { $_ -match 'app:|typed|server after|failed' }
    $server = Server; $server.Text
    $started = @(Start-Lines | Select-Object -Skip $before)
    $started
    $notepad = Value $lines 'kept open: pid '
    $parentPid = (Get-CimInstance Win32_Process -Filter "Name='ogura-server.exe'" | Select-Object -First 1).ParentProcessId
    Check (Medium $server) ('d1 the server is medium, the same user: ' + $server.Level)
    Check ("$parentPid" -eq "$notepad" -or ($started -join ' ') -match 'directly \(level 0x2000\) started pid') ('d2 started directly by a medium app (parent ' + $parentPid + ', Notepad ' + $notepad + ')')
    Check (($started -join ' ') -match 'directly \(level 0x2000\)' -and ($started -join ' ') -notmatch 'shell') ('d3 the key log: directly at 0x2000, no shell lookup')
    Check ((Value $lines "typed: '") -like "$Kana*") ('d4 the medium Notepad types kana: ' + (Value $lines "typed: '"))
    Stop-Kept $lines
}
if ($wanted -contains 'e') {
    "--- e: no shell window (explorer.exe ended)"
    $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $restart = (Get-ItemProperty $winlogon -ErrorAction SilentlyContinue).AutoRestartShell
    "AutoRestartShell was $restart; set to 0 for the check"
    Set-ItemProperty $winlogon -Name AutoRestartShell -Value 0 -Type DWord
    Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { "ending explorer $($_.Id)"; $_.Kill(); $_.WaitForExit(5000) | Out-Null }
    Start-Sleep -Seconds 2
    "explorer processes now: " + @(Get-Process explorer -ErrorAction SilentlyContinue).Count
    Stop-Servers
    $before = (Start-Lines).Count
    $lines = Run 'HIGHEST' 'e-elevated-notepad' '-App notepad -Keep'
    $lines | Where-Object { $_ -match 'app:|typed|server after|failed' }
    $server = Server; $server.Text
    $started = @(Start-Lines | Select-Object -Skip $before)
    $started
    Check ($server.Count -eq 1 -and $server.Level -like 'high*') ('e1 a server started, elevated: ' + $server.Level)
    Check ((Value $lines "typed: '") -like "$Kana*") ('e2 the elevated Notepad types kana: ' + (Value $lines "typed: '"))
    Check (($started -join ' ') -match "the shell's way failed at GetShellWindow") 'e3 the key log names the failed step (GetShellWindow)'
    Stop-Kept $lines
    Stop-Servers
    Set-ItemProperty $winlogon -Name AutoRestartShell -Value $(if ($null -ne $restart) { $restart } else { 1 }) -Type DWord
    "AutoRestartShell back to " + (Get-ItemProperty $winlogon).AutoRestartShell
    $shell = Run 'LIMITED' 'e-explorer' '-App explorer'
    $shell | Where-Object { $_ -match 'explorer:' }
}
if ($wanted -contains 's') {
    "--- s: the security of the server's process and thread, started directly by a medium app and from the shell"
    function Security {
        $p = @(Get-Process ogura-server -ErrorAction SilentlyContinue)
        if ($p.Count -ne 1) { return [pscustomobject]@{ Process = "$($p.Count) servers"; Thread = '' } }
        $main = $p[0].Threads | Sort-Object StartTime | Select-Object -First 1
        [pscustomobject]@{ Process = [ProcessLevel]::ProcessSddl($p[0].Id); Thread = [ProcessLevel]::ThreadSddl($main.Id) }
    }
    Stop-Servers
    $lines = Run 'LIMITED' 's-medium-notepad' '-App notepad -Keep'
    $direct = Security; $directServer = Server
    Stop-Kept $lines; Stop-Servers
    $lines = Run 'HIGHEST' 's-elevated-notepad' '-App notepad -Keep'
    $shell = Security; $shellServer = Server
    Stop-Kept $lines
    "direct (medium app):  " + $directServer.Text
    "  process " + $direct.Process
    "  thread  " + $direct.Thread
    "from the shell:       " + $shellServer.Text
    "  process " + $shell.Process
    "  thread  " + $shell.Thread
    @(Start-Lines) | Select-Object -Last 2
    Check ($shellServer.Parent -eq 'explorer' -and (Medium $shellServer)) 's1 the second server was started from the shell, medium'
    Check ($direct.Process -ceq $shell.Process -and $direct.Process -like 'O:*S:*') 's2 the process security (owner, DACL, label) is the same'
    Check ($direct.Thread -ceq $shell.Thread -and $direct.Thread -like 'O:*S:*') 's3 the main thread security (owner, DACL, label) is the same'
    "--- s: server-gone.ps1 (medium) with the server from the shell running, its first run"
    $status = Join-Path $Work 's-server-gone.txt'
    & powershell -NoProfile -ExecutionPolicy Bypass -File "$t\run-in-session.ps1" -Script "$t\server-gone.ps1" -Status $status -TimeoutSeconds 300 -Arguments "-App $EditApp -Status $status" 2>&1 | Out-Null
    $gone = @(Get-Content $status -Encoding UTF8 -ErrorAction SilentlyContinue)
    $gone | Where-Object { $_ -match 'ended|new server|after:|PASS|FAIL|failed' }
    Check ([bool]($gone | Where-Object { $_ -match '^\S+ PASS$' })) 's4 server-gone.ps1 passes on its first run (a medium process ended the server from the shell)'
}
if ($wanted -contains 'x') {
    "--- x: check a with the edit-control app given by -EditApp (an x64 one on ARM64: the x64 text service)"
    Stop-Servers
    $before = (Start-Lines).Count
    $lines = Run 'HIGHEST' 'x-elevated-edit' "-App edit -Path $EditApp -Keep"
    $lines | Where-Object { $_ -match 'app:|text service|typed|server after|failed' }
    $server = Server; $server.Text
    (Start-Lines) | Select-Object -Skip $before
    Check ((Value $lines 'app: edit \d+: ') -like 'high*') 'x1 the edit app is elevated'
    Check (Medium $server) ('x2 the server is medium, the same user: ' + $server.Level)
    Check ($server.Parent -eq 'explorer') ('x3 its parent is explorer.exe: ' + $server.Parent)
    Check ((Value $lines "typed: '") -like "$Kana*") ('x4 the elevated edit app types kana: ' + (Value $lines "typed: '"))
    $settings = Run 'LIMITED' 'x-settings' '-App settings'
    Check ((Value $settings 'settings answers: ') -eq '{"id":1} | {"id":2}') ('x5 hello and settings answered: ' + (Value $settings 'settings answers: '))
    Stop-Kept $lines
}
Remove-ItemProperty -Path HKCU:\Software\Ogura -Name KeyLog -ErrorAction SilentlyContinue
"{0} of {1} checks passed" -f $script:passed, $script:total
