<#
.SYNOPSIS
Undoes install.ps1: Ogura out of this user's input methods, the text service unregistered, the servers running from the
folder ended, the server's firewall rules ("Ogura conversion server") removed, the installed files removed, and the
entry in Settings' installed apps removed.

.DESCRIPTION
Run it as administrator (uninstall.cmd does, after asking; Settings > Apps runs it from the installed folder). The
user's own data is kept, as an uninstall keeps it: the learning data (%LOCALAPPDATA%\Ogura) and the settings and user
dictionary (%APPDATA%\Ogura). The script says where they are.

Files that an app still has loaded (the text service, in apps that typed with Ogura) cannot be deleted: Windows deletes
them at the next restart (MoveFileEx with MOVEFILE_DELAY_UNTIL_REBOOT). The script lists them; install.ps1 refuses to
install into the folder until that restart.

Only this user's language list is changed: another user who added Ogura keeps an entry, which Windows ignores once the
text service is unregistered.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.
#>
param(
    # By default the folder this script is in, when it is the installed one (it has manifest.txt), else Program Files
    [string]$Destination = '',
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
if (-not $Destination) {
    $Destination = if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'manifest.txt')) { $PSScriptRoot } else { "$env:ProgramFiles\Ogura" }
}

$Clsid = '{81E17460-64D2-4EE7-B7F2-979C2BC901E1}'
$Tip = "0411:$Clsid{F4B586D6-2A87-4D9D-A470-CCD635E6907E}"
$UninstallKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Ogura'
# The firewall rules install.ps1 makes for the server
$FirewallGroup = 'Ogura'
$FirewallRules = @('Ogura-ConversionServer-Out', 'Ogura-ConversionServer-In')

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Destination', "`"$Destination`"", '-Elevated')
    $process = Start-Process -FilePath powershell.exe -Verb RunAs -ArgumentList $arguments -Wait -PassThru
    exit $process.ExitCode
}

try {
    # 1. Out of this user's input methods
    $languages = Get-WinUserLanguageList
    $changed = $false
    foreach ($language in $languages) {
        if ($language.InputMethodTips -contains $Tip) {
            $language.InputMethodTips.Remove($Tip) | Out-Null
            $changed = $true
        }
    }
    if ($changed) { Set-WinUserLanguageList -LanguageList $languages -Force }
    # What Windows keeps for this user about the text service (its profile's Enable, written when it left the list)
    $userTip = "HKCU:\Software\Microsoft\CTF\TIP\$Clsid"
    if (Test-Path -LiteralPath $userTip) { Remove-Item -LiteralPath $userTip -Recurse -Force }

    # 2. The text service unregistered; what regsvr32 wrote is removed by hand when the DLL is gone or failed
    $dllPath = Join-Path $Destination 'ogura_tsf.dll'
    if (Test-Path -LiteralPath $dllPath) {
        $unregistration = Start-Process -FilePath "$env:SystemRoot\System32\regsvr32.exe" -ArgumentList '/u', '/s', "`"$dllPath`"" -Wait -PassThru
        if ($unregistration.ExitCode -ne 0) { Write-Output "regsvr32 /u exited with $($unregistration.ExitCode): removing its keys directly" }
    }
    foreach ($key in "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\$Clsid", "HKLM:\SOFTWARE\Microsoft\CTF\TIP\$Clsid") {
        if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key -Recurse -Force }
    }

    # 3. The servers running from the folder (any user's: they hold the files open)
    $running = @(Get-Process ogura-server -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith("$Destination\", 'OrdinalIgnoreCase') })
    $running | Stop-Process -Force
    $running | ForEach-Object { $_.WaitForExit(10000) | Out-Null }

    # 4. The server's firewall rules
    foreach ($name in $FirewallRules) { Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule }
    Get-NetFirewallRule -Group $FirewallGroup -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Write-Output "Removed the firewall rules of the conversion server"

    # 5. The files: those the install listed, the ones it renamed aside, then the folders left empty
    Add-Type -Namespace Ogura -Name Files -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
static extern bool MoveFileExW(string existing, IntPtr replacement, int flags);
// MOVEFILE_DELAY_UNTIL_REBOOT (4) with no new name: deleted when Windows next starts. (A string parameter would not do:
// PowerShell passes $null to one as an empty string, which Windows refuses)
public static bool DeleteAtRestart(string path) { return MoveFileExW(path, IntPtr.Zero, 4); }
'@
    $left = @()
    if (Test-Path -LiteralPath $Destination) {
        $manifest = Join-Path $Destination 'manifest.txt'
        $listed = @()
        if (Test-Path -LiteralPath $manifest) {
            $listed = @(Get-Content -LiteralPath $manifest -Encoding UTF8 | Where-Object { $_ } | ForEach-Object { Join-Path $Destination $_.Split("`t")[0] })
            $listed += $manifest
        }
        $listed += @(Get-ChildItem -LiteralPath $Destination -Recurse -File -Filter '*.old' | ForEach-Object { $_.FullName })
        foreach ($file in $listed) {
            if (-not (Test-Path -LiteralPath $file)) { continue }
            try { Remove-Item -LiteralPath $file -Force } catch {
                if ([Ogura.Files]::DeleteAtRestart($file)) { $left += $file } else { throw }
            }
        }
        # Folders left empty go now, deepest first; a folder that still holds something stays (and is said)
        foreach ($folder in @(Get-ChildItem -LiteralPath $Destination -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending) + @(Get-Item -LiteralPath $Destination)) {
            if (@(Get-ChildItem -LiteralPath $folder.FullName -Force).Count -eq 0) {
                [System.IO.Directory]::Delete($folder.FullName, $false)
            } elseif ($left.Count -gt 0) {
                # Its files go at the restart; the folder after them (MoveFileEx's delays run in the order asked)
                [Ogura.Files]::DeleteAtRestart($folder.FullName) | Out-Null
            }
        }
        $others = @(Get-ChildItem -LiteralPath $Destination -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $left -notcontains $_.FullName })
        if ($others.Count -gt 0) { Write-Output "Not installed by Ogura, left in place: $($others.FullName -join ', ')" }
    }

    # 6. Installed apps
    if (Test-Path -LiteralPath $UninstallKey) { Remove-Item -LiteralPath $UninstallKey -Recurse -Force }

    if ($left.Count -gt 0) {
        Write-Output "Still loaded by apps, deleted at the next restart: $($left -join ', ')"
    }
    Write-Output "Uninstalled Ogura from $Destination. Kept: the learning data in $env:LOCALAPPDATA\Ogura, the settings and the user dictionary in $env:APPDATA\Ogura"
    $code = 0
} catch {
    Write-Output "Uninstall failed: $($_.Exception.Message)"
    $code = 1
}
if ($Elevated) { Read-Host 'Press Enter to close' | Out-Null }
exit $code
