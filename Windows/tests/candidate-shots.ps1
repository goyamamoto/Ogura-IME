<#
.SYNOPSIS
Opens Ogura's candidate window in Notepad in the cases its layout has to handle and takes a picture of each: a short
word, a reading with more than a page of candidates (Down past the ninth, and on to the last page), a whole sentence whose candidates are
wider than the window may be, the text near the bottom of the screen and near its right edge.

.DESCRIPTION
Runs in the signed-in user's interactive session (start it with run-in-session.ps1), as candidates-in-notepad.ps1
does. Pictures: <ShotDir>\<case>.png, or <case>-<Suffix>.png (the whole screen). One JSON line per case in Out, with the window's
rectangle, the candidates it shows, the selected one, the work area, the text's rectangle, and these checks:

  - no window wider than half the work area
  - the window inside the work area
  - near the bottom: the window above the text; elsewhere below it
  - moving the selection (Down) never hid the window (Watch-Visible)
  - the window as tall as its rows (fewer candidates, fewer rows: the last page of a long list)
  - with more candidates than a page, the scroll thumb read from the picture: on the last page it ends where the
    track ends

Light or dark is Windows' app mode, which the caller sets (AppsUseLightTheme) before Notepad starts; Suffix names the
pictures of each. Every case ends with Enter and an emptied document.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [Parameter(Mandatory = $true)][string]$Out,
    [Parameter(Mandatory = $true)][string]$Status,
    [Parameter(Mandatory = $true)][string]$ShotDir,
    [string]$Suffix = '',
    # A word with few candidates
    [string]$Short = 'kisya',
    # A reading with more than a page of candidates
    [string]$Many = 'kikai',
    # A sentence of about 60 kana
    [string]$Sentence = 'kyouhaasakarahurikonndaameganakanakayamanakattanodekasawomotteekimadearuitekaisyanimukaimasita',
    # Blank lines before the word, to bring it near the bottom of the screen
    [int]$Lines = 30,
    [int]$KeyDelayMs = 100,
    [int]$PauseMs = 1500,
    [int]$SettleMs = 1000,
    # Which cases, separated by commas
    [string]$Cases = 'short,many,last,sentence,bottom,right'
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Status, '', $utf8)
function Say([string]$line) {
    $line = $line -replace "`r?`n", ' '
    [System.IO.File]::AppendAllText($Status, ("{0} {1}`r`n" -f (Get-Date -Format 'HH:mm:ss.fff'), $line), $utf8)
}

. (Join-Path $PSScriptRoot 'notepad.ps1')
. (Join-Path $PSScriptRoot 'candidate-window.ps1')

# The window read, with the checks every case makes
function Read-Case([uint32]$process, $document, [string]$name) {
    $window = Read-Window $process
    $work = [Desktop]::WorkArea()
    $record = [ordered]@{
        case = $name
        dpi = [Desktop]::Dpi()
        work = $work
        text = Clean (Read-Text $document)
        text_rect = Read-TextRect $document
        window = $window
    }
    if ($window.visible) {
        $rect = $window.rect
        $record.width = $rect[2] - $rect[0]
        $record.height = $rect[3] - $rect[1]
        $record.maximum_width = [int][math]::Floor(($work[2] - $work[0]) / 2)
        $record.within_maximum = $record.width -le $record.maximum_width
        $record.inside_work = $rect[0] -ge $work[0] -and $rect[1] -ge $work[1] -and $rect[2] -le $work[2] -and $rect[3] -le $work[3]
        if ($record.text_rect) {
            $record.above_text = $rect[3] -le $record.text_rect[3]
        }
        Rows-Fit $record
    }
    $record.shot = "{0}\{1}{2}.png" -f $ShotDir, $name, $(if ($Suffix) { "-$Suffix" } else { '' })
    Save-Screen $record.shot
    Say ("{0}: visible {1}, window {2} ({3} x {4}, maximum {5}), selected {6} of {7} candidates" -f $name, $window.visible, ($window.rect -join ','), $record.width, $record.height, $record.maximum_width, $window.selected, @($window.cells).Count)
    $record
}

# A length at 96 dots per inch, at the screen's, rounded as the text service rounds (MulDiv)
function Scaled([int]$length, [int]$dpi) { [int][math]::Floor(($length * $dpi + 48) / 96) }

# The scroll indicator's thumb in a picture of the screen: the rows of the indicator's centre column (6 pixels at 96
# dpi left of the window's right edge) whose brightness is the thumb's (0x60 to 0xC0: the light thumb is 0x9A, the dark
# 0x7C; track, background and border are outside), and where the track ends (8 pixels at 96 dpi above the bottom)
function Read-Thumb([string]$png, $rect, [int]$dpi) {
    $bitmap = New-Object System.Drawing.Bitmap $png
    try {
        $x = $rect[2] - (Scaled 6 $dpi)
        $rows = @()
        for ($y = $rect[1]; $y -lt $rect[3]; $y++) {
            $pixel = $bitmap.GetPixel($x, $y)
            $brightness = [int](($pixel.R + $pixel.G + $pixel.B) / 3)
            if ($brightness -ge 0x60 -and $brightness -le 0xC0) { $rows += $y }
        }
    } finally { $bitmap.Dispose() }
    $end = $rect[3] - (Scaled 8 $dpi)
    if ($rows.Count -eq 0) { return [ordered]@{ found = $false; track_end = $end } }
    $bottom = $rows[-1] + 1
    [ordered]@{ found = $true; top = $rows[0]; bottom = $bottom; track_top = $rect[1] + (Scaled 8 $dpi); track_end = $end; at_end = ([math]::Abs($bottom - $end) -le 1) }
}

# Whether the window is as tall as its rows: the padding above and below and a row each
function Rows-Fit($record) {
    $dpi = [int]$record.dpi
    $rows = @($record.window.cells).Count
    $record.rows = $rows
    $record.height_for_rows = 2 * (Scaled 2 $dpi) + $rows * (Scaled 28 $dpi)
    $record.height_fits_rows = $record.height -eq $record.height_for_rows
}

function Finish($document, $hkl) {
    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
    Start-Sleep -Milliseconds 500
    Wait-Settled $document | Out-Null
    Empty-Document $document $hkl
}

try {
    $hkl = [Keys]::Japanese()
    $opened = Open-Notepad $hkl
    $notepad = $opened.Process; $hwnd = $opened.Window; $document = $opened.Document
    $process = [uint32]$notepad.Id
    New-Item -ItemType Directory -Force $ShotDir | Out-Null
    $results = New-Object System.Collections.Generic.List[string]
    Say ("work area {0}, dpi {1}, Notepad at {2}" -f ([Desktop]::WorkArea() -join ','), [Desktop]::Dpi(), ([Desktop]::WindowRect($hwnd) -join ','))

    foreach ($case in ($Cases -split '[,;]+')) {
        if ([Windows]::GetForegroundWindow() -ne $hwnd -and -not (Bring-Front $hwnd)) { throw "Notepad is not in front before $case" }
        $records = New-Object System.Collections.Generic.List[object]
        switch ($case) {
            'short' {
                Type-Keys $Short $hkl
                Start-Sleep -Milliseconds $PauseMs
                $spaces = Open-Candidates $process $hkl
                $records.Add((Read-Case $process $document 'short'))
                $watch = Watch-Visible $process ([Keys]::VK_DOWN) $hkl 700
                $after = Read-Case $process $document 'short-down'
                $after.watch = $watch
                $records.Add($after)
                Say ("short: Down read the window {0} times, hidden in {1}, same window {2}" -f $watch.reads, $watch.hidden, $watch.same_window)
            }
            'many' {
                Type-Keys $Many $hkl
                Start-Sleep -Milliseconds $PauseMs
                $spaces = Open-Candidates $process $hkl
                $records.Add((Read-Case $process $document 'many'))
                # Down until the selection is past the ninth: the second page
                $hidden = 0
                for ($i = 0; $i -lt 9; $i++) {
                    $watch = Watch-Visible $process ([Keys]::VK_DOWN) $hkl 300
                    $hidden += $watch.hidden
                }
                $page2 = Read-Case $process $document 'many-page2'
                $page2.hidden_while_moving = $hidden
                $page2.thumb = Read-Thumb $page2.shot $page2.window.rect $page2.dpi
                $records.Add($page2)
            }
            'last' {
                # Down until the page shows fewer than nine (the last page of a list whose length is not a multiple
                # of nine), at most 60 times; the window must shrink to its rows and the thumb reach the track's end
                Type-Keys $Many $hkl
                Start-Sleep -Milliseconds $PauseMs
                $spaces = Open-Candidates $process $hkl
                $first = @((Read-Window $process).cells)
                $presses = 0
                do {
                    [Keys]::Press([Keys]::VK_DOWN, $hkl, $false, $false)
                    Start-Sleep -Milliseconds 300
                    $presses++
                    $now = Read-Window $process
                } while ($presses -lt 60 -and @($now.cells).Count -ge 9 -and -not ($presses -gt 9 -and ($now.cells -join "`t") -eq ($first -join "`t")))
                $last = Read-Case $process $document 'last-page'
                $last.downs = $presses
                $last.thumb = Read-Thumb $last.shot $last.window.rect $last.dpi
                $records.Add($last)
                Say ("last: after {0} Down the page shows {1} rows, height {2} (rows {3}), thumb {4}..{5}, track end {6}" -f $presses, $last.rows, $last.height, $last.height_for_rows, $last.thumb.top, $last.thumb.bottom, $last.thumb.track_end)
            }
            'sentence' {
                Type-Keys $Sentence $hkl
                Start-Sleep -Milliseconds ($PauseMs * 2)
                # While typing: the candidates of the whole text, when the window shows them
                $records.Add((Read-Case $process $document 'sentence-typing'))
                $spaces = Open-Candidates $process $hkl
                $records.Add((Read-Case $process $document 'sentence'))
                # The first clause stretched over the whole sentence (Shift+Right): whole-sentence candidates, cut at the
                # window's maximum width
                for ($i = 0; $i -lt 60; $i++) {
                    [Keys]::Press([Keys]::VK_RIGHT, $hkl, $true, $false)
                    Start-Sleep -Milliseconds 80
                }
                Start-Sleep -Milliseconds 1500
                $records.Add((Read-Case $process $document 'sentence-whole'))
            }
            'bottom' {
                for ($i = 0; $i -lt $Lines; $i++) {
                    [Keys]::Press([Keys]::VK_RETURN, $hkl, $false, $false)
                    Start-Sleep -Milliseconds 50
                }
                Start-Sleep -Milliseconds 500
                Type-Keys $Short $hkl
                Start-Sleep -Milliseconds $PauseMs
                $spaces = Open-Candidates $process $hkl
                $records.Add((Read-Case $process $document 'bottom'))
            }
            'right' {
                # Notepad moved right, partly off the screen, so that the text starts near the right edge
                $before = [Desktop]::WindowRect($hwnd)
                $work = [Desktop]::WorkArea()
                [Desktop]::Move($hwnd, $work[2] - 70, $before[1], 420, $before[3] - $before[1]) | Out-Null
                Start-Sleep -Milliseconds 700
                Type-Keys $Short $hkl
                Start-Sleep -Milliseconds $PauseMs
                $spaces = Open-Candidates $process $hkl
                $records.Add((Read-Case $process $document 'right'))
                Finish $document $hkl
                [Desktop]::Move($hwnd, $before[0], $before[1], $before[2] - $before[0], $before[3] - $before[1]) | Out-Null
                Start-Sleep -Milliseconds 500
                $spaces = -1
            }
            default { throw "no case $case" }
        }
        if ($spaces -ge 0) { Finish $document $hkl }
        foreach ($record in $records) { $results.Add(($record | ConvertTo-Json -Compress -Depth 6)) }
    }
    [System.IO.File]::WriteAllLines($Out, $results, $utf8)
    $notepad.CloseMainWindow() | Out-Null
    Start-Sleep -Milliseconds 1500
    if (-not $notepad.HasExited) { $notepad.Kill() }
    Say 'done'
} catch {
    Say ("failed: {0} (line {1})" -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber)
    exit 1
}
