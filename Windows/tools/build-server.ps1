<#
.SYNOPSIS
Builds the conversion server (Linux\server of this tree) for Windows with Zenzai, in release, puts the DLLs it needs
beside its programs, and runs its tests.

.DESCRIPTION
-Dependencies is the folder tools\dependencies.ps1 filled for the same processor (onnxruntime-<arch>, llama-<arch>).
In Linux\server, with OGURA_ORT_DIR, OGURA_ZENZAI=1 and OGURA_LLAMA_DIR set:

  1. swift build -c release            ogura-server.exe and ogura-cli.exe in <scratch>\out\Products\Release-windows-<cpu>
  2. swift build --build-tests         the tests, in Debug-windows-<cpu>
  3. onnxruntime.dll, llama.dll and ggml*.dll copied into both folders (Windows' System32 has an older
     onnxruntime.dll of its own, which would be loaded otherwise)
  4. swift test --skip-build           with OGURA_RESOURCES = -Resources, so that the tests that open the reading judge
                                       run too

The scratch folder is .build-zenzai (arm64) or .build-x64 (x64) in Linux\server unless -Scratch names another. The x64
server can be cross-built on an ARM64 machine (--arch x86_64): Swift Build then runs Core's GitInfoPlugin tool from the
scratch's Products\<config>-windows-aarch64 but builds it for x86_64 only, so the tool of an ARM64 build of the same
tree (-HostTool, a git-info-generator.exe) is put there first; the cross-built tests do not run on the ARM64 machine
without the x64 runtime and test libraries on their Path, and are left out (-SkipTests). On an x64 machine nothing of
this is needed. Prints the release folder as its last line ("server: <folder>").

-Toolset picks Visual Studio's C++ toolset by its version (14.44, or a full one such as 14.44.35207) from the
Visual Studio that has its newest build: the MSVC of Visual Studio 2026 (14.50 and later) is for Clang 22 and later,
and its standard library stops Swift 6.4.3's clang (error STL1000). The toolset's environment (vcvarsall.bat
-vcvars_ver) is taken into this process, so that the compilers and the linker take its headers and libraries, and its
folder is given to swiftc (-visualc-tools-root) and clang (-Xmicrosoft-visualc-tools-root) too: Swift Build sets
VCToolsInstallDir to the newest MSVC of the newest Visual Studio, whatever the environment says. Without -Toolset
nothing of this is done, and Swift Build takes that newest MSVC.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-server.ps1 -Arch arm64 -Dependencies C:\ogura\dependencies -Resources C:\ogura\models
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('arm64', 'x64')][string]$Arch,
    [Parameter(Mandatory = $true)][string]$Dependencies,
    # The models, for the tests that open them (optional)
    [string]$Resources = '',
    [string]$Scratch = '',
    [switch]$SkipTests,
    # Cross-building x64 on ARM64: git-info-generator.exe of an ARM64 build of the same tree
    [string]$HostTool = '',
    # Visual Studio's C++ toolset to build with (14.44): when the newest one installed is too new for Swift's clang
    [string]$Toolset = ''
)
$ErrorActionPreference = 'Stop'

$server = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\Linux\server')).Path
$cpu = if ($Arch -eq 'x64') { 'x86_64' } else { 'aarch64' }
if (-not $Scratch) { $Scratch = if ($Arch -eq 'x64') { '.build-x64' } else { '.build-zenzai' } }
$cross = $Arch -eq 'x64' -and $env:PROCESSOR_ARCHITECTURE -eq 'ARM64'
if ($Arch -eq 'arm64' -and $env:PROCESSOR_ARCHITECTURE -ne 'ARM64') { throw 'The ARM64 server is built on an ARM64 machine' }
$archArguments = if ($cross) { @('--arch', 'x86_64') } else { @() }

$env:OGURA_ORT_DIR = (Resolve-Path -LiteralPath (Join-Path $Dependencies "onnxruntime-$Arch")).Path
$env:OGURA_LLAMA_DIR = (Resolve-Path -LiteralPath (Join-Path $Dependencies "llama-$Arch")).Path
$env:OGURA_ZENZAI = '1'
if ($Resources) { $env:OGURA_RESOURCES = (Resolve-Path -LiteralPath $Resources).Path }
Remove-Item Env:OGURA_CONVERTER -ErrorAction SilentlyContinue

$toolsetArguments = @()
if ($Toolset) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path -LiteralPath $vswhere)) { throw 'No vswhere.exe: Visual Studio is not installed' }
    $hostCpu = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
    # The newest build of the toolset that has the libraries for -Arch, in any Visual Studio with vcvarsall.bat
    $found = @(& $vswhere -products * -prerelease -property installationPath) | Where-Object { $_ } | ForEach-Object {
        $studio = $_
        Get-ChildItem -LiteralPath "$studio\VC\Tools\MSVC" -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^[0-9]+(\.[0-9]+)+$' -and ($_.Name -eq $Toolset -or $_.Name.StartsWith("$Toolset.")) } |
            Where-Object { (Test-Path -LiteralPath "$($_.FullName)\lib\$Arch") -and (Test-Path -LiteralPath "$studio\VC\Auxiliary\Build\vcvarsall.bat") } |
            ForEach-Object { [pscustomobject]@{ Studio = $studio; Folder = $_.FullName; Version = [version]$_.Name } }
    } | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $found) { throw "No MSVC toolset $Toolset with the libraries for $Arch in a Visual Studio (VC\Tools\MSVC\$Toolset*\lib\$Arch)" }
    $target = if ($hostCpu -eq $Arch) { $Arch } else { "${hostCpu}_$Arch" }
    $variables = & cmd.exe /d /c "`"$($found.Studio)\VC\Auxiliary\Build\vcvarsall.bat`" $target -vcvars_ver=$($found.Version) >nul && set"
    if ($LASTEXITCODE -ne 0) { throw "vcvarsall.bat $target -vcvars_ver=$($found.Version) failed: exit $LASTEXITCODE" }
    foreach ($line in $variables) {
        $at = $line.IndexOf('=')
        if ($at -gt 0) { [Environment]::SetEnvironmentVariable($line.Substring(0, $at), $line.Substring($at + 1), 'Process') }
    }
    $folder = "$env:VCToolsInstallDir".TrimEnd('\')
    if ($folder -ne $found.Folder) { throw "vcvarsall.bat set VCToolsInstallDir to '$env:VCToolsInstallDir', not $($found.Folder)" }
    $toolsetArguments = @('-Xswiftc', '-visualc-tools-root', '-Xswiftc', $folder, '-Xcc', '-Xmicrosoft-visualc-tools-root', '-Xcc', $folder)
    Write-Output "MSVC toolset: $folder ($target)"
}

function Invoke-Swift([string[]]$Arguments) {
    $started = Get-Date
    & swift.exe @Arguments
    $code = $LASTEXITCODE
    Write-Output ("swift {0}: exit {1} in {2:N0} s" -f ($Arguments -join ' '), $code, ((Get-Date) - $started).TotalSeconds)
    if ($code -ne 0) { throw "swift $($Arguments -join ' ') failed: exit $code" }
}
function Copy-Libraries([string]$Folder) {
    Copy-Item -LiteralPath (Join-Path $env:OGURA_ORT_DIR 'lib\onnxruntime.dll') -Destination $Folder -Force
    Get-ChildItem -LiteralPath $env:OGURA_LLAMA_DIR -File | Where-Object { $_.Name -eq 'llama.dll' -or $_.Name -like 'ggml*.dll' } |
        ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $Folder -Force }
}

Push-Location $server
try {
    $products = Join-Path $server "$Scratch\out\Products"
    if ($cross) {
        if (-not $HostTool -or -not (Test-Path -LiteralPath $HostTool)) { throw 'Cross-building x64 on ARM64 needs -HostTool (git-info-generator.exe of an ARM64 build)' }
        foreach ($config in 'Release', 'Debug') {
            $folder = Join-Path $products "$config-windows-aarch64"
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            Copy-Item -LiteralPath $HostTool -Destination $folder -Force
        }
    }
    Invoke-Swift (@('build', '-c', 'release') + $archArguments + $toolsetArguments + @('--scratch-path', $Scratch))
    $release = Join-Path $products "Release-windows-$cpu"
    Copy-Libraries $release
    if ($cross) { $SkipTests = $true; Write-Output 'Cross-built: the tests are left out here' }
    if (-not $SkipTests) {
        Invoke-Swift (@('build', '--build-tests') + $archArguments + $toolsetArguments + @('--scratch-path', $Scratch))
        Copy-Libraries (Join-Path $products "Debug-windows-$cpu")
        Invoke-Swift @('test', '--skip-build', '--scratch-path', $Scratch)
    }
} finally {
    Pop-Location
}
foreach ($program in 'ogura-server.exe', 'ogura-cli.exe') {
    if (-not (Test-Path -LiteralPath (Join-Path $release $program))) { throw "No $program in $release" }
}
Write-Output "server: $release"
