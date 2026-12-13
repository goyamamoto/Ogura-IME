<#
.SYNOPSIS
Installs a development build of Ogura for the current user: the conversion server and its files in one folder, the text
service registered, and Ogura added to the user's input methods for Japanese.

.DESCRIPTION
A development install, by script (install.ps1 is the package's). Run it elevated (regsvr32 writes
HKLM and HKCR). What it does, in order (dev-uninstall.ps1 undoes it):

  1. <Destination>\ogura-server.exe, with the DLLs built with it (onnxruntime, llama.cpp), its resource bundles, and
     the Swift runtime DLLs it needs
  2. <Destination>\resources: the models (the models package's contents). The server reads them from beside itself
  3. <Destination>\ogura_tsf.dll, registered with regsvr32. It starts the server when an app activates it and no
     server runs
  4. The input method added to ja-JP's input methods in the user's language list (Set-WinUserLanguageList)

A file in use (the text service DLL that apps have loaded, say) cannot be overwritten: it is renamed aside
(<name>.<n>.old) and the new one copied beside it; the old one is deleted by a later install once nothing has it open.

The script is ASCII: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
# From Windows\ of the tree
powershell -NoProfile -ExecutionPolicy Bypass -File installer\dev-install.ps1 `
    -Server ..\Linux\server\.build-zenzai\out\Products\Release-windows-aarch64 `
    -Resources C:\ogura\models -TextService rust\target\aarch64-pc-windows-msvc\release\ogura_tsf.dll
#>
param(
    # The server's build products: ogura-server.exe, onnxruntime.dll, llama.dll, ggml*.dll and the *.bundle folders
    [Parameter(Mandatory = $true)][string]$Server,
    # The models: the folder the models package installs (Dictionary, ReadingJudge, ScriptModel, WordCuts, the weights)
    [Parameter(Mandatory = $true)][string]$Resources,
    # The text service DLL (ogura_tsf.dll), built for this machine's processor (the example: ARM64)
    [Parameter(Mandatory = $true)][string]$TextService,
    # The Swift runtime the server was built with (Windows Swift has no stable ABI: the same version's DLLs go with it)
    [string]$SwiftRuntime = "$env:LOCALAPPDATA\Programs\Swift\Runtimes\6.4.3\usr\bin",
    [string]$Destination = 'C:\ogura\install',
    # Ends a server running from Destination first (what it had not written of the learning data is lost)
    [switch]$StopServer
)

$ErrorActionPreference = 'Stop'

# Ogura's text service: its class and its profile for Japanese (rust/ogura-tsf/src/globals.rs)
$Tip = '0411:{81E17460-64D2-4EE7-B7F2-979C2BC901E1}{F4B586D6-2A87-4D9D-A470-CCD635E6907E}'

# What ogura-server.exe loads from the Swift runtime (dumpbin /dependents, followed through each DLL, Swift 6.4.3 ARM64)
$SwiftDlls = @(
    'BlocksRuntime.dll', 'dispatch.dll', 'Foundation.dll', 'FoundationEssentials.dll',
    'FoundationInternationalization.dll', '_FoundationICU.dll', 'swiftCore.dll', 'swiftCRT.dll', 'swiftDispatch.dll',
    'swiftObservation.dll', 'swiftSynchronization.dll', 'swiftWinSDK.dll', 'swift_Concurrency.dll',
    'swift_RegexParser.dll', 'swift_StringProcessing.dll',
    # The Visual C++ runtime the Swift runtime ships beside itself
    'msvcp140.dll', 'msvcp140_1.dll', 'vcruntime140.dll'
)
# What the server's build folder holds beside it: ONNX Runtime 1.23.2 (System32 has an older onnxruntime.dll that would be
# loaded instead) and llama.cpp
$ServerDlls = @('onnxruntime.dll', 'llama.dll', 'ggml.dll', 'ggml-base.dll', 'ggml-cpu.dll')

function Test-Elevated {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Files renamed aside by an earlier install: deleted when nothing has them open any more
function Remove-OldFiles([string]$Folder) {
    Get-ChildItem -LiteralPath $Folder -Filter '*.old' -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
    }
}

# Copies a file into the folder; one there that is in use (a DLL loaded) is renamed aside first, which Windows allows
function Copy-Replacing([string]$Source, [string]$Folder) {
    $target = Join-Path $Folder ([System.IO.Path]::GetFileName($Source))
    try {
        Copy-Item -LiteralPath $Source -Destination $target -Force
    } catch {
        if (-not (Test-Path -LiteralPath $target)) { throw }
        $n = 1
        while (Test-Path -LiteralPath "$target.$n.old") { $n++ }
        Rename-Item -LiteralPath $target -NewName ([System.IO.Path]::GetFileName($target) + ".$n.old")
        Copy-Item -LiteralPath $Source -Destination $target -Force
        Write-Output "In use, renamed aside: $target.$n.old (whatever has it open keeps the old one until it ends)"
    }
}

if (-not (Test-Elevated)) { throw 'Run this elevated: regsvr32 writes HKLM and HKCR.' }
foreach ($path in @("$Server\ogura-server.exe", $Resources, $TextService, $SwiftRuntime)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Not found: $path" }
}

# An uninstall that left files apps had loaded asked Windows to delete them, by path, at the next restart: what is put
# there now would go then
$pending = @((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue).PendingFileRenameOperations |
    Where-Object { $_ -and $_.IndexOf("\??\$Destination", [StringComparison]::OrdinalIgnoreCase) -ge 0 })
if ($pending.Count -gt 0) {
    throw "Windows deletes files in $Destination at the next restart (an earlier uninstall): restart first. $($pending -join ', ')"
}

$running = @(Get-Process ogura-server -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith("$Destination\", 'OrdinalIgnoreCase') })
if ($running.Count -gt 0) {
    if (-not $StopServer) {
        throw "ogura-server.exe runs from $Destination (pid $($running.Id -join ', ')): it ends 5 minutes after the last app using Ogura, or pass -StopServer"
    }
    $running | Stop-Process -Force
    $running | ForEach-Object { $_.WaitForExit(10000) | Out-Null }
}

New-Item -ItemType Directory -Force -Path $Destination | Out-Null
Remove-OldFiles $Destination

# 1. The server, its DLLs and bundles, the Swift runtime
Copy-Replacing "$Server\ogura-server.exe" $Destination
foreach ($dll in $ServerDlls) { Copy-Replacing "$Server\$dll" $Destination }
Get-ChildItem -LiteralPath $Server -Directory -Filter '*.bundle' | ForEach-Object {
    $target = Join-Path $Destination $_.Name
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
    Copy-Item -LiteralPath $_.FullName -Destination $target -Recurse
}
foreach ($dll in $SwiftDlls) {
    $source = Join-Path $SwiftRuntime $dll
    if (-not (Test-Path -LiteralPath $source)) { throw "Not in the Swift runtime: $source" }
    Copy-Replacing $source $Destination
}

# 2. The models, mirrored (files no longer in the source are removed)
& robocopy.exe $Resources "$Destination\resources" /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy of the models failed: exit $LASTEXITCODE" }

# 3. The text service (it may be loaded in apps: renamed aside then)
$dllPath = Join-Path $Destination 'ogura_tsf.dll'
if ([System.IO.Path]::GetFileName($TextService) -ne 'ogura_tsf.dll') { throw "The text service DLL is to be named ogura_tsf.dll: $TextService" }
Copy-Replacing $TextService $Destination
# The settings program, which the text service starts at a right click on the taskbar's input mode button, from the
# same cargo build when there is one
$settingsProgram = Join-Path (Split-Path -Parent $TextService) 'ogura-settings.exe'
if (Test-Path -LiteralPath $settingsProgram) { Copy-Replacing $settingsProgram $Destination }
$registration = Start-Process -FilePath "$env:SystemRoot\System32\regsvr32.exe" -ArgumentList '/s', "`"$dllPath`"" -Wait -PassThru
if ($registration.ExitCode -ne 0) { throw "regsvr32 $dllPath failed: exit $($registration.ExitCode)" }

# 4. The user's input methods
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

# (Japanese added as ja-JP is kept as ja)
$japaneseAfter = Get-WinUserLanguageList | Where-Object { $_.LanguageTag -eq 'ja' -or $_.LanguageTag -eq 'ja-JP' } | Select-Object -First 1
$after = $japaneseAfter.InputMethodTips
if ($after -notcontains $Tip) { throw "The input method is not in the language list after Set-WinUserLanguageList" }
Write-Output "Installed in $Destination; input methods for $($japaneseAfter.LanguageTag): $($after -join ', ')"
