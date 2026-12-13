<#
.SYNOPSIS
Types sentences with the built server's engine (ogura-cli --cpu --wait sentences, a new learning folder) and checks that
each commits what it should: the build converts as the release does.

.DESCRIPTION
-Rows is a UTF-8 file in the Latin evaluation's format, one sentence per line: <kind> TAB <keys> TAB <expected text>
(default: tests\typing-check.tsv, the Linux install check's sentence and seven that 1.1.5's changes are about). ogura-cli runs
from -Server with the models of -Resources; with --wait it waits for each key's conversion, so the result does not hang
on the machine's speed. Writes the records (one JSON line each) to -Out when given, prints a line per row and
"<n> of <m> committed as expected", and exits 1 when not all.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\check-typing.ps1 `
    -Server ..\Linux\server\.build-zenzai\out\Products\Release-windows-aarch64 -Resources C:\ogura\models
#>
param(
    [Parameter(Mandatory = $true)][string]$Server,
    [Parameter(Mandatory = $true)][string]$Resources,
    [string]$Rows = '',
    [string]$Out = '',
    [string]$SwiftRuntime = "$env:LOCALAPPDATA\Programs\Swift\Runtimes\6.4.3\usr\bin"
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

if (-not $Rows) { $Rows = Join-Path (Split-Path -Parent $PSScriptRoot) 'tests\typing-check.tsv' }
$Server = (Resolve-Path -LiteralPath $Server).Path
$cli = Join-Path $Server 'ogura-cli.exe'
$work = Join-Path ([System.IO.Path]::GetTempPath()) ("ogura-typing-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null
if (-not $Out) { $Out = Join-Path $work 'typed.jsonl' }
try {
    $env:OGURA_RESOURCES = (Resolve-Path -LiteralPath $Resources).Path
    # The server's folder first: its onnxruntime.dll, not System32's; then the Swift runtime
    $env:Path = "$Server;$SwiftRuntime;$env:SystemRoot\System32;$env:SystemRoot"
    $process = Start-Process -FilePath $cli -ArgumentList '--cpu', '--wait', '--memory', "`"$work\memory`"", 'sentences', "`"$Rows`"", "`"$Out`"" `
        -NoNewWindow -Wait -PassThru -RedirectStandardOutput "$work\out.txt" -RedirectStandardError "$work\err.txt"
    if ($process.ExitCode -ne 0) {
        Get-Content -LiteralPath "$work\out.txt", "$work\err.txt" -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -Last 20 | ForEach-Object { Write-Output $_ }
        throw "ogura-cli exited with $($process.ExitCode)"
    }
    $records = @(Get-Content -LiteralPath $Out -Encoding UTF8 | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json })
    $expected = @(Get-Content -LiteralPath $Rows -Encoding UTF8 | Where-Object { $_ -and -not $_.StartsWith('#') })
    $right = 0
    foreach ($record in $records) {
        $ok = @($record.expected -split '\|') -contains $record.committed
        if ($ok) { $right++ }
        Write-Output ("{0} {1}: {2} ({3})" -f $(if ($ok) { 'ok' } else { 'DIFFERS' }), $record.kind, $record.committed, $record.keys)
    }
    Write-Output "$right of $($expected.Count) committed as expected"
    if ($right -ne $expected.Count -or $records.Count -ne $expected.Count) { exit 1 }
} finally {
    Remove-Item -LiteralPath "$work\memory" -Recurse -Force -ErrorAction SilentlyContinue
}
