param(
    [string]$ReleaseDir = (Join-Path (Split-Path -Parent $PSScriptRoot) "app\build\windows\x64\runner\Release"),
    [string]$OutputZip = (Join-Path (Split-Path -Parent $PSScriptRoot) "Kotobashu-windows-x64.zip")
)

$ErrorActionPreference = "Stop"

$ReleaseDir = (Resolve-Path -LiteralPath $ReleaseDir).Path
$OutputDir = Split-Path -Parent $OutputZip
$OutputZip = Join-Path $OutputDir (Split-Path -Leaf $OutputZip)
$StagingRoot = Join-Path $env:TEMP "kotobashu-package"
$StagingDir = Join-Path $StagingRoot "release-clean"

function Write-Step($Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Fail($Text) { Write-Host "ERROR: $Text" -ForegroundColor Red }

if (Test-Path $StagingDir) {
    Remove-Item -LiteralPath $StagingDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $StagingDir | Out-Null
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

Write-Step "Copying release files"
$excludeDirs = @()
Get-ChildItem -LiteralPath $ReleaseDir -Directory | Where-Object { $_.Name -like 'engines.old.*' -or $_.Name -like '*.old.*' } | ForEach-Object {
    $excludeDirs += $_.FullName
    Write-Host "Excluding stale directory: $($_.Name)"
}

Copy-Item -Path (Join-Path $ReleaseDir '*') -Destination $StagingDir -Recurse -Force -ErrorAction Stop

foreach ($excluded in $excludeDirs) {
    $rel = $excluded.Substring($ReleaseDir.Length).TrimStart('\')
    $candidate = Join-Path $StagingDir $rel
    if (Test-Path -LiteralPath $candidate) {
        Remove-Item -LiteralPath $candidate -Recurse -Force
    }
}

foreach ($required in @(
    "kotoba.exe",
    "flutter_windows.dll",
    "onnxruntime.dll",
    "sherpa-onnx-c-api.dll",
    "engines\llama-bin\llama-server.exe",
    "engines\tinyasr\libkotoba_tinyasr.dll"
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $StagingDir $required))) {
        Write-Fail "Required file is missing: $required"
        exit 1
    }
}

if (Test-Path -LiteralPath (Join-Path $StagingDir 'engines\whisper-bin')) {
    Write-Fail "Stale engines\whisper-bin found; this build must ship TinyASR only."
    exit 1
}

$stale = @(Get-ChildItem -LiteralPath $StagingDir -Recurse -Directory | Where-Object { $_.Name -like 'engines.old.*' -or $_.Name -like '*.old.*' })
if ($stale.Count -gt 0) {
    Write-Fail "Stale engine/backup directories remain in the package."
    $stale | ForEach-Object { Write-Host $_.FullName }
    exit 1
}

if (Test-Path $OutputZip) {
    Remove-Item -LiteralPath $OutputZip -Force
}

Write-Step "Creating ZIP"
Compress-Archive -Path (Join-Path $StagingDir '*') -DestinationPath $OutputZip -Force
$sizeMb = [math]::Round((Get-Item $OutputZip).Length / 1MB, 1)
$sha = (Get-FileHash -Path $OutputZip -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "Created: $OutputZip"
Write-Host "Size MB: $sizeMb"
Write-Host "SHA-256: $sha"