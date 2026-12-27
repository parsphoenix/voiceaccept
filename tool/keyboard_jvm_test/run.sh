#!/usr/bin/env bash
# Runs the pure-Kotlin FlorisBoard keyboard model tests on the JVM (no Android
# device / emulator needed). Requires the kotlinc compiler jars from the Gradle
# distribution and org.json (test-only, not bundled in the APK).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
JDK="${JAVA_HOME:-/workspace/android-build/jdk}"
JL="${KOTLIN_LIB:-/workspace/android-build/gradle/lib}"
STDLIB="${KOTLIN_STDLIB:-$(ls /workspace/android-build/gradle-home/wrapper/dists/gradle-8.7-bin/*/gradle-8.7/lib/kotlin-stdlib-1.9.22.jar | head -1)}"
JSON_JAR="${JSON_JAR:-$HERE/json-20240303.jar}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
"$JDK/bin/java" -cp "$JL/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect \
  -classpath "$STDLIB:$JSON_JAR" -d "$OUT" \
  "$ROOT/android/app/src/main/kotlin/com/parsgrand/voiceaccept/keyboard/FlorisKeyCode.kt" \
  "$ROOT/android/app/src/main/kotlin/com/parsgrand/voiceaccept/keyboard/FlorisKeyData.kt" \
  "$ROOT/android/app/src/main/kotlin/com/parsgrand/voiceaccept/keyboard/FlorisKeyboardLayouts.kt" \
  "$ROOT/android/app/src/main/kotlin/com/parsgrand/voiceaccept/WaveformMath.kt" \
  "$HERE/FlorisKeyboardTest.kt"
"$JDK/bin/java" -cp "$OUT:$STDLIB:$JSON_JAR" FlorisKeyboardTestKt
