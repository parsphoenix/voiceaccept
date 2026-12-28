# Builds the VoiceAccept v2.0.1 desktop native engines for Windows x64:
#   voicewhisper.dll   (whisper.cpp, vendored v1.9.6)            REQUIRED
#   voicetinyasr.dll   (TinyASR Rust, dkaraush/tinyasr, C API)   REQUIRED
#   voiceaudiocpp.dll  (audio.cpp 0xShug0/audio.cpp, tinyasr)    optional
#
# v2.0.1 fixes why the v2.0.0 ZIP silently shipped without voicewhisper.dll and
# voicetinyasr.dll:
#   - whisper.cpp v1.9.6 references whisper_aneforge_* (now compiled in via
#     desktop/native/CMakeLists.txt)
#   - the TinyASR Rust static library needs the Windows system libraries
#     ws2_32/ntdll/userenv/bcrypt/advapi32/ole32/shell32 (now linked in CMake)
#   - PowerShell does not throw on a failing native command, so every cmake /
#     cargo exit code is now checked explicitly and a missing REQUIRED artifact
#     fails the build (no silent success).
#
# Usage (from the repository root):
#   pwsh -NoProfile -File tool/build_desktop_engines.ps1
# Env / params:
#   VOICEACCEPT_ENGINES = "whisper tinyasr audiocpp" (default: all)
#   VOICEACCEPT_ENGINE_OUT = build\desktop_engines
#   VOICEACCEPT_ENGINE_WORK = build\desktop_engines_work
param(
  [string]$Engines = $env:VOICEACCEPT_ENGINES,
  [string]$Out = $env:VOICEACCEPT_ENGINE_OUT,
  [string]$Work = $env:VOICEACCEPT_ENGINE_WORK
)
$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($Engines)) { $Engines = "whisper tinyasr audiocpp" }
$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if ([string]::IsNullOrWhiteSpace($Out)) { $Out = Join-Path $Root "build\desktop_engines" }
if ([string]::IsNullOrWhiteSpace($Work)) { $Work = Join-Path $Root "build\desktop_engines_work" }
New-Item -ItemType Directory -Force -Path $Out, $Work | Out-Null

function Has-Engine([string]$name) { return $Engines.Split(" ") -contains $name }

function Assert-LastExit([string]$what) {
  if ($LASTEXITCODE -ne 0) { throw "$what failed with exit code $LASTEXITCODE" }
}

# Copy-Out <pattern> [required|optional]
function Copy-Out([string]$pattern, [string]$required = "required") {
  $found = Get-ChildItem -Path $Work -Recurse -Filter $pattern -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -eq $found) {
    if ($required -eq "optional") {
      Write-Warning "optional artifact $pattern not found"
      return
    }
    throw "REQUIRED artifact $pattern was not built"
  }
  Copy-Item -Force $found.FullName (Join-Path $Out $found.Name)
  Write-Host "  -> $(Join-Path $Out $found.Name)"
}

if (Has-Engine "whisper") {
  Write-Host "== Building voicewhisper (whisper.cpp)"
  cmake -S "$Root\desktop\native" -B "$Work\whisper" -DCMAKE_BUILD_TYPE=Release -DVOICEACCEPT_BUILD_WHISPER=ON -A x64
  Assert-LastExit "cmake configure (whisper)"
  cmake --build "$Work\whisper" --target voicewhisper --config Release --parallel
  Assert-LastExit "cmake build (voicewhisper)"
  Copy-Out "voicewhisper.dll" "required"
}

if (Has-Engine "tinyasr") {
  Write-Host "== Building voicetinyasr (TinyASR Rust)"
  $Src = Join-Path $Work "tinyasr-src"
  if (-not (Test-Path (Join-Path $Src "Cargo.toml"))) {
    git clone --depth 1 https://github.com/dkaraush/tinyasr.git $Src
    Assert-LastExit "git clone tinyasr"
  }
  $BuildSrc = Join-Path $Work "tinyasr-build-src"
  if (Test-Path $BuildSrc) { Remove-Item -Recurse -Force $BuildSrc }
  New-Item -ItemType Directory -Force -Path $BuildSrc | Out-Null
  Copy-Item -Recurse (Join-Path $Src "src"), (Join-Path $Src "include"), (Join-Path $Src "Cargo.toml") $BuildSrc
  if (Test-Path (Join-Path $Src "Cargo.lock")) { Copy-Item (Join-Path $Src "Cargo.lock") $BuildSrc }
  $cargoToml = Join-Path $BuildSrc "Cargo.toml"
  $text = Get-Content -Raw $cargoToml
  if ($text -notmatch "staticlib") {
    $text = $text.Replace('crate-type = ["cdylib"]', 'crate-type = ["cdylib", "staticlib"]')
    Set-Content -Path $cargoToml -Value $text -Encoding UTF8
  }
  Push-Location $BuildSrc
  try {
    # v2.0.3: baseline x86-64 CPU for the shipped TinyASR library (no AVX2/
    # native CPU instructions — older laptops like the Fujitsu A1530 may lack them).
    if ([string]::IsNullOrWhiteSpace($env:RUSTFLAGS)) { $env:RUSTFLAGS = "-C target-cpu=x86-64" }
    cargo build --release --features c-api
    Assert-LastExit "cargo build (tinyasr)"
  } finally { Pop-Location }
  $staticLib = Join-Path $BuildSrc "target\release\tinyasr.lib"
  if (-not (Test-Path $staticLib)) {
    $staticLib = Join-Path $BuildSrc "target\release\libtinyasr.a"
  }
  if (-not (Test-Path $staticLib)) { throw "REQUIRED tinyasr static library was not produced by cargo" }
  cmake -S "$Root\desktop\native" -B "$Work\tinyasr" -DCMAKE_BUILD_TYPE=Release `
    -DTINYASR_STATIC_LIB="$staticLib" -DTINYASR_INCLUDE_DIR="$BuildSrc\include" -A x64
  Assert-LastExit "cmake configure (tinyasr)"
  cmake --build "$Work\tinyasr" --target voicetinyasr --config Release --parallel
  Assert-LastExit "cmake build (voicetinyasr)"
  Copy-Out "voicetinyasr.dll" "required"
}

if (Has-Engine "audiocpp") {
  Write-Host "== Building voiceaudiocpp (audio.cpp)"
  $Src = Join-Path $Work "audiocpp-src"
  if (-not (Test-Path (Join-Path $Src "CMakeLists.txt"))) {
    git clone --depth 1 --recursive https://github.com/0xShug0/audio.cpp.git $Src
    Assert-LastExit "git clone audio.cpp"
  }
  $CoreBuild = Join-Path $Work "audiocpp-core"
  cmake -S $Src -B $CoreBuild -DCMAKE_BUILD_TYPE=Release -A x64 `
    -DAUDIOCPP_MODEL_SET=custom -DAUDIOCPP_MODELS=tinyasr -DAUDIOCPP_BUILD_C_API=ON `
    -DENGINE_ENABLE_OPENMP=OFF -DGGML_OPENMP=OFF -DENGINE_ENABLE_LLAMAFILE=OFF `
    -DENGINE_ENABLE_NATIVE_CPU=OFF -DENGINE_ENABLE_NEON=OFF
  Assert-LastExit "cmake configure (audio.cpp)"
  cmake --build $CoreBuild --target audiocpp --config Release --parallel
  Assert-LastExit "cmake build (audiocpp core)"
  $audioDll = Get-ChildItem -Path $CoreBuild -Recurse -Filter "audiocpp.dll" -File -ErrorAction SilentlyContinue | Select-Object -First 1
  $audioLib = Get-ChildItem -Path $CoreBuild -Recurse -Filter "audiocpp.lib" -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -ne $audioLib -and $null -ne $audioDll) {
    Copy-Item -Force $audioDll.FullName (Join-Path $Out $audioDll.Name)
    cmake -S "$Root\desktop\native" -B "$Work\audiocpp" -DCMAKE_BUILD_TYPE=Release `
      -DAUDIOCPP_LIB="$($audioLib.FullName)" -DAUDIOCPP_INCLUDE_DIR="$Src\include" -A x64
    Assert-LastExit "cmake configure (voiceaudiocpp)"
    cmake --build "$Work\audiocpp" --target voiceaudiocpp --config Release --parallel
    Assert-LastExit "cmake build (voiceaudiocpp)"
    Copy-Out "voiceaudiocpp.dll" "optional"
  } else {
    Write-Warning "audiocpp library was not produced; skipping voiceaudiocpp (optional)"
  }
}

Write-Host "== Desktop engine outputs in ${Out}:"
Get-ChildItem $Out | Format-Table Name, Length
