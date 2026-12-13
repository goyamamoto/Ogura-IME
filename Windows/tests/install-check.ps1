<#
.SYNOPSIS
Checks install.ps1's branch for a server that cannot run: the install stops with one line naming the exit code, before
anything is registered, and a first install's folder is gone again.

.DESCRIPTION
Makes two small packages beside the given one (its install.ps1 and its text service, files\manifest.txt written for
them), each with a server that cannot run, and installs each into a folder under -Work (not Program Files):

  stub        files\ogura-server.exe is Windows' where.exe, which takes "--check" as a wrong argument and exits 2
  no-dlls     files\ogura-server.exe is the real server without the DLLs beside it: Windows cannot start it

For each: install.ps1 exits 1, says "The conversion server cannot run on this PC" with the exit code, does not say it
registered anything, and the folder it installed into is gone. The text service is not registered: the test looks at
the class's registry key before and after (it must not change). Ends with "<n> of 2 as expected", and exit 1 when not 2.

Run as administrator (install.ps1 asks for it), from the SSH session. ASCII only: Windows PowerShell 5.1 reads a script
without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tests\install-check.ps1 -Package C:\ogura\Ogura-1.1.5-preview-arm64 -Work C:\ogura\install-check
#>
param(
    [Parameter(Mandatory = $true)][string]$Package,
    [Parameter(Mandatory = $true)][string]$Work
)
$ErrorActionPreference = 'Stop'
$clsidKey = 'Registry::HKEY_CLASSES_ROOT\CLSID\{81E17460-64D2-4EE7-B7F2-979C2BC901E1}\InprocServer32'
function Registered { (Get-ItemProperty -LiteralPath $clsidKey -ErrorAction SilentlyContinue).'(default)' }

function New-Package([string]$Name, [scriptblock]$PutServer) {
    $root = Join-Path $Work $Name
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
    $files = Join-Path $root 'files'
    New-Item -ItemType Directory -Force -Path $files | Out-Null
    Copy-Item -LiteralPath (Join-Path $Package 'install.ps1') -Destination $root
    Copy-Item -LiteralPath (Join-Path $Package 'files\ogura_tsf.dll') -Destination $files
    Set-Content -LiteralPath (Join-Path $files 'VERSION') -Value 'install-check' -Encoding ASCII
    & $PutServer (Join-Path $files 'ogura-server.exe')
    $lines = Get-ChildItem -LiteralPath $files -File | Sort-Object Name | ForEach-Object {
        "{0}`t{1}`t{2}" -f $_.Name, $_.Length, (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    [System.IO.File]::WriteAllLines((Join-Path $files 'manifest.txt'), [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
    $root
}

$cases = @(
    @{ Name = 'stub'; Put = { param($to) Copy-Item -LiteralPath "$env:SystemRoot\System32\where.exe" -Destination $to } },
    @{ Name = 'no-dlls'; Put = { param($to) Copy-Item -LiteralPath (Join-Path $Package 'files\ogura-server.exe') -Destination $to } }
)
New-Item -ItemType Directory -Force -Path $Work | Out-Null
$before = Registered
$passed = 0
foreach ($case in $cases) {
    $root = New-Package $case.Name $case.Put
    $destination = Join-Path $Work "$($case.Name)-installed"
    if (Test-Path -LiteralPath $destination) { Remove-Item -LiteralPath $destination -Recurse -Force }
    $output = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'install.ps1') -Destination $destination)
    $code = $LASTEXITCODE
    $line = $output | Where-Object { $_ -match 'cannot run on this PC' } | Select-Object -First 1
    $problems = @()
    if ($code -ne 1) { $problems += "exit $code, not 1" }
    if (-not $line) { $problems += 'no line saying the server cannot run' }
    elseif ($line -notmatch 'exit code -?\d+') { $problems += 'the line has no exit code' }
    if ($output | Where-Object { $_ -match '^Registered |^Installed Ogura' }) { $problems += 'it says it registered or installed' }
    if (Test-Path -LiteralPath $destination) { $problems += "the folder $destination is there" }
    if ((Registered) -ne $before) { $problems += "the text service's registration changed: $(Registered)" }
    Write-Output ("{0}: {1}" -f $case.Name, $(if ($line) { $line } else { '(no line)' }))
    if ($problems.Count -eq 0) { $passed++; Write-Output "$($case.Name): as expected" } else { Write-Output "$($case.Name): NOT as expected: $($problems -join '; ')" }
}
Write-Output "$passed of $($cases.Count) as expected"
if ($passed -ne $cases.Count) { exit 1 }
