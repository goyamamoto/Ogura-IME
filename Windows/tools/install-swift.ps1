<#
.SYNOPSIS
Installs Swift 6.4.3 for Windows (ARM64 or x64) from swift.org, checked against its SHA-256 and its signature, for the
current user, and makes it usable in the next steps of a GitHub Actions job.

.DESCRIPTION
The installer puts the toolchain, the Windows platform and the runtime into %LOCALAPPDATA%\Programs\Swift and sets the
user's Path and SDKROOT. A new session sees them; a CI job's later steps do not, so the Swift entries of the user's Path
are added to $env:GITHUB_PATH and SDKROOT to $env:GITHUB_ENV when those are there. Windows Swift has no stable ABI: the
package carries the runtime DLLs of this same version (installer\package.ps1).

swift.org publishes no checksum for the Windows installers: the SHA-256 here are those of the installers the preview was
first built with, and the Authenticode signature must be valid and Apple's. Swift brings its own Python; it needs
Visual Studio's C++ tools and a Windows SDK (docs\development.md), which it finds without vcvars.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\install-swift.ps1 -Arch arm64 -Downloads C:\ogura\downloads
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('arm64', 'x64')][string]$Arch,
    [Parameter(Mandatory = $true)][string]$Downloads,
    # Downloads and checks the installer without running it
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'

$Pinned = @{
    arm64 = @{ Sha256 = 'ef45204347252878d867549171ad54cb95f26996dbcd3b881a95809b55b914e3'
               Url = 'https://download.swift.org/swift-6.4.3-release/windows10-arm64/swift-6.4.3-RELEASE/swift-6.4.3-RELEASE-windows10-arm64.exe' }
    x64 = @{ Sha256 = 'a4f1369833f77de28dbac998c8debe1c1d6044410dc6380238ae61a0d7ce5f77'
             Url = 'https://download.swift.org/swift-6.4.3-release/windows10/swift-6.4.3-RELEASE/swift-6.4.3-RELEASE-windows10.exe' }
}
$pin = $Pinned[$Arch]

New-Item -ItemType Directory -Force -Path $Downloads | Out-Null
$installer = Join-Path $Downloads ([System.IO.Path]::GetFileName($pin.Url))
function Get-Sha256([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
if (-not (Test-Path -LiteralPath $installer) -or (Get-Sha256 $installer) -ne $pin.Sha256) {
    & curl.exe -sSfL --retry 5 -o $installer $pin.Url
    if ($LASTEXITCODE -ne 0) { throw "Download failed (curl exit $LASTEXITCODE): $($pin.Url)" }
}
$sha = Get-Sha256 $installer
if ($sha -ne $pin.Sha256) { throw "Not the expected installer: $installer has SHA-256 $sha, not $($pin.Sha256)" }
$signature = Get-AuthenticodeSignature -LiteralPath $installer
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Apple Inc\.') {
    throw "The installer's signature is not a valid one of Apple's: $($signature.Status), $($signature.SignerCertificate.Subject)"
}
Write-Output "Installer checked: $installer (SHA-256 $sha, signed by $($signature.SignerCertificate.Subject -replace ',.*', ''))"
if ($CheckOnly) { exit 0 }

$log = Join-Path $Downloads 'swift-install.log'
$process = Start-Process -FilePath $installer -ArgumentList '/quiet', '/norestart', '/log', "`"$log`"" -Wait -PassThru
# 3010: done, a restart asked for (not needed to build)
if ($process.ExitCode -ne 0 -and $process.ExitCode -ne 3010) { throw "The Swift installer exited with $($process.ExitCode) (log: $log)" }

$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$sdkRoot = [Environment]::GetEnvironmentVariable('SDKROOT', 'User')
$swiftPaths = @($userPath -split ';' | Where-Object { $_ -and $_ -match '\\Swift\\' })
if ($swiftPaths.Count -eq 0 -or -not $sdkRoot) { throw "The installer set no Swift entry in the user's Path or no SDKROOT (log: $log)" }
# (UTF-8 without a byte-order mark, which Windows PowerShell's Add-Content would write into an empty file)
$utf8 = New-Object System.Text.UTF8Encoding($false)
foreach ($entry in $swiftPaths) {
    if ($env:GITHUB_PATH) { [System.IO.File]::AppendAllText($env:GITHUB_PATH, "$entry`n", $utf8) }
    $env:Path = "$entry;$env:Path"
}
if ($env:GITHUB_ENV) { [System.IO.File]::AppendAllText($env:GITHUB_ENV, "SDKROOT=$sdkRoot`n", $utf8) }
$env:SDKROOT = $sdkRoot
Write-Output "Path: $($swiftPaths -join ';')"
Write-Output "SDKROOT: $sdkRoot"
& swift.exe --version
if ($LASTEXITCODE -ne 0) { throw "swift --version failed: exit $LASTEXITCODE" }
