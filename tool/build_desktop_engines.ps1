# Builds the VoiceAccept v2.0.0 desktop native engines for Windows x64:
#   voicewhisper.dll   (whisper.cpp, vendored v1.9.6)
#   voicetinyasr.dll   (TinyASR Rust, dkaraush/tinyasr, C API)
#   voiceaudiocpp.dll  (audio.cpp 0xShug0/audio.cpp, tinyasr family only)
#
# Usage (from the repository root):
#   pwsh -NoProfile -File tool/build_desktop_engines.ps1
# Env:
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

function Copy-Out([string]$pattern) {
  $found = Get-ChildItem -Path $Work -Recurse -Filter $pattern -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -eq $found) { Write-Warning "artifact $pattern not found"; return }
  Copy-Item -Force $found.FullName (Join-Path $Out $found.Name)
  Write-Host "  -> $(Join-Path $Out $found.Name)"
}

if (Has-Engine "whisper") {
  Write-Host "== Building voicewhisper (whisper.cpp)"
  cmake -S "$Root\desktop\native" -B "$Work\whisper" -DCMAKE_BUILD_TYPE=Release -DVOICEACCEPT_BUILD_WHISPER=ON -A x64
  cmake --build "$Work\whisper" --target voicewhisper --config Release --parallel
  Copy-Out "voicewhisper.dll"
}

if (Has-Engine "tinyasr") {
  Write-Host "== Building voicetinyasr (TinyASR Rust)"
  $Src = Join-Path $Work "tinyasr-src"
  if (-not (Test-Path (Join-Path $Src "Cargo.toml"))) {
    git clone --depth 1 https://github.com/dkaraush/tinyasr.git $Src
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
  try { cargo build --release --features c-api } finally { Pop-Location }
  $staticLib = Join-Path $BuildSrc "target\release\tinyasr.lib"
  if (-not (Test-Path $staticLib)) {
    $staticLib = Join-Path $BuildSrc "target\release\libtinyasr.a"
  }
  if (Test-Path $staticLib) {
    cmake -S "$Root\desktop\native" -B "$Work\tinyasr" -DCMAKE_BUILD_TYPE=Release `
      -DTINYASR_STATIC_LIB="$staticLib" -DTINYASR_INCLUDE_DIR="$BuildSrc\include" -A x64
    cmake --build "$Work\tinyasr" --target voicetinyasr --config Release --parallel
    Copy-Out "voicetinyasr.dll"
  } else {
    Write-Warning "tinyasr static library was not produced; skipping voicetinyasr"
  }
}

if (Has-Engine "audiocpp") {
  Write-Host "== Building voiceaudiocpp (audio.cpp)"
  $Src = Join-Path $Work "audiocpp-src"
  if (-not (Test-Path (Join-Path $Src "CMakeLists.txt"))) {
    git clone --depth 1 --recursive https://github.com/0xShug0/audio.cpp.git $Src
  }
  $CoreBuild = Join-Path $Work "audiocpp-core"
  cmake -S $Src -B $CoreBuild -DCMAKE_BUILD_TYPE=Release -A x64 `
    -DAUDIOCPP_MODEL_SET=custom -DAUDIOCPP_MODELS=tinyasr -DAUDIOCPP_BUILD_C_API=ON `
    -DENGINE_ENABLE_OPENMP=OFF -DGGML_OPENMP=OFF -DENGINE_ENABLE_LLAMAFILE=OFF `
    -DENGINE_ENABLE_NATIVE_CPU=OFF -DENGINE_ENABLE_NEON=OFF
  cmake --build $CoreBuild --target audiocpp --config Release --parallel
  $audioDll = Get-ChildItem -Path $CoreBuild -Recurse -Filter "audiocpp.dll" -File -ErrorAction SilentlyContinue | Select-Object -First 1
  $audioLib = Get-ChildItem -Path $CoreBuild -Recurse -Filter "audiocpp.lib" -File -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -ne $audioLib -and $null -ne $audioDll) {
    Copy-Item -Force $audioDll.FullName (Join-Path $Out $audioDll.Name)
    cmake -S "$Root\desktop\native" -B "$Work\audiocpp" -DCMAKE_BUILD_TYPE=Release `
      -DAUDIOCPP_LIB="$($audioLib.FullName)" -DAUDIOCPP_INCLUDE_DIR="$Src\include" -A x64
    cmake --build "$Work\audiocpp" --target voiceaudiocpp --config Release --parallel
    Copy-Out "voiceaudiocpp.dll"
  } else {
    Write-Warning "audiocpp library was not produced; skipping voiceaudiocpp"
  }
}

Write-Host "== Desktop engine outputs in ${Out}:"
Get-ChildItem $Out | Format-Table Name, Length
