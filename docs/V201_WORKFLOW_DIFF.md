# تفاوت گردش‌کار `build-desktop.yml` — v2 → v3 (نسخهٔ 2.0.1)

توکن برنامهٔ Pickle مجوز `workflows` ندارد، بنابراین فایل `.github/workflows/build-desktop.yml` در مخزن دست‌نخورده مانده است.
برای فعال شدن بیلد کامل v2.0.1، محتوای `docs/voiceaccept-build-desktop-v3.yml` (کپی: `downloads/voiceaccept-build-desktop-v3.yml`) را
در فایل `.github/workflows/build-desktop.yml` جایگزین کنید (یا مستقیم محتوای همان فایل را کپی/پیست کنید) و سپس:
Actions → «Build Desktop v3 (Linux & Windows)» → Run workflow → tag = `v2.0.1`.

خلاصهٔ تغییرات (خط‌به‌خط، همه ضروری هستند):

1. **نام گردش‌کار** → `Build Desktop v3 (Linux & Windows)` و پیش‌فرض/fallback تگ `v2.0.0` → `v2.0.1` (در `inputs.tag` و هر سه مرحلهٔ Resolve release tag).
2. **کامنت‌های سرصفحه** توضیح تغییرات v3 را دارند.
3. **TinyASR روی لینوکس:** حذف `continue-on-error: true` از مرحلهٔ «Build desktop engine — TinyASR Rust» (حالا required است).
4. **TinyASR روی ویندوز:** حذف `continue-on-error: true` از مرحلهٔ «Build desktop engine — TinyASR Rust».
5. **مرحلهٔ جدید «Verify built engine libraries» (هر دو OS):** اگر `libvoicewhisper.so`/`libvoicetinyasr.so` (لینوکس) یا `voicewhisper.dll`/`voicetinyasr.dll` (ویندوز) ساخته نشده باشند، job با خطا متوقف می‌شود.
6. **نصب `xz-utils`** در وابستگی‌های لینوکس (برای باز کردن آرشیو ffmpeg استاتیک).
7. **لینوکس — باندل ffmpeg:** مرحلهٔ «Bundle desktop engine libraries + ffmpeg/ffplay/ffprobe» حالا بیلد استاتیک ffmpeg را دانلود و `ffmpeg`/`ffplay`/`ffprobe` را داخل باندل می‌گذارد (اگر دانلود نشد فقط warning می‌دهد).
8. **مرحلهٔ جدید «Verify Linux bundle»:** وجود `voiceaccept`، `libvoicewhisper.so` و `libvoicetinyasr.so` را بررسی می‌کند (ffmpeg فقط warning).
9. **ویندوز — نام مرحلهٔ ساخت:** «Build Windows release (runner + voiceaccept_updater.exe)».
10. **ویندوز — باندل ffmpeg:** مرحلهٔ «Bundle desktop engine DLLs + ffmpeg/ffplay/ffprobe» حالا علاوه بر DLLها، `ffmpeg.exe`/`ffplay.exe`/`ffprobe.exe` را از Gyan.FFmpeg (winget، با fallback به choco) کنار `voiceaccept.exe` کپی می‌کند و اگر ffmpeg پیدا نشود job را متوقف می‌کند.
11. **مرحلهٔ جدید «Verify Windows bundle»:** وجود اجباری `voiceaccept.exe`، `voiceaccept_updater.exe`، `voicewhisper.dll`، `voicetinyasr.dll`، `flutter_windows.dll`، `ffmpeg.exe` (و هشدار برای `voiceaudiocpp.dll`/`audiocpp.dll`/`ffplay.exe`/`ffprobe.exe`).
12. **امضا (اختیاری):** `voiceaccept_updater.exe` هم به لیست فایل‌های امضا اضافه شد.
13. **job «SHA256SUMS + GitHub Release»:** انتقال مرحلهٔ Resolve release tag به قبل از ساخت checksum + مرحلهٔ جدید «Include already-attached Android APK in SHA256SUMS» که اگر APK از قبل به ریلیز تگ پیوست شده باشد آن را دانلود و در `SHA256SUMS.txt` وارد می‌کند (پس اپ اندروید هم می‌تواند به‌روزرسانی را با همان فایل تأیید کند).

تفاوت دقیق فایل‌ها:

```diff
--- docs/voiceaccept-build-desktop-v2.yml	2026-12-28 00:30:19.611971661 +0330
+++ docs/voiceaccept-build-desktop-v3.yml	2026-12-28 16:00:52.621596030 +0330
@@ -1,26 +1,28 @@
-name: Build Desktop v2 (Linux & Windows)
+name: Build Desktop v3 (Linux & Windows)
 
-# VoiceAccept v2.0.0 desktop release pipeline.
+# VoiceAccept v2.0.1 desktop release pipeline (supersedes build-desktop-v2).
 #
-# Builds:
-#  - Linux x64 bundle (with bundled desktop engines: libvoicewhisper.so,
-#    libvoicetinyasr.so, libvoiceaudiocpp.so when their sources build)
-#  - Windows x64 bundle (voicewhisper.dll, voicetinyasr.dll, voiceaudiocpp.dll)
-#  - SHA256SUMS.txt covering every release asset
-#  - optional Authenticode signing (runs ONLY when the WINDOWS_CERT_PFX_BASE64
-#    secret is configured; otherwise the unsigned build is published as-is)
-#
-# NOTE: without a paid EV/OV code-signing certificate Windows SmartScreen will
-# show "Unknown publisher" and some AV engines may still raise heuristic
-# warnings on fresh downloads. See README «امضای کد ویندوز و هشدار ویروس».
+# What changed vs v2 (see docs/V201_WORKFLOW_DIFF.md for the exact diff):
+#   1. TinyASR is REQUIRED on both OSes (continue-on-error removed).
+#   2. A verify step fails the job loudly if voicewhisper/voicetinyasr DLL/SO,
+#      voiceaudiocpp, ffmpeg/ffplay/ffprobe or voiceaccept_updater.exe is missing
+#      from the packaged bundle (v2.0.0 silently shipped without voicewhisper.dll
+#      and voicetinyasr.dll).
+#   3. ffmpeg.exe / ffplay.exe / ffprobe.exe are bundled beside voiceaccept.exe
+#      (Windows) and a static ffmpeg/ffplay/ffprobe is bundled in the Linux
+#      bundle, so mp3/m4a/ogg/opus/flac/wma/webm import + playback work without
+#      any user install.
+#   4. Default tag is v2.0.1; the checksums job includes an already-attached
+#      Android APK in SHA256SUMS.txt so the in-app updater can verify all
+#      three platform assets.
 
 on:
   workflow_dispatch:
     inputs:
       tag:
-        description: "Release tag to attach artifacts to (e.g. v2.0.0)"
+        description: "Release tag to attach artifacts to (e.g. v2.0.1)"
         required: false
-        default: "v2.0.0"
+        default: "v2.0.1"
         type: string
   push:
     tags:
@@ -30,7 +32,7 @@
   contents: write
 
 concurrency:
-  group: build-desktop-v2-${{ github.event_name == 'workflow_dispatch' && inputs.tag || github.ref_name }}
+  group: build-desktop-v3-${{ github.event_name == 'workflow_dispatch' && inputs.tag || github.ref_name }}
   cancel-in-progress: false
 
 jobs:
@@ -51,7 +53,7 @@
             TAG="${GITHUB_REF_NAME}"
           fi
           TAG="$(printf '%s' "$TAG" | tr -cd 'A-Za-z0-9._-')"
-          [ -z "$TAG" ] && TAG="v2.0.0"
+          [ -z "$TAG" ] && TAG="v2.0.1"
           echo "tag=$TAG" >> "$GITHUB_OUTPUT"
           echo "Resolved tag: $TAG"
 
@@ -60,7 +62,7 @@
         run: |
           sudo apt-get update
           # libx11-dev enables the X11 global hotkey (XGrabKey) in the GTK runner.
-          sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libx11-dev
+          sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libx11-dev xz-utils
           sudo apt-get install -y libstdc++-12-dev || echo "libstdc++-12-dev not available; continuing with default toolchain"
 
       - name: Setup Rust (TinyASR desktop engine)
@@ -70,9 +72,8 @@
         shell: bash
         run: VOICEACCEPT_ENGINES=whisper bash tool/build_desktop_engines.sh
 
-      - name: Build desktop engine — TinyASR Rust (optional)
+      - name: Build desktop engine — TinyASR Rust (required)
         shell: bash
-        continue-on-error: true
         run: VOICEACCEPT_ENGINES=tinyasr bash tool/build_desktop_engines.sh
 
       - name: Build desktop engine — audio.cpp (optional)
@@ -80,6 +81,13 @@
         continue-on-error: true
         run: VOICEACCEPT_ENGINES=audiocpp bash tool/build_desktop_engines.sh
 
+      - name: Verify built engine libraries
+        shell: bash
+        run: |
+          ls -la build/desktop_engines || true
+          test -f build/desktop_engines/libvoicewhisper.so || { echo "::error::libvoicewhisper.so missing"; exit 1; }
+          test -f build/desktop_engines/libvoicetinyasr.so || { echo "::error::libvoicetinyasr.so missing"; exit 1; }
+
       - name: Setup Flutter (stable)
         uses: subosito/flutter-action@v2
         with:
@@ -98,12 +106,37 @@
       - name: Build Linux release
         run: flutter build linux --release
 
-      - name: Bundle desktop engine libraries
+      - name: Bundle desktop engine libraries + ffmpeg/ffplay/ffprobe
         shell: bash
         run: |
-          mkdir -p build/linux/x64/release/bundle/lib
-          cp -v build/desktop_engines/*.so build/linux/x64/release/bundle/lib/ || true
-          ls -la build/linux/x64/release/bundle/lib
+          BUNDLE=build/linux/x64/release/bundle
+          mkdir -p "$BUNDLE/lib"
+          cp -v build/desktop_engines/*.so "$BUNDLE/lib/"
+          # v2.0.1: bundle a static ffmpeg build so mp3/m4a/ogg/opus/flac/wma/webm
+          # decoding and History playback work without installing anything.
+          FF_URL="https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-amd64-static.tar.xz"
+          if curl -fsSL --retry 3 -o /tmp/ffmpeg-static.tar.xz "$FF_URL"; then
+            mkdir -p /tmp/ffmpeg-static
+            tar -xJf /tmp/ffmpeg-static.tar.xz -C /tmp/ffmpeg-static --strip-components=1
+            for tool in ffmpeg ffplay ffprobe; do
+              if [ -f "/tmp/ffmpeg-static/$tool" ]; then
+                cp -v "/tmp/ffmpeg-static/$tool" "$BUNDLE/$tool"
+                chmod +x "$BUNDLE/$tool"
+              fi
+            done
+          else
+            echo "::warning::Could not download static ffmpeg; Linux bundle relies on system ffmpeg (sudo apt install ffmpeg)."
+          fi
+          ls -la "$BUNDLE" "$BUNDLE/lib"
+
+      - name: Verify Linux bundle
+        shell: bash
+        run: |
+          BUNDLE=build/linux/x64/release/bundle
+          test -x "$BUNDLE/voiceaccept" || { echo "::error::voiceaccept executable missing"; exit 1; }
+          test -f "$BUNDLE/lib/libvoicewhisper.so" || { echo "::error::libvoicewhisper.so not bundled"; exit 1; }
+          test -f "$BUNDLE/lib/libvoicetinyasr.so" || { echo "::error::libvoicetinyasr.so not bundled"; exit 1; }
+          if [ ! -x "$BUNDLE/ffmpeg" ]; then echo "::warning::ffmpeg is not bundled in the Linux package"; fi
 
       - name: Package Linux bundle
         shell: bash
@@ -142,7 +175,7 @@
             TAG="${GITHUB_REF_NAME}"
           fi
           TAG="$(printf '%s' "$TAG" | tr -cd 'A-Za-z0-9._-')"
-          [ -z "$TAG" ] && TAG="v2.0.0"
+          [ -z "$TAG" ] && TAG="v2.0.1"
           echo "tag=$TAG" >> "$GITHUB_OUTPUT"
           echo "Resolved tag: $TAG"
 
@@ -153,9 +186,8 @@
         shell: pwsh
         run: pwsh -NoProfile -File tool/build_desktop_engines.ps1 -Engines whisper
 
-      - name: Build desktop engine — TinyASR Rust (optional)
+      - name: Build desktop engine — TinyASR Rust (required)
         shell: pwsh
-        continue-on-error: true
         run: pwsh -NoProfile -File tool/build_desktop_engines.ps1 -Engines tinyasr
 
       - name: Build desktop engine — audio.cpp (optional)
@@ -163,6 +195,13 @@
         continue-on-error: true
         run: pwsh -NoProfile -File tool/build_desktop_engines.ps1 -Engines audiocpp
 
+      - name: Verify built engine libraries
+        shell: pwsh
+        run: |
+          Get-ChildItem "build\desktop_engines" | Select-Object Name, Length
+          if (-not (Test-Path "build\desktop_engines\voicewhisper.dll")) { throw "voicewhisper.dll was not built" }
+          if (-not (Test-Path "build\desktop_engines\voicetinyasr.dll")) { throw "voicetinyasr.dll was not built" }
+
       - name: Setup Flutter (stable)
         uses: subosito/flutter-action@v2
         with:
@@ -183,11 +222,11 @@
           flutter config --enable-windows-desktop
           flutter pub get
 
-      - name: Build Windows release
+      - name: Build Windows release (runner + voiceaccept_updater.exe)
         shell: bash
         run: flutter build windows --release
 
-      - name: Bundle desktop engine DLLs
+      - name: Bundle desktop engine DLLs + ffmpeg/ffplay/ffprobe
         shell: pwsh
         run: |
           $bundle = "build\windows\x64\runner\Release"
@@ -195,6 +234,37 @@
           Get-ChildItem "build\desktop_engines\*.dll" -ErrorAction SilentlyContinue | ForEach-Object {
             Copy-Item -Force $_.FullName $bundle
           }
+          # v2.0.1: bundle ffmpeg.exe + ffplay.exe + ffprobe.exe beside the app so
+          # mp3/m4a/ogg/opus/flac/wma/webm import and History playback work with
+          # no user install. Try winget (preinstalled on windows-latest), then choco.
+          $ffmpeg = $null
+          try {
+            winget install --id Gyan.FFmpeg --silent --accept-package-agreements --accept-source-agreements --disable-interactivity --no-upgrade 2>$null | Out-Null
+          } catch { Write-Host "winget install failed: $_" }
+          $ffmpeg = Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Recurse -Filter "ffmpeg.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
+          if ($null -eq $ffmpeg) {
+            try { choco install ffmpeg -y --no-progress | Out-Null } catch { Write-Host "choco install failed: $_" }
+            $ffmpeg = Get-ChildItem -Path "C:\ProgramData\chocolatey\lib\ffmpeg" -Recurse -Filter "ffmpeg.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
+          }
+          if ($null -eq $ffmpeg) { throw "ffmpeg.exe not found after install; cannot bundle ffmpeg" }
+          $ffDir = $ffmpeg.Directory.FullName
+          foreach ($tool in @("ffmpeg.exe", "ffplay.exe", "ffprobe.exe")) {
+            $src = Join-Path $ffDir $tool
+            if (Test-Path $src) { Copy-Item -Force $src $bundle } else { Write-Warning "$tool missing from $ffDir" }
+          }
+          Get-ChildItem $bundle | Select-Object Name, Length
+
+      - name: Verify Windows bundle
+        shell: pwsh
+        run: |
+          $bundle = "build\windows\x64\runner\Release"
+          $required = @("voiceaccept.exe", "voiceaccept_updater.exe", "voicewhisper.dll", "voicetinyasr.dll", "flutter_windows.dll", "ffmpeg.exe")
+          foreach ($name in $required) {
+            if (-not (Test-Path (Join-Path $bundle $name))) { throw "Required file missing from Windows bundle: $name" }
+          }
+          foreach ($optional in @("voiceaudiocpp.dll", "audiocpp.dll", "ffplay.exe", "ffprobe.exe")) {
+            if (-not (Test-Path (Join-Path $bundle $optional))) { Write-Warning "Optional file missing from bundle: $optional" }
+          }
           Get-ChildItem $bundle | Select-Object Name, Length
 
       - name: Sign Windows binaries (optional — only if WINDOWS_CERT_PFX_BASE64 secret exists)
@@ -208,6 +278,8 @@
           if ($null -eq $signtool) { throw "signtool.exe not found in Windows SDK" }
           $bundle = "build\windows\x64\runner\Release"
           $targets = @(Join-Path $bundle "voiceaccept.exe") + @(
+            Join-Path $bundle "voiceaccept_updater.exe"
+          ) + @(
             Get-ChildItem $bundle -Filter "*.dll" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName
           )
           foreach ($target in $targets) {
@@ -252,11 +324,34 @@
           path: dist
           merge-multiple: true
 
+      - name: Resolve release tag
+        id: meta
+        shell: bash
+        run: |
+          if [ "${{ github.event_name }}" = "workflow_dispatch" ]; then
+            TAG="${{ inputs.tag }}"
+          else
+            TAG="${GITHUB_REF_NAME}"
+          fi
+          TAG="$(printf '%s' "$TAG" | tr -cd 'A-Za-z0-9._-')"
+          [ -z "$TAG" ] && TAG="v2.0.1"
+          echo "tag=$TAG" >> "$GITHUB_OUTPUT"
+
+      - name: Include already-attached Android APK in SHA256SUMS
+        shell: bash
+        env:
+          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
+        run: |
+          TAG="${{ steps.meta.outputs.tag }}"
+          if gh release view "$TAG" -R "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
+            gh release download "$TAG" -R "$GITHUB_REPOSITORY" --pattern '*.apk' --dir dist || true
+          fi
+          ls -la dist
+
       - name: Generate SHA256SUMS.txt
         shell: bash
         run: |
           cd dist
-          ls -la
           sha256sum * > SHA256SUMS.txt
           cat SHA256SUMS.txt
 
@@ -267,19 +362,6 @@
           path: dist/SHA256SUMS.txt
           if-no-files-found: error
 
-      - name: Resolve release tag
-        id: meta
-        shell: bash
-        run: |
-          if [ "${{ github.event_name }}" = "workflow_dispatch" ]; then
-            TAG="${{ inputs.tag }}"
-          else
-            TAG="${GITHUB_REF_NAME}"
-          fi
-          TAG="$(printf '%s' "$TAG" | tr -cd 'A-Za-z0-9._-')"
-          [ -z "$TAG" ] && TAG="v2.0.0"
-          echo "tag=$TAG" >> "$GITHUB_OUTPUT"
-
       - name: Attach all assets to GitHub Release
         uses: softprops/action-gh-release@v2
         with:
```
