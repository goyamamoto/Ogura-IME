<#
.SYNOPSIS
Downloads and unpacks the libraries the conversion server is built with on Windows, for one processor: Microsoft's ONNX
Runtime 1.23.2 (the reading judge) and azooKey's llama.cpp b4846 (Zenzai). Each archive is checked against its SHA-256.

.DESCRIPTION
The archives go to <Folder>\downloads (one already there with the right SHA-256 is not downloaded again), and each is
unpacked into a new folder:

  <Folder>\onnxruntime-<arch>   include\, lib\onnxruntime.lib, lib\onnxruntime.dll (OGURA_ORT_DIR)
  <Folder>\llama-<arch>         llama.lib, llama.dll, ggml*.dll (OGURA_LLAMA_DIR)

  arm64  onnxruntime-win-arm64-1.23.2.zip; llama-b4846-bin-win-llvm-arm64.zip (the release's win-msvc-arm64 holds x64
         files and cannot be used)
  x64    onnxruntime-win-x64-1.23.2.zip; llama-b4846-bin-win-avx2-x64.zip (AVX2: most x64 PCs in use
         have it; its ggml-cpu.dll needs vcomp140.dll, which the package carries)

The SHA-256 of the ONNX Runtime archives are the ones GitHub records for the release; the llama.cpp release records
none, so its values are those of the archives the preview was first built with. Prints the two folders, one per line.

ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools\dependencies.ps1 -Arch arm64 -Folder C:\ogura\dependencies
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('arm64', 'x64')][string]$Arch,
    [Parameter(Mandatory = $true)][string]$Folder
)
$ErrorActionPreference = 'Stop'

$Pinned = @{
    arm64 = @(
        @{ Name = 'onnxruntime'; Sha256 = '1cfe88b6435df3b5fb0e9f6bd7d6f5df1e887b6174de7f6e2a47bab956f3f168'
           Url = 'https://github.com/microsoft/onnxruntime/releases/download/v1.23.2/onnxruntime-win-arm64-1.23.2.zip' },
        @{ Name = 'llama'; Sha256 = '351d3bd52fef81916897bcc0e277b6cd63ee12e88ebeee0f7e0507019db080d5'
           Url = 'https://github.com/azooKey/llama.cpp/releases/download/b4846/llama-b4846-bin-win-llvm-arm64.zip' }
    )
    x64 = @(
        @{ Name = 'onnxruntime'; Sha256 = '0b38df9af21834e41e73d602d90db5cb06dbd1ca618948b8f1d66d607ac9f3cd'
           Url = 'https://github.com/microsoft/onnxruntime/releases/download/v1.23.2/onnxruntime-win-x64-1.23.2.zip' },
        @{ Name = 'llama'; Sha256 = '52ad0d24305421bb011a1308fadac37a28bc74f9767b0702b20311ae0539aa5b'
           Url = 'https://github.com/azooKey/llama.cpp/releases/download/b4846/llama-b4846-bin-win-avx2-x64.zip' }
    )
}

function Get-Sha256([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }

$downloads = Join-Path $Folder 'downloads'
New-Item -ItemType Directory -Force -Path $downloads | Out-Null
foreach ($pin in $Pinned[$Arch]) {
    $archive = Join-Path $downloads ([System.IO.Path]::GetFileName($pin.Url))
    if (-not (Test-Path -LiteralPath $archive) -or (Get-Sha256 $archive) -ne $pin.Sha256) {
        & curl.exe -sSfL --retry 5 -o $archive $pin.Url
        if ($LASTEXITCODE -ne 0) { throw "Download failed (curl exit $LASTEXITCODE): $($pin.Url)" }
    }
    $sha = Get-Sha256 $archive
    if ($sha -ne $pin.Sha256) { throw "Not the expected file: $archive has SHA-256 $sha, not $($pin.Sha256)" }

    $target = Join-Path $Folder "$($pin.Name)-$Arch"
    if (Test-Path -LiteralPath $target) { throw "$target is there already: give a new folder" }
    $unpacked = "$target.unpacking"
    if (Test-Path -LiteralPath $unpacked) { Remove-Item -LiteralPath $unpacked -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $unpacked | Out-Null
    & tar.exe -xf $archive -C $unpacked
    if ($LASTEXITCODE -ne 0) { throw "tar could not unpack $archive (exit $LASTEXITCODE)" }
    # ONNX Runtime's archive has one folder at its top, llama.cpp's has the files there
    $top = @(Get-ChildItem -LiteralPath $unpacked -Force)
    if ($top.Count -eq 1 -and $top[0].PSIsContainer) {
        Move-Item -LiteralPath $top[0].FullName -Destination $target
        Remove-Item -LiteralPath $unpacked -Recurse -Force
    } else {
        Move-Item -LiteralPath $unpacked -Destination $target
    }
    Write-Output "$($pin.Name)=$target"
}
