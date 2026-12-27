plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.parsgrand.voiceaccept"
    // compileSdk stays 36 so AndroidX / Flutter plugins compile cleanly, while
    // targetSdk is pinned to 34 (Android 14): it is accepted by the installer on
    // every Android version from 7.0 to 16 without the Android 15/16
    // (targetSdk 35/36) strict-packaging installer quirks.
    compileSdk = 36
    ndkVersion = "26.3.11579264"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.parsgrand.voiceaccept"
        minSdk = 24
        targetSdk = 34
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            // whisper.cpp native library is built for the two common phone ABIs.
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    packaging {
        jniLibs {
            // Compress .so libraries in the APK and let PackageManager extract
            // them to disk during install (android:extractNativeLibs="true").
            // This is the most compatible packaging mode on every Android
            // version / OEM: no mmap or page-size install rejections.
            useLegacyPackaging = true
            // The APK must only carry complete ABIs (arm64-v8a + armeabi-v7a).
            // Stale x86/x86_64 outputs from earlier multiplatform builds used to
            // leak a lone libvoicewhisper.so into lib/x86_64, which breaks
            // installation on x86_64 devices/emulators. Exclude them outright.
            excludes += listOf("lib/x86/**", "lib/x86_64/**")
        }
    }

    signingConfigs {
        getByName("debug") {
            // Same ~/.android/debug.keystore (androiddebugkey / android) with all
            // three schemes enabled so Gradle itself emits the final APK:
            // v1 (JAR, Android 7), v2 (Android 7+), v3 (Android 9+).
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
        }
    }

    buildTypes {
        release {
            // Signing with the same debug key so `flutter run --release` and
            // sideload installs/upgrades work.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
