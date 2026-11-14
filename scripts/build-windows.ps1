param(
    [switch]$SkipDependencyCheck
)

$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
$AppDir = Join-Path $RepoRoot "app"
$EngineRelease = "kotobashu-engines-v1"
$EngineAsset = "kotobashu-engines-windows-x64.zip"
$EngineSha256 = "E80E613A3FC804595A4AF1F1454938498D3C75CE1F39FF773DA4C27D1EE2C48E"
$EngineUrl = "https://github.com/finestcrtn/kotobashu/releases/download/$EngineRelease/$EngineAsset"
$EngineDir = Join-Path $AppDir "build\windows\x64\runner\Release\engines"
$TempDir = Join-Path $env:TEMP "kotobashu-build"
$Archive = Join-Path $TempDir $EngineAsset

function Write-Step($Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Fail($Text) { Write-Host "ERROR: $Text" -ForegroundColor Red }

function Require-Command($Name, $InstallHint) {
    if (Get-Command $Name -ErrorAction SilentlyContinue) { return }
    Write-Fail "$Name is not installed or not on PATH."
    Write-Host $InstallHint
    exit 1
}

if (-not $SkipDependencyCheck) {
    Write-Step "Checking dependencies"
    Require-Command "flutter" "Install Flutter stable (3.47+) from https://docs.flutter.dev/get-started/install/windows and add flutter/bin to PATH."
    Require-Command "cmake" "Install CMake 3.16+ or the Visual Studio CMake component. Flutter's Windows build also needs the Visual Studio C++ workload."
    $vsWhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vsWhere) {
        $vs = & $vsWhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if (-not $vs) {
            Write-Fail "Visual Studio C++ tools were not found."
            Write-Host "Install Visual Studio 2022 with the 'Desktop development with C++' workload."
            exit 1
        }
    }
}

New-Item -ItemType Directory -Force -Path $TempDir | Out-Null

Write-Step "Fetching pinned engine bundle"
if (-not (Test-Path $Archive)) {
    $apiHeaders = @{ 'User-Agent' = 'kotobashu-build' }
    if ($env:GITHUB_TOKEN) { $apiHeaders['Authorization'] = "Bearer $($env:GITHUB_TOKEN)" }
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/finestcrtn/kotobashu/releases/tags/$EngineRelease" -Headers $apiHeaders
    $asset = $release.assets | Where-Object { $_.name -eq $EngineAsset } | Select-Object -First 1
    if (-not $asset) { throw "Engine asset $EngineAsset was not found in release $EngineRelease." }
    $downloadHeaders = @{ 'User-Agent' = 'kotobashu-build'; 'Accept' = 'application/octet-stream' }
    if ($env:GITHUB_TOKEN) { $downloadHeaders['Authorization'] = "Bearer $($env:GITHUB_TOKEN)" }
    Invoke-WebRequest -Uri $asset.url -OutFile $Archive -Headers $downloadHeaders -UseBasicParsing
}
$actual = (Get-FileHash -Path $Archive -Algorithm SHA256).Hash
if ($actual -ne $EngineSha256) {
    Write-Fail "Engine archive checksum mismatch."
    Write-Host "Expected: $EngineSha256"
    Write-Host "Actual:   $actual"
    exit 1
}

Write-Step "Staging engines"
$ReleaseDir = Split-Path -Parent $EngineDir
foreach ($stale in @(Get-ChildItem -LiteralPath $ReleaseDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'engines.old.*' })) {
    try {
        Remove-Item -LiteralPath $stale.FullName -Recurse -Force -ErrorAction Stop
    } catch {
        $tempStale = Join-Path $TempDir "stale-engines-$([Guid]::NewGuid().ToString('N'))"
        Move-Item -LiteralPath $stale.FullName -Destination $tempStale -Force
        Write-Host "Moved stale engine backup out of the release directory to $tempStale"
    }
}
if (Test-Path $EngineDir) {
    try {
        Remove-Item -LiteralPath $EngineDir -Recurse -Force -ErrorAction Stop
    } catch {
        $backup = Join-Path $TempDir "engine-backup-$([DateTime]::UtcNow.Ticks)"
        Move-Item -LiteralPath $EngineDir -Destination $backup -Force
        Write-Host "Could not delete the previous engine directory; moved it outside the release tree to $backup"
    }
}
New-Item -ItemType Directory -Force -Path $EngineDir | Out-Null
Expand-Archive -Path $Archive -DestinationPath (Split-Path -Parent $EngineDir) -Force

# Windows CMake output can place whisper binaries under Release/. Normalize the
# bundle so the app's resolver finds them in engines/whisper-bin.
$whisperRelease = Join-Path $EngineDir "whisper-bin\Release"
if (Test-Path $whisperRelease) {
    Copy-Item -Path "$whisperRelease\*" -Destination (Join-Path $EngineDir "whisper-bin") -Recurse -Force
}

foreach ($required in @(
    "engines\llama-bin\llama-server.exe",
    "engines\whisper-bin\whisper-cli.exe",
    "engines\whisper-bin\whisper-vad-speech-segments.exe"
)) {
    if (-not (Test-Path (Join-Path $AppDir "build\windows\x64\runner\Release\$required"))) {
        # The bundle is staged before the app build; check the staging directory.
    }
}
if (-not (Test-Path (Join-Path $EngineDir "llama-bin\llama-server.exe"))) { Write-Fail "llama-server.exe missing"; exit 1 }
if (-not (Test-Path (Join-Path $EngineDir "whisper-bin\whisper-cli.exe"))) { Write-Fail "whisper-cli.exe missing"; exit 1 }
if (-not (Test-Path (Join-Path $EngineDir "whisper-bin\whisper-vad-speech-segments.exe"))) { Write-Fail "whisper-vad-speech-segments.exe missing"; exit 1 }

Write-Step "Building application"
Push-Location $AppDir
try {
    flutter pub get
    flutter build windows --release
} finally {
    Pop-Location
}

$exe = Join-Path $AppDir "build\windows\x64\runner\Release\kotoba.exe"
if (-not (Test-Path $exe)) {
    Write-Fail "Build finished but kotoba.exe was not produced."
    exit 1
}
Write-Host "Build complete: $exe" -ForegroundColor Green