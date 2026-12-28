#!/usr/bin/env bash
# Reproducible APK build for VoiceAccept in this workspace environment.
# Produces a universal (arm64-v8a + armeabi-v7a) release APK that is:
#   - targetSdk 34 (Android 14) / minSdk 24 (Android 7.0) / compileSdk 36
#   - packaged with useLegacyPackaging=true -> android:extractNativeLibs="true"
#     (compressed .so files, extracted on install: most compatible across
#      Android 7-16 and every OEM installer)
#   - signed by Gradle itself with the debug keystore using v1 + v2 + v3
set -euo pipefail

export PATH=/workspace/flutter/bin:/workspace/android-build/jdk/bin:$PATH
export JAVA_HOME=/workspace/android-build/jdk
export ANDROID_HOME=/workspace/android-build/sdk
export ANDROID_SDK_ROOT=/workspace/android-build/sdk
export GRADLE_USER_HOME=/workspace/android-build/gradle-home
export TMPDIR=/workspace/tmp/flutter_tmp
mkdir -p "$TMPDIR"

VERSION=2.1.0
OUT=/workspace/downloads/VoiceAccept-v${VERSION}-release.apk
BT=/workspace/android-build/sdk/build-tools/36.0.0
READELF=/workspace/android-build/sdk/ndk/26.3.11579264/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf

cd "$(dirname "$0")"

flutter pub get
# 0 errors required; pre-existing style infos (use_super_parameters etc.) are not fatal.
flutter analyze --no-fatal-infos

# Release APK (AOT) for the two phone ABIs; Gradle aligns and signs it with
# v1+v2+v3 using ~/.android/debug.keystore (see android/app/build.gradle.kts).
flutter build apk --release --target-platform android-arm64,android-arm

RAW=build/app/outputs/flutter-apk/app-release.apk
cp "$RAW" "$OUT"
cp "$OUT" /workspace/downloads/VoiceAccept-release.apk

# Verify everything before publishing.
# --min-sdk-version 21 makes apksigner verify the v1 (JAR) scheme as well.
"$BT/apksigner" verify --min-sdk-version 21 --print-certs --verbose "$OUT"
"$BT/zipalign" -c -v 4 "$OUT" | tail -n 3

echo "== APK contents (lib/)"
python3 - "$OUT" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
print("testzip:", z.testzip())
for n in sorted(x for x in z.namelist() if x.startswith("lib/")):
    info = z.getinfo(n)
    print(f"  {n}  size={info.file_size} compressed={info.compress_size} method={info.compress_type}")
for n in ("resources.arsc", "AndroidManifest.xml"):
    info = z.getinfo(n)
    print(f"  {n}  size={info.file_size} compressed={info.compress_size} method={info.compress_type}")
PY

echo "== ELF LOAD alignment (extracted on install; still 16KB-aligned)"
rm -rf "$TMPDIR/apk-libs" && mkdir -p "$TMPDIR/apk-libs"
python3 - "$OUT" "$TMPDIR/apk-libs" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    z.extractall(sys.argv[2], members=[n for n in z.namelist() if n.startswith("lib/")])
PY
for f in $(find "$TMPDIR/apk-libs/lib" -name '*.so' | sort); do
  echo "-- $f"
  "$READELF" -l "$f" | grep -E '^  LOAD'
done

echo "== badging"
"$BT/aapt2" dump badging "$OUT" | grep -E "^(package|minSdkVersion|targetSdkVersion|application-label|native-code)" || true
"$BT/aapt2" dump xmltree --file AndroidManifest.xml "$OUT" | grep -E "extractNativeLibs|targetSdkVersion" || true
sha256sum "$OUT"
ls -la "$OUT"
