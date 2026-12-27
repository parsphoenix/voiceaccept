cmake_minimum_required(VERSION 3.22.1)
project(voiceaccept_whisper C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Faster release inference: compile whisper.cpp + ggml with -O3.
add_compile_options(
    $<$<CONFIG:Release>:-O3>
    $<$<CONFIG:RelWithDebInfo>:-O3>
    $<$<CONFIG:MinSizeRel>:-O3>
)
set(CMAKE_C_FLAGS_RELEASE "-O3 -DNDEBUG")
set(CMAKE_CXX_FLAGS_RELEASE "-O3 -DNDEBUG")
set(CMAKE_C_FLAGS_RELWITHDEBINFO "-O3 -g -DNDEBUG")
set(CMAKE_CXX_FLAGS_RELWITHDEBINFO "-O3 -g -DNDEBUG")

# whisper.cpp (vendored v1.9.6 subset: include/, src/, ggml/) built as static libs
# and exposed to Kotlin through a small JNI wrapper (libvoicewhisper.so).
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(GGML_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(GGML_CCACHE OFF CACHE BOOL "" FORCE)
set(GGML_LLAMAFILE OFF CACHE BOOL "" FORCE)
set(GGML_OPENCL OFF CACHE BOOL "" FORCE)
set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
set(GGML_CUDA OFF CACHE BOOL "" FORCE)
set(GGML_METAL OFF CACHE BOOL "" FORCE)
set(GGML_SYCL OFF CACHE BOOL "" FORCE)

add_subdirectory(whisper.cpp/ggml EXCLUDE_FROM_ALL)

add_library(whisper STATIC
    whisper.cpp/src/whisper.cpp
    whisper.cpp/src/aneforge/whisper-aneforge.cpp
)
target_compile_definitions(whisper PUBLIC GGML_USE_CPU)
target_compile_definitions(whisper PRIVATE WHISPER_VERSION="1.9.6")
target_compile_options(whisper PRIVATE -O3 -ffunction-sections -fdata-sections)
target_include_directories(whisper PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/whisper.cpp/include
    ${CMAKE_CURRENT_SOURCE_DIR}/whisper.cpp/src
    ${CMAKE_CURRENT_SOURCE_DIR}/whisper.cpp/ggml/include
    ${CMAKE_CURRENT_SOURCE_DIR}/whisper.cpp/ggml/src
)
target_link_libraries(whisper PUBLIC ggml)

add_library(voicewhisper SHARED whisper_jni.cpp)
target_compile_definitions(voicewhisper PRIVATE WHISPER_VERSION="1.9.6")
target_compile_options(voicewhisper PRIVATE -O3 -ffunction-sections -fdata-sections -fvisibility=hidden)
target_link_options(voicewhisper PRIVATE
    -Wl,--gc-sections
    -Wl,--exclude-libs,ALL
    # Android 15/16 (targetSdk 36) requires 16 KB-aligned ELF LOAD segments for
    # app-bundled native libraries when extractNativeLibs=false. Without these
    # flags the NDK linker emits 4 KB (0x1000) aligned segments, which can fail
    # installation with "App not installed" on 16 KB page-size devices.
    -Wl,-z,max-page-size=16384
    -Wl,-z,common-page-size=16384
)
target_link_libraries(voicewhisper PRIVATE whisper ggml android log)

# ---------------------------------------------------------------------------
# TinyASR native (Rust dkaraush/tinyasr C API, .tzf.gz / .tzf packs)
# Prebuilt static library per ABI: prebuilt/<abi>/libtinyasr.a, built with
# rustc 1.101 (`cargo build --release --target <triple> --features c-api`;
# armeabi-v7a with -C target-feature=+neon). Wrapped by tinyasr_jni.cpp.
# ---------------------------------------------------------------------------
# Only the two phone ABIs (arm64-v8a + armeabi-v7a) ship prebuilt TinyASR and
# audio.cpp engines; the APK excludes x86/x86_64 (packaging.jniLibs.excludes).
if (ANDROID_ABI STREQUAL "arm64-v8a" OR ANDROID_ABI STREQUAL "armeabi-v7a")
set(VOICEACCEPT_PREBUILT ${CMAKE_CURRENT_SOURCE_DIR}/prebuilt/${ANDROID_ABI})

add_library(tinya_sr_static STATIC IMPORTED)
set_target_properties(tinya_sr_static PROPERTIES IMPORTED_LOCATION ${VOICEACCEPT_PREBUILT}/libtinyasr.a)

add_library(voicetinyasr SHARED tinyasr_jni.cpp)
set_target_properties(voicetinyasr PROPERTIES CXX_STANDARD 17 CXX_STANDARD_REQUIRED ON)
target_include_directories(voicetinyasr PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/prebuilt/include)
target_compile_options(voicetinyasr PRIVATE -O3 -ffunction-sections -fdata-sections -fvisibility=hidden)
target_link_options(voicetinyasr PRIVATE
    -Wl,--gc-sections
    -Wl,--exclude-libs,ALL
    -Wl,-z,max-page-size=16384
    -Wl,-z,common-page-size=16384
)
target_link_libraries(voicetinyasr PRIVATE tinya_sr_static android log dl m)

# ---------------------------------------------------------------------------
# audio.cpp C API (TinyASR GGUF family, shug0/audio.cpp)
# libaudiocpp.so is a stripped prebuilt shipped in jniLibs/<abi>/ and is loaded
# first by Kotlin (System.loadLibrary("audiocpp")); this wrapper only adds the
# JNI surface. Built with tinyasr-only model set + C API, 16 KB aligned.
# ---------------------------------------------------------------------------
add_library(audiocpp_prebuilt SHARED IMPORTED)
set_target_properties(audiocpp_prebuilt PROPERTIES
    IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libaudiocpp.so)

add_library(voiceaudiocpp SHARED audiocpp_jni.cpp)
set_target_properties(voiceaudiocpp PROPERTIES CXX_STANDARD 17 CXX_STANDARD_REQUIRED ON)
target_include_directories(voiceaudiocpp PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/prebuilt/include)
target_compile_options(voiceaudiocpp PRIVATE -O3 -ffunction-sections -fdata-sections -fvisibility=hidden)
target_link_options(voiceaudiocpp PRIVATE
    -Wl,--gc-sections
    -Wl,-z,max-page-size=16384
    -Wl,-z,common-page-size=16384
)
target_link_libraries(voiceaudiocpp PRIVATE audiocpp_prebuilt android log)
endif()  # arm64-v8a / armeabi-v7a only
