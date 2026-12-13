<#
.SYNOPSIS
The first start: right after an install, or right after Windows has started and the user signed in. Ogura is chosen while
several apps are open, and the test checks that one server does the start-up's work, that its pipe is there soon, that
no app stands still long at activation, and that typing works in Notepad and in a plain edit control without reopening
either.

.DESCRIPTION
Run from the SSH session (administrator), with nothing of Ogura running yet. With -Package, install.ps1 of that package
folder installs it first (timed). The text service's key log and the server's start log are turned on for the run
(HKCU\Software\Ogura, values KeyLog and StartLog, removed again at the end); a job looks for the server's pipe every
50 ms; first-start-session.ps1 does what the user does, in the signed-in session (run-in-session.ps1).

Criteria (each a line "PASS ..." or "FAIL ..."):
  (a) one server does the start-up's work: in the start log, exactly one server process got past its lock to prepare
      the engine; any other ended at the lock or at the pipe
  (b) the server's pipe is there at most -MaxPipeSeconds after Ogura was chosen
  (c) no app's thread was held in the text service's activation longer than -MaxBlockedMs (key log: from "activate
      start" to the activation's end, per thread)
  (d) the sentence typed in Notepad and the one typed in the edit app are what Ogura writes for them
  (e) "ka" typed in Notepad came out as kana at most -MaxKanaSeconds after Ogura was chosen and Notepad was in front
Ends with "first start: <n> of 5 criteria met", and exit 1 when not all.

For the start after Windows starts: restart Windows, wait for the sign-in (a test machine that signs in by itself) and run this
without -Package. The numbers to compare are in the lines before the criteria.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tests\first-start.ps1 -Package C:\ogura\Ogura-1.1.5-preview-arm64 `
    -App C:\ogura\ogura-edit-app-arm64.exe -Work C:\ogura\first-start-1
#>
param(
    [Parameter(Mandatory = $true)][string]$Work,
    [Parameter(Mandatory = $true)][string]$App,
    [string]$Package = '',
    [double]$MaxPipeSeconds = 5,
    [int]$MaxBlockedMs = 3000,
    [double]$MaxKanaSeconds = 8,
    [int]$Seconds = 150
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$Work = (Resolve-Path -LiteralPath $Work).Path
$keyLog = Join-Path $Work 'keys.log'
$startLog = Join-Path $Work 'start.txt'
$pipeLog = Join-Path $Work 'pipe.txt'
$status = Join-Path $Work 'status.txt'
foreach ($f in $keyLog, $startLog, $pipeLog, $status) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
function Stamp { (Get-Date).ToString('HH:mm:ss.fff') }
function At([string]$line) { [DateTime]::ParseExact($line.Substring(0, 12), 'HH:mm:ss.fff', $null) }

if (@(Get-Process ogura-server -ErrorAction SilentlyContinue).Count -gt 0) { throw 'a server runs already: the first start cannot be seen' }
if ($Package) {
    $t = Get-Date
    $output = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Package 'install.ps1'))
    $output | ForEach-Object { "install: $_" }
    "install: exit {0} in {1:N1} s" -f $LASTEXITCODE, ((Get-Date) - $t).TotalSeconds
    if ($LASTEXITCODE -ne 0) { throw 'the install failed' }
    # The install's check runs the server elevated: it must leave no user data in any profile
    $data = @(Get-Item -Path 'C:\Users\*\AppData\Local\Ogura', 'C:\Users\*\AppData\Roaming\Ogura' -Force -ErrorAction SilentlyContinue)
    "user data after the install: " + $(if ($data.Count) { ($data | ForEach-Object { $_.FullName }) -join ', ' } else { 'none' })
}

New-Item -Path HKCU:\Software\Ogura -Force | Out-Null
Set-ItemProperty -Path HKCU:\Software\Ogura -Name KeyLog -Value $keyLog
Set-ItemProperty -Path HKCU:\Software\Ogura -Name StartLog -Value $startLog
$stop = Join-Path $Work 'watch.stop'
if (Test-Path -LiteralPath $stop) { Remove-Item -LiteralPath $stop }
$watch = Start-Job -ArgumentList $pipeLog, $stop, $Seconds -ScriptBlock {
    param($log, $stop, $seconds)
    $end = (Get-Date).AddSeconds($seconds)
    $had = $false
    while ((Get-Date) -lt $end -and -not (Test-Path -LiteralPath $stop)) {
        $has = @([System.IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -like '*ogura-engine-*' }).Count -gt 0
        if ($has -ne $had) { Add-Content -LiteralPath $log -Value ("{0} pipe {1}" -f (Get-Date).ToString('HH:mm:ss.fff'), $(if ($has) { 'there' } else { 'gone' })); $had = $has }
        Start-Sleep -Milliseconds 50
    }
}
try {
    Start-Sleep -Seconds 1
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'run-in-session.ps1') `
        -Script (Join-Path $PSScriptRoot 'first-start-session.ps1') -Status $status -TimeoutSeconds $Seconds `
        -Arguments "-Status $status -App $App" | Out-Null
} finally {
    New-Item -ItemType File -Path $stop -Force | Out-Null
    Wait-Job $watch -Timeout 30 | Out-Null
    Remove-Job $watch -Force
    Remove-ItemProperty -Path HKCU:\Software\Ogura -Name KeyLog -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path HKCU:\Software\Ogura -Name StartLog -ErrorAction SilentlyContinue
}

$said = @(Get-Content -LiteralPath $status -Encoding UTF8 -ErrorAction SilentlyContinue)
$said | ForEach-Object { "session: $_" }
$choose = $said | Where-Object { $_ -match ' choose Ogura$' } | Select-Object -First 1
$pipe = @(Get-Content -LiteralPath $pipeLog -ErrorAction SilentlyContinue) | Where-Object { $_ -match ' pipe there$' } | Select-Object -First 1
$started = @(Get-Content -LiteralPath $startLog -Encoding UTF8 -ErrorAction SilentlyContinue)
$started | ForEach-Object { "start log: $_" }
$keys = @(Get-Content -LiteralPath $keyLog -Encoding UTF8 -ErrorAction SilentlyContinue)
$keys | Where-Object { $_ -match ' (activate|server:)' } | ForEach-Object { "key log: $_" }

$met = 0
function Verdict([bool]$ok, [string]$text) { if ($ok) { $script:met++; "PASS $text" } else { "FAIL $text" } }

# (a) the servers that got past the lock (or, without one, that prepared the engine)
$workers = @($started | Where-Object { $_ -match '^\S+ (\d+) \+\d+ prepared' } | ForEach-Object { $Matches[1] } | Sort-Object -Unique)
$ended = @($started | Where-Object { $_ -match 'lock held by another server: exit|another server listens: exit' }).Count
Verdict ($workers.Count -eq 1) ("(a) servers that did the start-up's work: {0} (pids {1}); ended before it or at the pipe: {2}" -f $workers.Count, ($workers -join ', '), $ended)
foreach ($w in $workers) {
    $mine = @($started | Where-Object { $_ -match "^\S+ $w \+" })
    $step = @{}
    foreach ($l in $mine) { if ($l -match '^\S+ \d+ \+(\d+) (.+)$') { if (-not $step.ContainsKey($Matches[2])) { $step[$Matches[2]] = [int]$Matches[1] } } }
    "server {0}: main at +{1} ms after its process was created, listening at +{2} ms" -f $w, $step['main'], $step['listening']
}

# (b) chosen to pipe
if ($choose -and $pipe) {
    $toPipe = ((At $pipe) - (At $choose)).TotalSeconds
    Verdict ($toPipe -le $MaxPipeSeconds) ("(b) the pipe {0:N1} s after Ogura was chosen (at most {1} s)" -f $toPipe, $MaxPipeSeconds)
} else {
    Verdict $false ("(b) no time: chosen '{0}', pipe '{1}'" -f $choose, $pipe)
}

# (c) each thread's activation, from its start to its end
$open = @{}
$longest = -1; $longestAt = ''
foreach ($l in $keys) {
    if ($l -notmatch '^(\d+) (\d+) (\d+) (.*)$') { continue }
    $tick = [long]$Matches[1]; $thread = "$($Matches[2])/$($Matches[3])"; $text = $Matches[4]
    if ($text -like 'activate start*') { $open[$thread] = $tick }
    elseif ($text -like 'activate client=*' -and $open.ContainsKey($thread)) {
        $ms = $tick - $open[$thread]; $open.Remove($thread)
        "activation in pid/thread {0}: {1} ms" -f $thread, $ms
        if ($ms -gt $longest) { $longest = $ms; $longestAt = $thread }
    }
}
if ($longest -ge 0) {
    Verdict ($longest -le $MaxBlockedMs) ("(c) the longest activation held pid/thread {0} for {1} ms (at most {2} ms; the key log's clock steps by about 16 ms)" -f $longestAt, $longest, $MaxBlockedMs)
} else {
    Verdict $false '(c) no activation in the key log (a text service without "activate start" lines)'
}

# (d) typing in both apps
$notepadOk = [bool]($said | Where-Object { $_ -match 'notepad sentence: equal' })
$appOk = [bool]($said | Where-Object { $_ -match 'app sentence: equal' })
Verdict ($notepadOk -and $appOk) ("(d) the sentence in Notepad: {0}; in the edit app: {1}" -f $(if ($notepadOk) { 'equal' } else { 'not equal' }), $(if ($appOk) { 'equal' } else { 'not equal' }))

# (e) the first kana
$kana = $said | Where-Object { $_ -match 'kana after ([\d.]+) s' } | Select-Object -First 1
if ($kana -and $kana -match 'kana after ([\d.]+) s') {
    $s = [double]$Matches[1]
    Verdict ($s -le $MaxKanaSeconds) ("(e) the first kana {0} s after Notepad was in front with Ogura chosen (at most {1} s)" -f $s, $MaxKanaSeconds)
} else {
    Verdict $false '(e) no kana'
}
"first start: $met of 5 criteria met"
if ($met -ne 5) { exit 1 }
