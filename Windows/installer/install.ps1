<#
.SYNOPSIS
Installs the Ogura preview for this computer: the files into C:\Program Files\Ogura, the text service registered, Ogura
added to this user's input methods for Japanese, and an entry in Settings' installed apps.

.DESCRIPTION
Run it as administrator (install.cmd does, after asking): regsvr32 writes HKLM and HKCR. Run from the package folder
(package.ps1 made it: this script, files\ and files\manifest.txt). In order:

  1. The package's files are checked against files\manifest.txt (size and SHA-256)
  2. A server running from the folder is ended (what it had not written of the learning data is lost)
  3. The files are copied into the folder. A file in use (the text service, loaded by apps) is renamed aside
     (<name>.<n>.old) and the new one put beside it; a later install or the uninstall deletes the old one. Files of an
     earlier install that the new one does not have are removed. The files lose the mark of the web (Unblock-File)
  4. The server run once, as `ogura-server.exe --check`: it loads the program, its libraries and the models' runtime,
     and ends. Windows checks a new program and its libraries the first time they run (this can take several seconds after an
     install), so the first start in an app is quick after this; and a server Windows does
     not let run (Smart App Control, a missing DLL) is found here: the install stops with one line saying so and the
     exit code, before anything is registered, and a first install's folder is removed again. The check touches no user
     data, no pipe and no network
  5. The server kept from the network: two rules of Windows Defender Firewall named "Ogura conversion server" (group
     Ogura; one outbound, one inbound) block every connection of the installed ogura-server.exe, on every profile. The
     server talks to the apps through a named pipe only, which the firewall does not filter. On Linux the server gives
     the network up itself (seccomp); Windows has no such filter of a process's own calls. The rules are made anew at
     every install (an earlier install's are removed first), so there is one of each, naming the folder of the last
     install; uninstall.ps1 removes them. A profile with the firewall off is said: the rules work once it is on
  6. ogura_tsf.dll registered with regsvr32 (the class, the Japanese profile, the categories)
  7. Ogura added to Japanese in this user's language list (Set-WinUserLanguageList); Japanese added when missing
  8. Settings > Apps > Installed apps: "Ogura (preview)", which runs uninstall.ps1

The learning data and the settings stay in the user's folders (%LOCALAPPDATA%\Ogura, %APPDATA%\Ogura) and are kept by
the uninstall.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1
#>
param(
    [string]$Destination = "$env:ProgramFiles\Ogura",
    # Set when this script started itself elevated: it waits for Enter at the end, so that its window can be read
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'

# Ogura's text service: its class and its profile for Japanese (rust/ogura-tsf/src/globals.rs)
$Clsid = '{81E17460-64D2-4EE7-B7F2-979C2BC901E1}'
$Tip = "0411:$Clsid{F4B586D6-2A87-4D9D-A470-CCD635E6907E}"
$UninstallKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Ogura'
# The firewall rules for the server (uninstall.ps1 and tests\firewall.ps1 name them alike)
$FirewallGroup = 'Ogura'
$FirewallDisplayName = 'Ogura conversion server'
$FirewallRules = @{ Outbound = 'Ogura-ConversionServer-Out'; Inbound = 'Ogura-ConversionServer-In' }

function Test-Elevated {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Elevated)) {
    # Started again elevated (Windows asks); this window waits for it
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Destination', "`"$Destination`"", '-Elevated')
    $process = Start-Process -FilePath powershell.exe -Verb RunAs -ArgumentList $arguments -Wait -PassThru
    exit $process.ExitCode
}

function Remove-OldFiles([string]$Folder) {
    Get-ChildItem -LiteralPath $Folder -Recurse -File -Filter '*.old' -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
    }
}

# Copies a file to the target path; one there in use (a DLL loaded) is renamed aside first, which Windows allows
function Copy-Replacing([string]$Source, [string]$Target) {
    $folder = [System.IO.Path]::GetDirectoryName($Target)
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Force -Path $folder | Out-Null }
    try {
        Copy-Item -LiteralPath $Source -Destination $Target -Force
    } catch {
        if (-not (Test-Path -LiteralPath $Target)) { throw }
        $n = 1
        while (Test-Path -LiteralPath "$Target.$n.old") { $n++ }
        Rename-Item -LiteralPath $Target -NewName ([System.IO.Path]::GetFileName($Target) + ".$n.old")
        Copy-Item -LiteralPath $Source -Destination $Target -Force
        Write-Output "In use, renamed aside: $Target.$n.old (the apps that have it keep it until they end)"
    }
}

# The rules of an earlier install (by their names and by the group), then one rule per direction for the program
function Remove-ServerFirewall {
    foreach ($name in $FirewallRules.Values) { Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule }
    Get-NetFirewallRule -Group $FirewallGroup -ErrorAction SilentlyContinue | Remove-NetFirewallRule
}
function Set-ServerFirewall([string]$Program) {
    Remove-ServerFirewall
    foreach ($direction in 'Outbound', 'Inbound') {
        New-NetFirewallRule -Name $FirewallRules[$direction] -DisplayName $FirewallDisplayName -Group $FirewallGroup `
            -Description "Ogura's conversion server has no business on the network: every connection of it is blocked (the apps reach it by a named pipe)." `
            -Direction $direction -Action Block -Program $Program -Profile Any -Enabled True | Out-Null
    }
}

function Read-Manifest([string]$Path) {
    Get-Content -LiteralPath $Path -Encoding UTF8 | Where-Object { $_ } | ForEach-Object {
        $f = $_.Split("`t")
        [pscustomobject]@{ Path = $f[0]; Size = [long]$f[1]; Hash = $f[2] }
    }
}

try {
    $package = Join-Path $PSScriptRoot 'files'
    $manifestPath = Join-Path $package 'manifest.txt'
    if (-not (Test-Path -LiteralPath $manifestPath)) { throw "No files\manifest.txt beside this script: run it from the package folder" }
    $manifest = @(Read-Manifest $manifestPath)

    # 1. The package as it was made
    foreach ($entry in $manifest) {
        $source = Join-Path $package $entry.Path
        if (-not (Test-Path -LiteralPath $source)) { throw "Missing from the package: $($entry.Path)" }
        $file = Get-Item -LiteralPath $source
        if ($file.Length -ne $entry.Size -or (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant() -ne $entry.Hash) {
            throw "Not as packaged (size or SHA-256): $($entry.Path)"
        }
    }
    foreach ($name in 'ogura-server.exe', 'ogura_tsf.dll') {
        if (-not ($manifest | Where-Object { $_.Path -eq $name })) { throw "The package has no $name" }
    }
    Write-Output "Package checked: $($manifest.Count) files"

    # An uninstall that left files apps had loaded asked Windows to delete them, by path, at the next restart: what is
    # put there now would go then
    $pending = @((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue).PendingFileRenameOperations |
        Where-Object { $_ -and $_.IndexOf("\??\$Destination", [StringComparison]::OrdinalIgnoreCase) -ge 0 })
    if ($pending.Count -gt 0) {
        throw "Windows deletes files in $Destination at the next restart (an earlier uninstall): restart Windows first"
    }

    # 2. The server, when it runs from the folder (for any user)
    $running = @(Get-Process ogura-server -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith("$Destination\", 'OrdinalIgnoreCase') })
    if ($running.Count -gt 0) {
        $running | Stop-Process -Force
        $running | ForEach-Object { $_.WaitForExit(10000) | Out-Null }
        Write-Output "Ended the server running from $Destination (pid $($running.Id -join ', '))"
    }

    # 3. The files
    $firstInstall = -not (Test-Path -LiteralPath (Join-Path $Destination 'manifest.txt'))
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    Remove-OldFiles $Destination
    $installedManifest = Join-Path $Destination 'manifest.txt'
    if (Test-Path -LiteralPath $installedManifest) {
        $now = @{}
        foreach ($entry in $manifest) { $now[$entry.Path.ToLowerInvariant()] = $true }
        foreach ($entry in @(Read-Manifest $installedManifest)) {
            $target = Join-Path $Destination $entry.Path
            if (-not $now.ContainsKey($entry.Path.ToLowerInvariant()) -and (Test-Path -LiteralPath $target)) {
                Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
            }
        }
    }
    foreach ($entry in $manifest) {
        Copy-Replacing (Join-Path $package $entry.Path) (Join-Path $Destination $entry.Path)
    }
    Copy-Item -LiteralPath $manifestPath -Destination $installedManifest -Force
    Get-ChildItem -LiteralPath $Destination -Recurse -File | Unblock-File
    Write-Output "Copied into $Destination"

    # 4. The server runs here (and Windows has checked it before an app starts it)
    $server = Join-Path $Destination 'ogura-server.exe'
    $out = [System.IO.Path]::GetTempFileName()
    $err = [System.IO.Path]::GetTempFileName()
    $started = Get-Date
    try {
        $check = Start-Process -FilePath $server -ArgumentList '--check' -WorkingDirectory $Destination -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $out -RedirectStandardError $err
        # The handle taken now: without it PowerShell 5.1 may not have the exit code afterwards
        $null = $check.Handle
        if (-not $check.WaitForExit(180000)) {
            $check | Stop-Process -Force -ErrorAction SilentlyContinue
            $result = 'no end after 180 s'
        } else {
            $check.WaitForExit()
            $result = if ($check.ExitCode -eq 0) { '' } else { 'exit code {0} (0x{0:X8})' -f $check.ExitCode }
        }
        $said = (Get-Content -LiteralPath $out -ErrorAction SilentlyContinue | Select-Object -First 1)
    } catch {
        $result = "not started: $($_.Exception.Message)"
    } finally {
        Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue
    }
    if ($result) {
        if ($firstInstall) { Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue }
        throw "The conversion server cannot run on this PC ($server --check: $result). Windows may block programs without a signature (Smart App Control), or a file is missing. Nothing was registered."
    }
    Write-Output ("Server checked in {0:N1} s: {1}" -f ((Get-Date) - $started).TotalSeconds, $said)

    # 5. The server kept from the network
    try {
        Set-ServerFirewall $server
    } catch {
        if ($firstInstall) { Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue }
        throw "The firewall rules for the conversion server could not be made ($($_.Exception.Message)). Nothing was registered."
    }
    Write-Output "Firewall: every connection of $server blocked (rules `"$FirewallDisplayName`", outbound and inbound)"
    $off = @(Get-NetFirewallProfile | Where-Object { [string]$_.Enabled -eq 'False' } | ForEach-Object { $_.Name })
    if ($off.Count -gt 0) { Write-Output "Windows Defender Firewall is off for the profile $($off -join ', '): the rules work there once it is on" }

    # 6. The text service
    $dllPath = Join-Path $Destination 'ogura_tsf.dll'
    $registration = Start-Process -FilePath "$env:SystemRoot\System32\regsvr32.exe" -ArgumentList '/s', "`"$dllPath`"" -Wait -PassThru
    if ($registration.ExitCode -ne 0) { throw "regsvr32 $dllPath failed: exit $($registration.ExitCode)" }
    Write-Output "Registered $dllPath"

    # 7. This user's input methods
    $languages = Get-WinUserLanguageList
    $japanese = $languages | Where-Object { $_.LanguageTag -eq 'ja' -or $_.LanguageTag -eq 'ja-JP' } | Select-Object -First 1
    if (-not $japanese) {
        $languages.Add('ja-JP')
        $japanese = $languages | Where-Object { $_.LanguageTag -eq 'ja' -or $_.LanguageTag -eq 'ja-JP' } | Select-Object -First 1
    }
    if ($japanese.InputMethodTips -notcontains $Tip) {
        $japanese.InputMethodTips.Add($Tip)
        Set-WinUserLanguageList -LanguageList $languages -Force
    }
    # Japanese read back as the list holds it: one added as ja-JP is kept as ja
    $list = Get-WinUserLanguageList
    $japaneseAfter = $list | Where-Object { $_.LanguageTag -eq 'ja' -or $_.LanguageTag -eq 'ja-JP' } | Select-Object -First 1
    $after = $japaneseAfter.InputMethodTips
    if ($after -notcontains $Tip) {
        # What the list holds, for the one reading the failure: each language with its input methods
        $held = ($list | ForEach-Object { "$($_.LanguageTag): $($_.InputMethodTips -join ', ')" }) -join '; '
        throw "Ogura is not in the language list after Set-WinUserLanguageList (set for $($japanese.LanguageTag); the list: $held)"
    }
    Write-Output "Input methods for $($japaneseAfter.LanguageTag) of ${env:USERNAME}: $($after -join ', ')"

    # 8. Installed apps
    $version = (Get-Content -LiteralPath (Join-Path $Destination 'VERSION') -ErrorAction SilentlyContinue | Select-Object -First 1)
    $sizeKb = [int]((Get-ChildItem -LiteralPath $Destination -Recurse -File | Measure-Object -Property Length -Sum).Sum / 1024)
    New-Item -Force -Path $UninstallKey | Out-Null
    $uninstall = "`"$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"$Destination\uninstall.ps1`""
    $values = [ordered]@{
        DisplayName = 'Ogura (preview)'
        DisplayVersion = "$version"
        InstallLocation = $Destination
        UninstallString = $uninstall
        NoModify = 1
        NoRepair = 1
        EstimatedSize = $sizeKb
    }
    foreach ($name in $values.Keys) {
        $type = if ($values[$name] -is [int]) { 'DWord' } else { 'String' }
        New-ItemProperty -Force -Path $UninstallKey -Name $name -Value $values[$name] -PropertyType $type | Out-Null
    }

    Write-Output "Installed Ogura $version in $Destination. Choose Ogura in the input methods (Windows key + Space)."
    $code = 0
} catch {
    Write-Output "Install failed: $($_.Exception.Message)"
    $code = 1
}
if ($Elevated) { Read-Host 'Press Enter to close' | Out-Null }
exit $code
