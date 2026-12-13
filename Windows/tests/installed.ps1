<#
.SYNOPSIS
Lists what of Ogura is on this computer: the install folder's files, the registry keys the install writes, any other
registry key naming Ogura's class, this user's language list, servers running, and deletes Windows will do at the next
restart. Used before and after install.ps1 and uninstall.ps1 to show what each leaves.

.DESCRIPTION
Prints one line per finding and a last line "traces: <n>" (0: nothing of Ogura's install is left; the user's data
folders are reported but not counted, as the uninstall keeps them on purpose).

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [string]$Destination = "$env:ProgramFiles\Ogura"
)

$Clsid = '{81E17460-64D2-4EE7-B7F2-979C2BC901E1}'
$Tip = "0411:$Clsid{F4B586D6-2A87-4D9D-A470-CCD635E6907E}"
$traces = 0
function Trace([string]$text) { Write-Output "TRACE $text"; $script:traces++ }

if (Test-Path -LiteralPath $Destination) {
    $files = @(Get-ChildItem -LiteralPath $Destination -Recurse -File -Force)
    Trace ("folder {0}: {1} files, {2:N0} bytes" -f $Destination, $files.Count, ($files | Measure-Object -Property Length -Sum).Sum)
}
foreach ($key in "Registry::HKEY_CLASSES_ROOT\CLSID\$Clsid", "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\$Clsid",
    "HKLM:\SOFTWARE\Microsoft\CTF\TIP\$Clsid", 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Ogura') {
    if (Test-Path -LiteralPath $key) { Trace "registry key $key" }
}
# Any other key or value naming the class (the CTF's per-user lists, say)
foreach ($root in 'HKLM\SOFTWARE', 'HKCU\Software') {
    $found = & reg.exe query $root /f ($Clsid.Trim('{', '}')) /s 2>$null | Where-Object { $_ -match '^HKEY_' }
    foreach ($line in @($found)) { if ($line) { Trace "registry $line" } }
}
$tips = @(Get-WinUserLanguageList | ForEach-Object { $_.InputMethodTips } | Where-Object { $_ -eq $Tip })
if ($tips.Count -gt 0) { Trace "language list of $env:USERNAME has Ogura" }
$servers = @(Get-Process ogura-server -ErrorAction SilentlyContinue)
foreach ($server in $servers) { Trace "server running: pid $($server.Id) $($server.Path)" }
$pending = @((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue).PendingFileRenameOperations |
    Where-Object { $_ -and $_.IndexOf('Ogura', [StringComparison]::OrdinalIgnoreCase) -ge 0 })
foreach ($path in $pending) { Trace "deleted at the next restart: $path" }

foreach ($data in "$env:LOCALAPPDATA\Ogura", "$env:APPDATA\Ogura") {
    if (Test-Path -LiteralPath $data) {
        $count = @(Get-ChildItem -LiteralPath $data -Recurse -File -Force).Count
        Write-Output "user data kept: $data ($count files)"
    }
}
Write-Output "traces: $traces"
