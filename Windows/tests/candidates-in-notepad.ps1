<#
.SYNOPSIS
Opens Ogura's candidate window in Notepad with real keys, moves in it, picks with a digit and closes it, taking a picture
of the screen at each step.

.DESCRIPTION
Runs in the signed-in user's interactive session, as type-in-notepad.ps1 does (start it with run-in-session.ps1). For
each reading:

  1. types its keys and waits; Space opens the candidate window (Space once more when the first did not show it)
  2. Down twice moves the selection
  3. a digit picks a candidate of the page: the one after the selected one (the first when the selected one is the last),
     so that the digit, not the selection, decides. With MS-IME's keys (the server's default) the digit takes the
     candidate and goes on to the next clause, if any, and Enter commits: the text committed must be that candidate
  4. the reading is typed again, Space opens the window, and Escape must close it; Enter then commits what is left and
     the document is emptied

The window's place, its text (the candidates shown, separated by tabs, the selected one after a "*", as the text
service sets it) and whether it is visible are read with Win32; the text being typed and where it is, with UI
Automation. Pictures: <ShotDir>\<n>-open.png, -down2.png, -digit.png, -esc.png (the whole screen, layered windows
included). One JSON line per reading in Out.

With -Sentence, a sentence is typed last and converted with Space; Shift+Left, -Shorten times, makes its first clause
shorter (a clause of its own), and Right goes to the next clause: the window must follow the clause being converted
(pictures sentence-open.png, sentence-shorter.png, sentence-right.png). Enter ends it.

A digit picking another candidate than the first is a correction: the server learns it (as with any use).

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    # The readings' keys, separated by commas (letters only)
    [Parameter(Mandatory = $true)][string]$Readings,
    [Parameter(Mandatory = $true)][string]$Out,
    [Parameter(Mandatory = $true)][string]$Status,
    [Parameter(Mandatory = $true)][string]$ShotDir,
    [int]$KeyDelayMs = 100,
    # After the last key of a reading, before Space
    [int]$PauseMs = 1500,
    # How long the text must stay the same to count as committed after the digit
    [int]$SettleMs = 1000,
    # Keys of a sentence of several clauses (letters only), for the window following the clause
    [string]$Sentence = '',
    [int]$Shorten = 0,
    [switch]$KeepNotepad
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

. (Join-Path $PSScriptRoot 'candidate-window.ps1')

try {
    $hkl = [Keys]::Japanese()
    $opened = Open-Notepad $hkl
    $notepad = $opened.Process; $hwnd = $opened.Window; $document = $opened.Document
    $process = [uint32]$notepad.Id
    New-Item -ItemType Directory -Force $ShotDir | Out-Null
    $results = New-Object System.Collections.Generic.List[string]
    $n = 0
    foreach ($keys in $Readings.Split(',')) {
        $n++
        if ([Windows]::GetForegroundWindow() -ne $hwnd -and -not (Bring-Front $hwnd)) { throw "Notepad is not in front before reading $n" }
        if ((Clean (Read-Text $document)) -ne '') { throw "the document is not empty before reading $n" }
        $record = [ordered]@{ n = $n; keys = $keys }

        # 1. Space opens the window at the clause
        Type-Keys $keys $hkl
        Start-Sleep -Milliseconds $PauseMs
        $record.typed = Clean (Read-Text $document)
        $record.before_space = Read-Window $process
        $record.spaces = Open-Candidates $process $hkl
        $record.open = Read-Window $process
        $record.open_text = Clean (Read-Text $document)
        $record.open_text_rect = Read-TextRect $document
        Save-Screen "$ShotDir\$n-open.png"
        Say ("reading {0}: {1} Space(s), window {2}, selected {3} of [{4}]" -f $n, $record.spaces, ($record.open.rect -join ','), $record.open.selected, ($record.open.cells -join ' '))

        # 2. Down twice
        [Keys]::Press([Keys]::VK_DOWN, $hkl, $false, $false)
        Start-Sleep -Milliseconds 300
        [Keys]::Press([Keys]::VK_DOWN, $hkl, $false, $false)
        Start-Sleep -Milliseconds 700
        $record.down2 = Read-Window $process
        $record.down2_text = Clean (Read-Text $document)
        Save-Screen "$ShotDir\$n-down2.png"
        $record.moved = $record.down2.selected - $record.open.selected
        Say ("reading {0}: after Down twice selected {1} ({2} more)" -f $n, $record.down2.selected, $record.moved)

        # 3. A digit picks the candidate after the selected one
        $cells = @($record.down2.cells)
        $index = if ($record.down2.selected + 1 -lt $cells.Count) { $record.down2.selected + 1 } else { 0 }
        $digit = [string]($index + 1)
        $record.digit = $digit
        $record.digit_candidate = $cells[$index]
        $shift = $false
        [Keys]::Press([Keys]::KeyFor($digit[0], $hkl, [ref]$shift), $hkl, $false, $false)
        $record.after_digit_text = Clean (Wait-Settled $document)
        $record.after_digit = Read-Window $process
        Save-Screen "$ShotDir\$n-digit.png"
        # With MS-IME's keys a digit takes the candidate and goes on to the next clause, if any; Enter commits
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        $record.committed = Clean (Wait-Settled $document)
        $record.after_enter = Read-Window $process
        $record.digit_equal = $record.committed -ceq $record.digit_candidate
        Say ("reading {0}: digit {1} shows '{2}', Enter commits '{3}'; the candidate '{4}': {5}" -f $n, $digit, $record.after_digit_text, $record.committed, $record.digit_candidate, $(if ($record.digit_equal) { 'equal' } else { 'DIFFERENT' }))
        Empty-Document $document $hkl

        # 4. Escape closes the window
        Type-Keys $keys $hkl
        Start-Sleep -Milliseconds $PauseMs
        $record.esc_spaces = Open-Candidates $process $hkl
        $record.esc_open = Read-Window $process
        [Keys]::Press([Keys]::VK_ESCAPE, $hkl, $false, $false)
        Start-Sleep -Milliseconds 700
        $record.after_esc = Read-Window $process
        $record.after_esc_text = Clean (Read-Text $document)
        Save-Screen "$ShotDir\$n-esc.png"
        $record.esc_closed = $record.esc_open.visible -and -not $record.after_esc.visible
        Say ("reading {0}: Escape {1}; the text is '{2}'" -f $n, $(if ($record.esc_closed) { 'closed the window' } else { 'DID NOT close the window' }), $record.after_esc_text)
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        Start-Sleep -Milliseconds 500
        Empty-Document $document $hkl

        $results.Add(($record | ConvertTo-Json -Compress -Depth 5))
    }
    if ($Sentence) {
        $record = [ordered]@{ n = 'sentence'; keys = $Sentence }
        Type-Keys $Sentence $hkl
        Start-Sleep -Milliseconds $PauseMs
        $record.typed = Clean (Read-Text $document)
        $record.spaces = Open-Candidates $process $hkl
        $record.open = Read-Window $process
        $record.open_text = Clean (Read-Text $document)
        $record.open_text_rect = Read-TextRect $document
        Save-Screen "$ShotDir\sentence-open.png"
        for ($i = 0; $i -lt $Shorten; $i++) {
            [Keys]::Press([Keys]::VK_LEFT, $hkl, $true, $false)
            Start-Sleep -Milliseconds 300
        }
        Start-Sleep -Milliseconds 500
        $record.shorter = Read-Window $process
        $record.shorter_text = Clean (Read-Text $document)
        Save-Screen "$ShotDir\sentence-shorter.png"
        [Keys]::Press([Keys]::VK_RIGHT, $hkl, $false, $false)
        Start-Sleep -Milliseconds 700
        $record.right = Read-Window $process
        $record.right_text = Clean (Read-Text $document)
        Save-Screen "$ShotDir\sentence-right.png"
        Say ("sentence: window at {0} for the whole, at {1} for the shorter first clause, at {2} after Right" -f ($record.open.rect -join ','), ($record.shorter.rect -join ','), ($record.right.rect -join ','))
        [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
        Start-Sleep -Milliseconds 500
        $record.committed = Clean (Wait-Settled $document)
        Empty-Document $document $hkl
        $results.Add(($record | ConvertTo-Json -Compress -Depth 5))
    }
    [System.IO.File]::WriteAllLines($Out, $results, $utf8)
    if (-not $KeepNotepad) {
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
