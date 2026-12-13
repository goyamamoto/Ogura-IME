<#
.SYNOPSIS
Puts together the preview's package: a folder with install.cmd/install.ps1, uninstall.cmd/uninstall.ps1, and in files\
everything that goes into C:\Program Files\Ogura, with a list of the files and their SHA-256.

.DESCRIPTION
Run on the machine that built the server and the text service. What goes into files\:

  ogura-server.exe, the DLLs built with it (onnxruntime, llama.cpp), its resource bundles (*.bundle, or *.resources
    from the native build system)
  the Swift runtime DLLs it loads (Windows Swift has no stable ABI: the same version's)
  the Visual C++ runtime (msvcp140.dll, msvcp140_1.dll, vcruntime140.dll; for x64 vcruntime140_1.dll too) from
    -VCRuntime, Visual Studio's redistributable folder (VC\Redist\MSVC\<version>\<arch>\Microsoft.VC*.CRT): each
    is to be as new as the copy the Swift runtime ships beside itself, which its DLLs were built for, or newer.
    Without -VCRuntime those copies are taken, with a warning
  -ExtraDlls: what the server's DLLs need that neither the build nor the Swift runtime has (x64: vcomp140.dll, the
    OpenMP runtime that llama.cpp's x64 build loads, from Visual Studio's redistributable folder)
  resources\        the models (the models package's contents)
  ogura_tsf.dll     the text service
  LICENSE (Ogura's, at the top of the tree), THIRD_PARTY_NOTICES.md (Windows\: the text service's parts from
    azooKey-Windows), copyright (Windows\packaging: what the package holds and its licences), copyright-models
    (Linux\packaging: the models', the same files as the Linux models package's)
  licenses\         the licence texts copyright names: from Ogura\Resources\Licenses (the Mac app's, for the parts the
    server has too), from Windows\packaging\licenses, and from the archives of -Dependencies (ONNX Runtime's LICENSE
    and ThirdPartyNotices.txt, llama.cpp's llama.cpp.txt), whose DLLs are to be the server's
  VERSION           the version, by default the one of the Rust workspace (rust\Cargo.toml, [workspace.package])

files\manifest.txt lists each file (relative path, size, SHA-256); install.ps1 checks the files against it, and
uninstall.ps1 removes what it lists.

The licence texts are checked against copyright: each file under licenses\ or resources\ it names is in files\, and each
file in licenses\ is named there.

Before the list is written, every program and DLL in files\ is checked with dumpbin: it is to be for the server's
machine, and each DLL it names (/dependents) is to be in files\ or a part of Windows. A DLL of the Visual C++ redistributable (vcruntime, msvcp, vcomp, concrt,
vccorlib) does not count as a part of Windows even when this machine has it in System32: a PC without the
redistributable has none.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
# From Windows\ of the tree, after the builds of docs\development.md
powershell -NoProfile -ExecutionPolicy Bypass -File installer\package.ps1 `
    -Server ..\Linux\server\.build-zenzai\out\Products\Release-windows-aarch64 `
    -Resources C:\ogura\models -TextService rust\target\release\ogura_tsf.dll -Dependencies C:\ogura\dependencies `
    -Out C:\ogura\package\Ogura-1.1.5-preview-arm64
#>
param(
    [Parameter(Mandatory = $true)][string]$Server,
    [Parameter(Mandatory = $true)][string]$Resources,
    [Parameter(Mandatory = $true)][string]$TextService,
    # The folder tools\dependencies.ps1 filled (onnxruntime-<arch>, llama-<arch>) for the server's processor: the
    # licence files of the archives the server's ONNX Runtime and llama.cpp DLLs came from
    [Parameter(Mandatory = $true)][string]$Dependencies,
    # The settings program (rust\ogura-settings); default: ogura-settings.exe beside the text service's DLL (the same
    # cargo build's folder)
    [string]$Settings = '',
    # Default: the Rust workspace's version (rust\Cargo.toml), which the text service and the settings program carry
    [string]$Version = '',
    [Parameter(Mandatory = $true)][string]$Out,
    [string]$SwiftRuntime = "$env:LOCALAPPDATA\Programs\Swift\Runtimes\6.4.3\usr\bin",
    # Visual Studio's redistributable folder of the Visual C++ runtime for the server's processor
    # (VC\Redist\MSVC\<version>\<arch>\Microsoft.VC*.CRT); default: the Swift runtime's copies
    [string]$VCRuntime = '',
    # More DLLs for files\ (full paths)
    [string[]]$ExtraDlls = @()
)

$ErrorActionPreference = 'Stop'

# What ogura-server.exe loads from the Swift runtime (dumpbin /dependents, followed through each DLL, Swift 6.4.3)
$SwiftDlls = @(
    'BlocksRuntime.dll', 'dispatch.dll', 'Foundation.dll', 'FoundationEssentials.dll',
    'FoundationInternationalization.dll', '_FoundationICU.dll', 'swiftCore.dll', 'swiftCRT.dll', 'swiftDispatch.dll',
    'swiftObservation.dll', 'swiftSynchronization.dll', 'swiftWinSDK.dll', 'swift_Concurrency.dll',
    'swift_RegexParser.dll', 'swift_StringProcessing.dll'
)
# The Visual C++ runtime the Swift runtime, ONNX Runtime and llama.cpp load
$VCDlls = @('msvcp140.dll', 'msvcp140_1.dll', 'vcruntime140.dll')
# x64 only: onnxruntime.dll and llama.cpp's DLLs need it, and a PC without the Visual C++ redistributable has none
$VCDllsX64 = @('vcruntime140_1.dll')
# Beside the server: ONNX Runtime 1.23.2 (System32 has an older onnxruntime.dll), llama.cpp and every ggml DLL of its
# build (the x64 AVX2 build has ggml-rpc.dll too)
$ServerDlls = @('onnxruntime.dll', 'llama.dll')
# The Mac app's licence texts (Ogura\Resources\Licenses) of the parts the server has too, for licenses\; the others
# that are in the tree come from Windows\packaging\licenses
$MacLicenses = @(
    'LICENSE-azooKey-on-macOS.txt', 'LICENSE-AzooKeyKanaKanjiConverter.txt', 'LICENSE-apache-2.0.txt',
    'LICENSE-cc-by-sa-4.0.txt', 'LICENSE-Jinja.txt', 'LICENSE-swift-tokenizers.txt', 'LICENSE-SwiftyMarisa.txt',
    'LICENSE-swift-collections.txt', 'LICENSE-swift-algorithms.txt', 'LICENSE-swift-numerics.txt'
)
# Windows\ of the tree, and the tree's top (Ogura's LICENSE, Linux\packaging, the Mac app's licence texts)
$Windows = Split-Path -Parent $PSScriptRoot
$Tree = Split-Path -Parent $Windows
$MacLicenseFolder = Join-Path $Tree 'Ogura\Resources\Licenses'
if (-not $Version) {
    $workspace = Get-Content -LiteralPath (Join-Path $Windows 'rust\Cargo.toml') -Raw
    $match = [regex]::Match($workspace, '(?ms)^\[workspace\.package\].*?^version\s*=\s*"([^"]+)"')
    if (-not $match.Success) { throw 'No version in [workspace.package] of rust\Cargo.toml: give -Version' }
    $Version = $match.Groups[1].Value
}

if (-not $Settings) { $Settings = Join-Path (Split-Path -Parent $TextService) 'ogura-settings.exe' }
$needed = @("$Server\ogura-server.exe", $Resources, $TextService, $Settings, $SwiftRuntime, $Dependencies, "$Tree\LICENSE",
    "$Windows\THIRD_PARTY_NOTICES.md", "$Windows\packaging\copyright", "$Windows\packaging\licenses",
    "$Tree\Linux\packaging\copyright-models") + @($MacLicenses | ForEach-Object { Join-Path $MacLicenseFolder $_ })
foreach ($path in $needed) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Not found: $path" }
}
# The models the server reads, as the Linux models package checks them (Linux/packaging/build_models_deb.sh): a folder of an earlier version (1.1.4 had no whole.onnx and no common_words.tsv)
# would be packaged without a word, and the server would quietly do without them
$NeededResources = @(
    'ggml-model-Q5_K_M.gguf', 'genmai\ggml-model-Q5_K_M.gguf', 'ScriptModel\tagger.bin', 'ScriptModel\capital_names.tsv',
    'ScriptModel\common_words.tsv', 'ReadingJudge\judge.onnx', 'ReadingJudge\whole.onnx', 'ReadingJudge\tokenizer.json',
    'Dictionary\supplement\supplement.louds', 'WordCuts\phrases.tsv'
)
$lacking = @($NeededResources | Where-Object {
    $file = Get-Item -LiteralPath (Join-Path $Resources $_) -ErrorAction SilentlyContinue
    -not $file -or $file.Length -eq 0
})
if ($lacking.Count -gt 0) { throw "Not in the models folder ${Resources}, or empty: $($lacking -join ', ')" }
if ([System.IO.Path]::GetFileName($TextService) -ne 'ogura_tsf.dll') { throw "The text service DLL is to be named ogura_tsf.dll: $TextService" }
if (Test-Path -LiteralPath $Out) { throw "$Out exists: give a new folder" }

# dumpbin of any Visual Studio with the C++ tools (Build Tools, or the full one of a CI runner), for this machine's
# processor: vswhere knows where they are
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$studios = @()
if (Test-Path -LiteralPath $vswhere) { $studios = @(& $vswhere -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.Tools.ARM64 -requiresAny -property installationPath) }
$studios += "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\BuildTools"
$hostFolder = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'Hostarm64\arm64' } else { 'Hostx64\x64' }
$dumpbin = $studios | Where-Object { $_ } | ForEach-Object {
    Get-ChildItem "$_\VC\Tools\MSVC\*\bin\$hostFolder\dumpbin.exe" -ErrorAction SilentlyContinue
} | Select-Object -First 1
if (-not $dumpbin) { throw 'No dumpbin.exe (Visual Studio with the C++ tools) to check the programs and DLLs with' }
# The machine a program or DLL is for, as dumpbin names it (x64, ARM64; ARM64X, which ARM64 processes load too, is
# taken for ARM64: the ARM64 Visual C++ runtime is ARM64X)
function Get-Machine([string]$Path) {
    $line = & $dumpbin.FullName /nologo /headers $Path | Select-String 'machine \((x64|ARM64)\)' | Select-Object -First 1
    if (-not $line) { throw "Neither x64 nor ARM64 in the headers of $Path" }
    $line.Matches[0].Groups[1].Value
}
$machine = Get-Machine "$Server\ogura-server.exe"

# The archives of the server's ONNX Runtime and llama.cpp, for their licence files: the DLLs beside the server are to
# be theirs
$arch = if ($machine -eq 'ARM64') { 'arm64' } else { 'x64' }
$onnxRuntimeFolder = Join-Path $Dependencies "onnxruntime-$arch"
$llamaFolder = Join-Path $Dependencies "llama-$arch"
function Get-Sha256([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
foreach ($pair in @(@("$Server\onnxruntime.dll", "$onnxRuntimeFolder\lib\onnxruntime.dll"), @("$Server\llama.dll", "$llamaFolder\llama.dll"))) {
    if (-not (Test-Path -LiteralPath $pair[1])) { throw "Not found: $($pair[1])" }
    if ((Get-Sha256 $pair[0]) -ne (Get-Sha256 $pair[1])) { throw "$($pair[0]) is not the file of $($pair[1]): give the -Dependencies the server was built with" }
}
$FromArchives = @(
    @{ Source = "$onnxRuntimeFolder\LICENSE"; Name = 'LICENSE-onnxruntime.txt' },
    @{ Source = "$onnxRuntimeFolder\ThirdPartyNotices.txt"; Name = 'ThirdPartyNotices-onnxruntime.txt' },
    @{ Source = "$llamaFolder\llama.cpp.txt"; Name = 'LICENSE-llama.cpp.txt' }
)
foreach ($file in $FromArchives) {
    if (-not (Test-Path -LiteralPath $file.Source)) { throw "Not found: $($file.Source)" }
}

$files = Join-Path $Out 'files'
New-Item -ItemType Directory -Force -Path $files | Out-Null

Copy-Item -LiteralPath "$Server\ogura-server.exe" -Destination $files
foreach ($dll in $ServerDlls) { Copy-Item -LiteralPath "$Server\$dll" -Destination $files }
Get-ChildItem -LiteralPath $Server -File -Filter 'ggml*.dll' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $files }
# The resource bundles: *.bundle from Swift Build, *.resources from the native build system (the x64 cross-build)
Get-ChildItem -LiteralPath $Server -Directory | Where-Object { $_.Name -like '*.bundle' -or $_.Name -like '*.resources' } |
    ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $files -Recurse }
foreach ($dll in $SwiftDlls) {
    $source = Join-Path $SwiftRuntime $dll
    if (-not (Test-Path -LiteralPath $source)) { throw "Not in the Swift runtime: $source" }
    Copy-Item -LiteralPath $source -Destination $files
}
# The Visual C++ runtime, from -VCRuntime when given
# (FileVersionRaw: the four numbers of the version resource, which PowerShell adds to FileVersionInfo)
function Get-FileVersion([string]$Path) { (Get-Item -LiteralPath $Path).VersionInfo.FileVersionRaw }
$vcNeeded = @($VCDlls)
if ($machine -eq 'x64') { $vcNeeded += $VCDllsX64 }
if (-not $VCRuntime) { Write-Warning "No -VCRuntime (Visual Studio's redistributable folder): the Visual C++ runtime DLLs are the copies of the Swift runtime ($SwiftRuntime)" }
foreach ($dll in $vcNeeded) {
    $source = if ($VCRuntime) { Join-Path $VCRuntime $dll } else { Join-Path $SwiftRuntime $dll }
    if (-not (Test-Path -LiteralPath $source)) { throw "Not found: $source" }
    $sourceMachine = Get-Machine $source
    if ($sourceMachine -ne $machine) { throw "$source is for $sourceMachine, the server for $machine" }
    # Not older than the Swift runtime's copy (for ARM64 its folder has an x64 vcruntime140_1.dll, which is not compared)
    $swiftCopy = Join-Path $SwiftRuntime $dll
    if ($VCRuntime -and (Test-Path -LiteralPath $swiftCopy) -and (Get-Machine $swiftCopy) -eq $machine -and (Get-FileVersion $source) -lt (Get-FileVersion $swiftCopy)) {
        throw "$source ($(Get-FileVersion $source)) is older than the Swift runtime's $dll ($(Get-FileVersion $swiftCopy))"
    }
    Write-Output "$dll $(Get-FileVersion $source) from $(Split-Path -Parent $source)"
    Copy-Item -LiteralPath $source -Destination $files
}
foreach ($dll in $ExtraDlls) {
    if (-not (Test-Path -LiteralPath $dll)) { throw "Not found: $dll" }
    Copy-Item -LiteralPath $dll -Destination $files
}
& robocopy.exe $Resources "$files\resources" /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy of the models failed: exit $LASTEXITCODE" }
Copy-Item -LiteralPath $TextService -Destination $files
Copy-Item -LiteralPath $Settings -Destination "$files\ogura-settings.exe"
Copy-Item -LiteralPath "$Tree\LICENSE", "$Windows\THIRD_PARTY_NOTICES.md", "$Windows\packaging\copyright" -Destination $files
Copy-Item -LiteralPath "$Tree\Linux\packaging\copyright-models" -Destination $files
$licenses = Join-Path $files 'licenses'
New-Item -ItemType Directory -Force -Path $licenses | Out-Null
foreach ($name in $MacLicenses) { Copy-Item -LiteralPath (Join-Path $MacLicenseFolder $name) -Destination $licenses }
Get-ChildItem -LiteralPath "$Windows\packaging\licenses" -File | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $licenses }
foreach ($file in $FromArchives) { Copy-Item -LiteralPath $file.Source -Destination (Join-Path $licenses $file.Name) }
Set-Content -LiteralPath "$files\VERSION" -Value $Version -Encoding ASCII

# copyright and the licence texts in step: what it names under licenses\ and resources\ is in files\ (a list there goes
# on with bare names: "licenses\A.txt, B.txt"), and each file in licenses\ is named
$copyrightText = Get-Content -LiteralPath "$files\copyright" -Raw
$named = @([regex]::Matches($copyrightText, '(?:licenses|resources)\\[\w\\.-]*\w') | ForEach-Object { $_.Value })
$named += @([regex]::Matches($copyrightText, '(?<=, )LICENSE-[\w.-]+\.txt') | ForEach-Object { "licenses\$($_.Value)" })
$absent = @($named | Sort-Object -Unique | Where-Object { -not (Test-Path -LiteralPath (Join-Path $files $_)) })
if ($absent.Count -gt 0) { throw "copyright names what the package does not have: $($absent -join ', ')" }
$unnamed = @(Get-ChildItem -LiteralPath $licenses -File | Where-Object { $named -notcontains "licenses\$($_.Name)" } | ForEach-Object { $_.Name })
if ($unnamed.Count -gt 0) { throw "In licenses\ but not named in copyright: $($unnamed -join ', ')" }

# The scripts: in the package, and (uninstall) in files\ too, so that the installed folder can undo itself
foreach ($script in 'install.ps1', 'install.cmd', 'uninstall.ps1', 'uninstall.cmd') {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $script) -Destination $Out
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'uninstall.ps1'), (Join-Path $PSScriptRoot 'uninstall.cmd') -Destination $files

# Every DLL the programs and DLLs in files\ name is in files\ or a part of Windows
$redistributable = '^(vcruntime|msvcp|vcomp|concrt|vccorlib)'
$missing = @()
foreach ($binary in (Get-ChildItem -LiteralPath $files -File | Where-Object { $_.Extension -eq '.exe' -or $_.Extension -eq '.dll' })) {
    $binaryMachine = Get-Machine $binary.FullName
    if ($binaryMachine -ne $machine) { throw "$($binary.Name) is for $binaryMachine, the server for $machine" }
    $names = & $dumpbin.FullName /nologo /dependents $binary.FullName | Select-String '^\s+\S+\.dll\s*$' | ForEach-Object { $_.Line.Trim() }
    foreach ($name in $names) {
        if (Test-Path -LiteralPath (Join-Path $files $name)) { continue }
        if ($name -like 'api-ms-*' -or $name -like 'ext-ms-*') { continue }
        if ($name -notmatch $redistributable -and (Test-Path -LiteralPath "$env:SystemRoot\System32\$name")) { continue }
        $missing += "$name (named by $($binary.Name))"
    }
}
if ($missing.Count -gt 0) { throw "Not in the package and not a part of Windows: $($missing -join ', ')" }

# The list, last: every file under files\ but itself
$root = (Resolve-Path -LiteralPath $files).Path
$lines = Get-ChildItem -LiteralPath $root -Recurse -File | Sort-Object FullName | ForEach-Object {
    $relative = $_.FullName.Substring($root.Length + 1)
    "{0}`t{1}`t{2}" -f $relative, $_.Length, (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
}
[System.IO.File]::WriteAllLines("$root\manifest.txt", [string[]]$lines, (New-Object System.Text.UTF8Encoding($false)))
$size = (Get-ChildItem -LiteralPath $root -Recurse -File | Measure-Object -Property Length -Sum).Sum
Write-Output ("Package in {0}: {1} files, {2:N0} bytes" -f $Out, ($lines.Count + 1), $size)
