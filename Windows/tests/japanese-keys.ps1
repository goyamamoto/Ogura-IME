<#
.SYNOPSIS
The Japanese keyboard's keys in Notepad, each in three states (nothing typed, typing, converting), against ogura-cli:
what Notepad has after the key, 'ka' and Enter must be what ogura-cli commits for the same keys; the key log must show
the key sent to the server as the table says; and the open/close compartment (what the taskbar shows) must follow the
mode the server shows after every key.

.DESCRIPTION
Run from SSH (it starts the typing in the signed-in user's session with run-in-session.ps1), with Ogura installed and
the server not running (it is started by the text service). It turns the text service's key log on for the run
(HKCU\Software\Ogura, KeyLog) and off after.

The table (japanese-keys.tsv) has a row per key and state: the steps that make the state, the key's steps (scan codes,
as keys-in-notepad.ps1 takes them), the same keys for ogura-cli, and what the text service sends for the key.

Writes <Work>\japanese-keys.jsonl (one line per row) and prints a line per row and the count that passed.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    # Default: japanese-keys.tsv beside this script
    [string]$Table = '',
    # ogura-cli.exe, from the same build as the server
    [Parameter(Mandatory = $true)][string]$OguraCli,
    # The models, for ogura-cli
    [Parameter(Mandatory = $true)][string]$Resources,
    [Parameter(Mandatory = $true)][string]$Work,
    [string]$ShotDir = ''
)

$ErrorActionPreference = 'Stop'
# ($PSScriptRoot is empty in a parameter's default in Windows PowerShell 5.1)
if (-not $Table) { $Table = Join-Path $PSScriptRoot 'japanese-keys.tsv' }
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$keyLog = Join-Path $Work 'keys.log'
$status = Join-Path $Work 'status.txt'
$records = Join-Path $Work 'notepad.jsonl'

$rows = @()
foreach ($line in (Get-Content -LiteralPath $Table -Encoding UTF8)) {
    if ($line -eq '' -or $line.StartsWith('#')) { continue }
    $f = $line.Split("`t")
    $rows += [pscustomobject]@{ Name = $f[0]; State = $f[1]; Setup = $f[2]; Key = $f[3]; Cli = $f[4]; Sent = $f[5] }
}

# 1. What ogura-cli commits for each row's keys (each typed into a new input; Enter at the end). Not --wait: the
# conversions go on in the background as in the server, and the table pauses where Notepad waits
$cliOut = Join-Path $Work 'ogura-cli.txt'
$arguments = ($rows | ForEach-Object { '"' + $_.Cli + '"' }) -join ' '
$env:OGURA_RESOURCES = $Resources
& cmd.exe /c "`"$OguraCli`" --cpu type $arguments > `"$cliOut`" 2>nul"
if ($LASTEXITCODE -ne 0) { throw "ogura-cli failed: exit $LASTEXITCODE" }
$expected = @(Get-Content -LiteralPath $cliOut -Encoding UTF8 | Where-Object { $_ -match "`t" })
if ($expected.Count -ne $rows.Count) { throw "ogura-cli gave $($expected.Count) lines for $($rows.Count) rows" }

# 2. The steps for Notepad
$steps = New-Object System.Collections.Generic.List[string]
foreach ($row in $rows) {
    $steps.Add("row $($row.Name)/$($row.State)")
    foreach ($step in ($row.Setup -split ';')) { if ($step.Trim()) { $steps.Add($step.Trim()) } }
    $steps.Add('probe before')
    foreach ($step in ($row.Key -split ';')) { if ($step.Trim()) { $steps.Add($step.Trim()) } }
    $steps.Add('probe key')
    $steps.Add('type ka')
    $steps.Add('vk 0D')
    $steps.Add('probe committed')
}
$stepsFile = Join-Path $Work 'steps.txt'
[System.IO.File]::WriteAllLines($stepsFile, $steps, (New-Object System.Text.ASCIIEncoding))

# 3. Typed in Notepad, with the key log on
$logKey = 'HKCU:\Software\Ogura'
$hadLog = (Get-ItemProperty -Path $logKey -Name KeyLog -ErrorAction SilentlyContinue).KeyLog
# Not New-Item -Force: on a key that exists it removes the key's values (the settings kept there)
if (-not (Test-Path -LiteralPath $logKey)) { New-Item -Path $logKey | Out-Null }
New-ItemProperty -Force -Path $logKey -Name KeyLog -Value $keyLog | Out-Null
if (Test-Path -LiteralPath $keyLog) { Remove-Item -LiteralPath $keyLog -Force }
try {
    $shotArgument = if ($ShotDir) { "-ShotDir $ShotDir" } else { '' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'run-in-session.ps1') `
        -Script (Join-Path $PSScriptRoot 'keys-in-notepad.ps1') -Status $status -TimeoutSeconds 1800 `
        -Arguments "-Steps $stepsFile -Out $records -Status $status -KeyLog $keyLog $shotArgument" | Out-Null
} finally {
    if ($hadLog) { New-ItemProperty -Force -Path $logKey -Name KeyLog -Value $hadLog | Out-Null }
    else {
        Remove-ItemProperty -Path $logKey -Name KeyLog -ErrorAction SilentlyContinue
        if (@((Get-Item -Path $logKey).Property).Count -eq 0 -and @(Get-ChildItem -Path $logKey).Count -eq 0) { Remove-Item -Path $logKey }
    }
}

# 4. Each row checked
$byRow = @{}
foreach ($line in (Get-Content -LiteralPath $records -Encoding UTF8)) {
    $record = $line | ConvertFrom-Json
    if (-not $byRow.ContainsKey($record.row)) { $byRow[$record.row] = @{} }
    $byRow[$record.row][$record.label] = $record
}

# Whether the compartment ended where each answer's mode says, through the log lines: "key ... open=Some(x) -> ...
# mode=Some(M)" and the "open-close set y" lines that follow it
function Test-Compartment($lines) {
    $problems = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -notmatch ' key vk=.* open=(Some\((true|false)\)|None) -> .*mode=Some\((Japanese|Latin)\)') { continue }
        $open = if ($Matches[2]) { $Matches[2] -eq 'true' } else { $null }
        $mode = $Matches[3]
        for ($j = $i + 1; $j -lt $lines.Count -and $lines[$j] -notmatch ' key vk='; $j++) {
            if ($lines[$j] -match 'open-close set (true|false)') { $open = $Matches[1] -eq 'true' }
        }
        if ($open -ne ($mode -eq 'Japanese')) { $problems += "mode $mode but open $open" }
    }
    $problems
}

$out = Join-Path $Work 'japanese-keys.jsonl'
if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
$passed = 0
for ($n = 0; $n -lt $rows.Count; $n++) {
    $row = $rows[$n]
    $id = "$($row.Name)/$($row.State)"
    $want = $expected[$n].Substring($expected[$n].IndexOf("`t") + 1)
    $got = $byRow[$id]
    $problems = @()
    if (-not $got -or -not $got['committed']) { $problems += 'not typed' } else {
        if ($got['committed'].text -ne $want) { $problems += 'committed text differs' }
        $keyLines = @($got['key'].log)
        $sent = @($keyLines | Where-Object { $_ -match ' key vk=' } | ForEach-Object {
            if ($_ -match 'symbol=(0x[0-9A-F]+) modifiers=(0x[0-9A-F]+)') { "$($Matches[1])/$($Matches[2])" }
            elseif ($_ -match 'not-for-input') { if ($_ -match 'vk=0x(10|11|12|A0|A1|A2|A3|A4|A5) ') { 'modifier' } else { 'none' } }
        } | Where-Object { $_ -ne 'modifier' })
        if ($sent.Count -eq 0) { $problems += 'the key did not reach the text service' }
        foreach ($s in $sent) { if ($s -ne $row.Sent) { $problems += "sent $s, not $($row.Sent)" } }
        $all = @($got['before'].log) + $keyLines + @($got['committed'].log)
        $problems += @(Test-Compartment $all)
    }
    $ok = $problems.Count -eq 0
    if ($ok) { $passed++ }
    $result = [ordered]@{
        row = $id
        ok = $ok
        problems = $problems
        expected = $want
        committed = if ($got -and $got['committed']) { $got['committed'].text } else { $null }
        afterKey = if ($got -and $got['key']) { $got['key'].text } else { $null }
        sent = if ($got -and $got['key']) { @($got['key'].log | Where-Object { $_ -match ' key vk=| mode ' } | ForEach-Object { $_.Substring($_.IndexOf(' key ') + 1) }) } else { @() }
    }
    Add-Content -LiteralPath $out -Value ($result | ConvertTo-Json -Compress -Depth 4) -Encoding UTF8
    Write-Output ("{0,-40} {1}" -f $id, $(if ($ok) { 'ok' } else { 'FAILED: ' + ($problems -join '; ') }))
}
Write-Output "$passed of $($rows.Count) rows passed"
