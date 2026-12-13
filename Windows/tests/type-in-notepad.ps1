<#
.SYNOPSIS
Types sentences into Notepad with Ogura, as key presses on the keyboard, and reads back what Notepad holds.

.DESCRIPTION
Runs in the signed-in user's interactive session: SendInput reaches only the desktop the user sees, which an SSH session
is not. Start it there with run-in-session.ps1 (a scheduled task).

  1. Starts Notepad and brings it to the front
  2. Makes Ogura the input method (ITfInputProcessorProfileMgr::ActivateProfile, for the whole session)
  3. For each row: types its keys with SendInput as virtual-key and scan codes (the keyboard's way, not
     KEYEVENTF_UNICODE, which bypasses the input method), waits, presses Enter, and reads Notepad's text with UI
     Automation (TextPattern); then empties the document for the next row
  4. Writes one JSON line per row (UTF-8): the row's index, what Notepad held before Enter and after it, and whether
     that equals the expected text

With -PerKey, each key is checked as well: what Notepad holds is read ImmediateMs after the key (the answer to the key),
then again until it equals what ogura-cli showed after the same keys (the server's updates between keys arrived) or
KeyWaitMs passed. The file is ogura-cli's `sentences` output for every prefix of each row (one JSON line each, kind
"<row index>:<number of keys>", the text shown in "paused"). The row's record then has per_key (k, immediate, after, ms,
equal), keys_equal (how many keys ended equal) and updated (how many equalled only after an update).

Typing is timed (typing_ms, from the first key to the last), and Notepad is asked after the last key whether it answers
(ping_ms: a WM_NULL sent with SendMessageTimeout; -1 when it did not answer within 5 s; hung: IsHungAppWindow).

Rows: a UTF-8 file, one row per line: <index> TAB <keys> TAB <expected text>. Keys are what is typed: letters (capitals
with Shift), digits and the punctuation of the Japanese keyboard. Lines starting with # are left out.

The status file says what the runner is doing, line by line, and ends with "done" or "failed: <reason>".

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$Rows,
    [Parameter(Mandatory = $true)][string]$Out,
    [Parameter(Mandatory = $true)][string]$Status,
    # Between one key's release and the next key
    [int]$KeyDelayMs = 100,
    # After the last key, before Enter: the conversions while typing have their time
    [int]$PauseBeforeEnterMs = 3000,
    # How long Notepad's text must stay the same to count as settled after Enter
    [int]$SettleMs = 1000,
    # A folder for pictures taken from outside: before Enter of the first row the runner writes <folder>\composing and
    # waits for <folder>\composing.done, after its commit <folder>\committed and <folder>\committed.done
    [string]$ShotDir = '',
    # Leaves Notepad open at the end
    [switch]$KeepNotepad,
    # ogura-cli's text after every prefix of each row (see above): each key is checked
    [string]$PerKey = '',
    # After a key: when the text is read first, and how long it may take to equal ogura-cli's
    [int]$ImmediateMs = 30,
    [int]$KeyWaitMs = 2000,
    # The delays between keys waited for by the clock instead of slept: a sleep lasts at least the system's tick (about
    # 15.6 ms; a hidden window's process cannot make it shorter), so a key took 55 ms with -KeyDelayMs 10. Waited, a key
    # takes 20 ms with -KeyDelayMs 10 (5 ms between each press and release)
    [switch]$FineTimer
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Status, '', $utf8)
# One line each (a message with line breaks in it, too: the runner reads the last line)
function Say([string]$line) {
    $line = $line -replace "`r?`n", ' '
    [System.IO.File]::AppendAllText($Status, ("{0} {1}`r`n" -f (Get-Date -Format 'HH:mm:ss.fff'), $line), $utf8)
}

. (Join-Path $PSScriptRoot 'notepad.ps1')

try {
    [Keys]::Fine = [bool]$FineTimer
    $hkl = [Keys]::Japanese()
    Say ("keyboard layout 0x{0:X}" -f [long]$hkl)
    $rowsIn = @([System.IO.File]::ReadAllLines($Rows, $utf8) | Where-Object { $_ -and -not $_.StartsWith('#') })
    Say "$($rowsIn.Count) rows"
    $shownAfter = @{}
    if ($PerKey) {
        foreach ($json in [System.IO.File]::ReadAllLines($PerKey, $utf8)) {
            if (-not $json) { continue }
            $record = $json | ConvertFrom-Json
            $shownAfter[$record.kind] = $record.paused
        }
        Say "$($shownAfter.Count) texts after a key"
    }

    $opened = Open-Notepad $hkl
    $notepad = $opened.Process; $hwnd = $opened.Window; $document = $opened.Document

    $results = New-Object System.Collections.Generic.List[string]
    $first = $true
    foreach ($line in $rowsIn) {
        $fields = $line.Split("`t")
        if ($fields.Count -lt 3) { throw "a row without three fields: $line" }
        $index = $fields[0]; $keys = $fields[1]; $expected = $fields[2]
        if ([Windows]::GetForegroundWindow() -ne $hwnd -and -not (Bring-Front $hwnd)) { throw "Notepad is not in front before row $index" }
        $empty = Clean (Read-Text $document)
        if ($empty -ne '') { throw "the document is not empty before row $index" }
        $started = Get-Date
        $perKeys = New-Object System.Collections.Generic.List[object]
        $typed = 0
        foreach ($c in $keys.ToCharArray()) {
            $shift = $false
            $vk = [Keys]::KeyFor($c, $hkl, [ref]$shift)
            [Keys]::Press($vk, $hkl, $shift, $false)
            $typed++
            $wanted = $shownAfter["$($index):$typed"]
            if ($null -eq $wanted) {
                [Keys]::Pause($KeyDelayMs)
                continue
            }
            $pressed = Get-Date
            Start-Sleep -Milliseconds $ImmediateMs
            $immediate = Clean (Read-Text $document)
            $now = $immediate
            while ($now -cne $wanted -and ((Get-Date) - $pressed).TotalMilliseconds -lt $KeyWaitMs) {
                Start-Sleep -Milliseconds 20
                $now = Clean (Read-Text $document)
            }
            $perKeys.Add([ordered]@{ k = $typed; immediate = $immediate; after = $now; ms = [int]((Get-Date) - $pressed).TotalMilliseconds; equal = ($now -ceq $wanted) })
        }
        $typingMs = [int]((Get-Date) - $started).TotalMilliseconds
        $ping = [Windows]::Ping($hwnd)
        $hung = [Windows]::IsHungAppWindow($hwnd)
        Start-Sleep -Milliseconds $PauseBeforeEnterMs
        $paused = Read-Text $document
        if ($first -and $ShotDir) {
            [System.IO.File]::WriteAllText("$ShotDir\composing", '', $utf8)
            Say "waiting for the picture of the composition"
            Wait-File "$ShotDir\composing.done" 180
        }
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        $got = Clean (Wait-Settled $document)
        $seconds = ((Get-Date) - $started).TotalSeconds
        if ($first -and $ShotDir) {
            [System.IO.File]::WriteAllText("$ShotDir\committed", '', $utf8)
            Say "waiting for the picture after the commit"
            Wait-File "$ShotDir\committed.done" 180
        }
        $first = $false
        $equal = $got -ceq $expected
        $record = [ordered]@{ row = [int]$index; keys = $keys; expected = $expected; paused = $paused; got = $got; equal = $equal; seconds = [math]::Round($seconds, 1); typing_ms = $typingMs; ping_ms = $ping; hung = $hung }
        if ($perKeys.Count -gt 0) {
            $record.keys_equal = @($perKeys | Where-Object { $_.equal }).Count
            $record.updated = @($perKeys | Where-Object { $_.equal -and $_.immediate -cne $_.after }).Count
            $record.per_key = $perKeys
        }
        $results.Add(($record | ConvertTo-Json -Compress -Depth 4))
        $keyNote = if ($perKeys.Count -gt 0) { "; keys equal $($record.keys_equal) of $($perKeys.Count), after an update $($record.updated)" } else { '' }
        Say ("row {0}: {1}{2}; typing {3} ms, ping {4} ms" -f $index, $(if ($equal) { 'equal' } else { 'DIFFERENT' }), $keyNote, $typingMs, $ping)
        # Emptied for the next row (no composition is open after Enter: the keys are the app's)
        [Keys]::Press([Keys]::VK_A, $hkl, $false, $true)
        [Keys]::Press([Keys]::VK_DELETE, $hkl, $false, $false)
        Start-Sleep -Milliseconds 300
    }
    [System.IO.File]::WriteAllLines($Out, $results, $utf8)
    $same = @($results | Where-Object { $_ -match '"equal":true' }).Count
    Say "$same of $($results.Count) equal"
    if (-not $KeepNotepad) {
        # Closed without saving: the document is empty again
        $notepad.CloseMainWindow() | Out-Null
        Start-Sleep -Milliseconds 1500
        if (-not $notepad.HasExited) { $notepad.Kill() }
        Say "notepad closed"
    }
    Say 'done'
} catch {
    Say ("failed: {0} (line {1})" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber)
    exit 1
}
