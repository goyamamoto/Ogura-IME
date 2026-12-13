<#
.SYNOPSIS
Undoes dev-install.ps1: Ogura out of the user's input methods, the text service unregistered, the server ended, and the
install folder removed.

.DESCRIPTION
Run it elevated. The user's own data is kept, as an uninstall keeps it: the learning data (%LOCALAPPDATA%\Ogura) and the
settings and user dictionary (%APPDATA%\Ogura). The script says where they are.

A text service DLL that an app still has loaded cannot be deleted: it is renamed, and Windows deletes it at the next
restart (MoveFileEx with MOVEFILE_DELAY_UNTIL_REBOOT). The script lists what is left.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    [string]$Destination = 'C:\ogura\install'
)

$ErrorActionPreference = 'Stop'

$Tip = '0411:{81E17460-64D2-4EE7-B7F2-979C2BC901E1}{F4B586D6-2A87-4D9D-A470-CCD635E6907E}'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this elevated: regsvr32 writes HKLM and HKCR.'
}

# 1. Out of the user's input methods
$languages = Get-WinUserLanguageList
$changed = $false
foreach ($language in $languages) {
    if ($language.InputMethodTips -contains $Tip) {
        $language.InputMethodTips.Remove($Tip) | Out-Null
        $changed = $true
    }
}
if ($changed) { Set-WinUserLanguageList -LanguageList $languages -Force }

# 2. The text service unregistered (also when its DLL is gone: what regsvr32 wrote is under the class's keys)
$dllPath = Join-Path $Destination 'ogura_tsf.dll'
if (Test-Path -LiteralPath $dllPath) {
    $unregistration = Start-Process -FilePath "$env:SystemRoot\System32\regsvr32.exe" -ArgumentList '/u', '/s', "`"$dllPath`"" -Wait -PassThru
    if ($unregistration.ExitCode -ne 0) { throw "regsvr32 /u $dllPath failed: exit $($unregistration.ExitCode)" }
}

# 3. The server ended (it holds its files open)
$running = @(Get-Process ogura-server -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith("$Destination\", 'OrdinalIgnoreCase') })
$running | Stop-Process -Force
$running | ForEach-Object { $_.WaitForExit(10000) | Out-Null }

# 4. The folder removed; what apps still have loaded goes at the next restart
Add-Type -Namespace Ogura -Name Files -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
static extern bool MoveFileExW(string existing, IntPtr replacement, int flags);
// MOVEFILE_DELAY_UNTIL_REBOOT (4) with no new name: deleted when Windows next starts. (A string parameter would not do:
// PowerShell passes $null to one as an empty string, which Windows refuses)
public static bool DeleteAtRestart(string path) { return MoveFileExW(path, IntPtr.Zero, 4); }
'@
$left = @()
if (Test-Path -LiteralPath $Destination) {
    foreach ($file in @(Get-ChildItem -LiteralPath $Destination -Recurse -File)) {
        try { Remove-Item -LiteralPath $file.FullName -Force } catch {
            if ([Ogura.Files]::DeleteAtRestart($file.FullName)) { $left += $file.FullName } else { throw }
        }
    }
    if ($left.Count -eq 0) {
        Remove-Item -LiteralPath $Destination -Recurse -Force
    } else {
        # Empty folders go now, deepest first (Directory.Delete, not recursive, fails on a folder that holds a file left);
        # those go at the restart, after their files (MoveFileEx's delays run in the order they were asked for)
        foreach ($folder in @(Get-ChildItem -LiteralPath $Destination -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending)) {
            try { [System.IO.Directory]::Delete($folder.FullName, $false) } catch { [Ogura.Files]::DeleteAtRestart($folder.FullName) | Out-Null }
        }
        [Ogura.Files]::DeleteAtRestart($Destination) | Out-Null
    }
}

if ($left.Count -gt 0) {
    Write-Output "Still loaded by apps, deleted at the next restart: $($left -join ', ')"
}
Write-Output "Uninstalled from $Destination. Kept: the learning data in $env:LOCALAPPDATA\Ogura, settings and the user dictionary in $env:APPDATA\Ogura"
