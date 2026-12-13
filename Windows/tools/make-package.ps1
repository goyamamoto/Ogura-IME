<#
.SYNOPSIS
Makes the preview's package for one processor from the builds: installer\package.ps1 into <Out>\Ogura-<version>-<arch>,
then that folder zipped into <Out>\Ogura-<version>-<arch>.zip, whose SHA-256 is printed.

.DESCRIPTION
-Server is the server's release folder (tools\build-server.ps1 prints it); the text service and the settings program
are taken from rust\target\<triple>\release (cargo build --release --target <triple> -p ogura-tsf -p ogura-settings),
-Resources is the models folder, -Dependencies the folder tools\dependencies.ps1 filled for the server's build (the
licence files of ONNX Runtime and llama.cpp come from there). The Visual C++ runtime DLLs come from Visual Studio's
redistributable folder of the newest version in any Visual Studio (VC\Redist\MSVC\<version>\<arch>\Microsoft.VC*.CRT,
given to installer\package.ps1 as -VCRuntime; when there is none for -Arch, a warning, and package.ps1 takes the
Swift runtime's copies), and for x64 the OpenMP runtime vcomp140.dll that llama.cpp's x64 build loads from the same
folder's Microsoft.VC*.OpenMP: a PC without the Visual C++ redistributable has none. -SwiftRuntime is the folder of the Swift 6.4.3 runtime
DLLs for the package's processor (default: the installed one, which is the right one when the build machine's
processor is the package's).

The zip is made with Windows' tar.exe (bsdtar), the package folder at its top. Prints "package: <zip> <SHA-256>" last.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-package.ps1 -Arch arm64 `
    -Server ..\Linux\server\.build-zenzai\out\Products\Release-windows-aarch64 -Resources C:\ogura\models `
    -Dependencies C:\ogura\dependencies -Out C:\ogura\packages
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('arm64', 'x64')][string]$Arch,
    [Parameter(Mandatory = $true)][string]$Server,
    [Parameter(Mandatory = $true)][string]$Resources,
    [Parameter(Mandatory = $true)][string]$Dependencies,
    [Parameter(Mandatory = $true)][string]$Out,
    [string]$SwiftRuntime = "$env:LOCALAPPDATA\Programs\Swift\Runtimes\6.4.3\usr\bin",
    # Default: the Rust workspace's version (as installer\package.ps1)
    [string]$Version = ''
)
$ErrorActionPreference = 'Stop'

$windows = Split-Path -Parent $PSScriptRoot
$triple = if ($Arch -eq 'x64') { 'x86_64-pc-windows-msvc' } else { 'aarch64-pc-windows-msvc' }
$built = Join-Path $windows "rust\target\$triple\release"
if (-not $Version) {
    $workspace = Get-Content -LiteralPath (Join-Path $windows 'rust\Cargo.toml') -Raw
    $match = [regex]::Match($workspace, '(?ms)^\[workspace\.package\].*?^version\s*=\s*"([^"]+)"')
    if (-not $match.Success) { throw 'No version in [workspace.package] of rust\Cargo.toml: give -Version' }
    $Version = $match.Groups[1].Value
}
$name = "Ogura-$Version-$Arch"
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path -LiteralPath $Out).Path
$folder = Join-Path $Out $name
$zip = "$folder.zip"
if (Test-Path -LiteralPath $zip) { throw "$zip is there already" }

# Visual Studio's redistributable folders (VC\Redist\MSVC\<version>), the newest first
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$studios = @()
if (Test-Path -LiteralPath $vswhere) { $studios = @(& $vswhere -products * -prerelease -property installationPath) }
$studios += "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\BuildTools"
$redistributables = @($studios | Where-Object { $_ } | Sort-Object -Unique | ForEach-Object {
    Get-ChildItem -LiteralPath "$_\VC\Redist\MSVC" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^[0-9]+(\.[0-9]+)+$' }
} | Sort-Object { [version]$_.Name } -Descending)
$crt = $redistributables | ForEach-Object {
    Get-ChildItem "$($_.FullName)\$Arch\Microsoft.VC*.CRT\vcruntime140.dll" -ErrorAction SilentlyContinue
} | Select-Object -First 1
$vcRuntime = ''
if ($crt) {
    $vcRuntime = $crt.DirectoryName
    Write-Output "Visual C++ runtime ($Arch) from $vcRuntime"
} else {
    Write-Warning "No $Arch Visual C++ runtime in a Visual Studio redistributable folder (VC\Redist\MSVC\*\$Arch\Microsoft.VC*.CRT): the package takes the Swift runtime's copies"
}

$extra = @()
if ($Arch -eq 'x64') {
    $vcomp = $redistributables | ForEach-Object {
        Get-ChildItem "$($_.FullName)\x64\Microsoft.VC*.OpenMP\vcomp140.dll" -ErrorAction SilentlyContinue
    } | Select-Object -First 1
    if (-not $vcomp) { throw 'No x64 vcomp140.dll in a Visual Studio redistributable folder (VC\Redist\MSVC\*\x64\Microsoft.VC*.OpenMP)' }
    Write-Output "vcomp140.dll (x64) from $($vcomp.FullName), version $($vcomp.VersionInfo.FileVersion)"
    $extra = @($vcomp.FullName)
}

$arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $windows 'installer\package.ps1'),
    '-Server', $Server, '-Resources', $Resources, '-TextService', (Join-Path $built 'ogura_tsf.dll'),
    '-Dependencies', $Dependencies, '-SwiftRuntime', $SwiftRuntime, '-Version', $Version, '-Out', $folder)
# (one DLL: powershell.exe -File passes a parameter's value as one string)
if ($extra.Count -gt 0) { $arguments += @('-ExtraDlls', $extra[0]) }
# (only when there is one: Windows PowerShell 5.1 drops an empty argument)
if ($vcRuntime) { $arguments += @('-VCRuntime', $vcRuntime) }
& powershell.exe @arguments
if ($LASTEXITCODE -ne 0) { throw "package.ps1 failed: exit $LASTEXITCODE" }

$nonAscii = @(Get-ChildItem -LiteralPath $folder -Recurse | Where-Object { $_.FullName -match '[^\x20-\x7E]' })
if ($nonAscii.Count -gt 0) { throw "Paths that are not ASCII in the package (a zip tool may spell them otherwise): $($nonAscii[0].FullName)" }
Push-Location $Out
try {
    & tar.exe -a -c -f "$name.zip" $name
    if ($LASTEXITCODE -ne 0) { throw "tar could not make $zip (exit $LASTEXITCODE)" }
} finally {
    Pop-Location
}
$item = Get-Item -LiteralPath $zip
$sha = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Output ("{0}: {1:N0} bytes" -f $item.Name, $item.Length)
Write-Output "package: $zip $sha"
