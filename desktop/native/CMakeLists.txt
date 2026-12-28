cmake_minimum_required(VERSION 3.22)
project(voiceaccept_desktop_engines LANGUAGES C CXX)

# Desktop native engines for VoiceAccept v2.0.0.
#
# Each target is optional and built only when its inputs are supplied:
#   -DVOICEACCEPT_BUILD_WHISPER=ON   (uses the vendored whisper.cpp v1.9.6)
#   -DTINYASR_STATIC_LIB=<libtinyasr.a>  (built from dkaraush/tinyasr with Rust)
#   -DAUDIOCPP_LIB=<libaudiocpp>         (built from 0xShug0/audio.cpp)
#
# Outputs (beside the executable / in bundle lib/):
#   libvoicewhisper.so|voicewhisper.dll|libvoicewhisper.dylib
#   libvoicetinyasr.so|voicetinyasr.dll|libvoicetinyasr.dylib
#   libvoiceaudiocpp.so|voiceaudiocpp.dll|libvoiceaudiocpp.dylib

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

option(VOICEACCEPT_BUILD_WHISPER "Build the whisper.cpp desktop C ABI library" OFF)
set(VOICEACCEPT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../..")
set(WHISPER_SRC "${VOICEACCEPT_ROOT}/android/app/src/main/cpp/whisper.cpp" CACHE PATH "Vendored whisper.cpp source")

if(VOICEACCEPT_BUILD_WHISPER)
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

  # v2.0.3: baseline x86-64 (SSE2 only) for the shipped whisper.cpp DLL/SO.
  # With GGML_NATIVE OFF but GGML_NATIVE_DEFAULT ON, ggml enables AVX/AVX2/
  # BMI2/FMA/F16C by default — compiling AVX2 instructions into the binary.
  # On older laptops without AVX/AVX2 (e.g. the user's Windows 10 Fujitsu
  # A1530) that crashes the process with 0xC000001D (illegal instruction)
  # the moment the library runs. Keep static instructions at baseline and let
  # ggml use its runtime CPU dispatch for anything higher.
  if(CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|AMD64|amd64")
    set(GGML_SSE42 OFF CACHE BOOL "" FORCE)
    set(GGML_AVX OFF CACHE BOOL "" FORCE)
    set(GGML_AVX_VNNI OFF CACHE BOOL "" FORCE)
    set(GGML_AVX2 OFF CACHE BOOL "" FORCE)
    set(GGML_BMI2 OFF CACHE BOOL "" FORCE)
    set(GGML_AVX512 OFF CACHE BOOL "" FORCE)
    set(GGML_AVX512_VBMI OFF CACHE BOOL "" FORCE)
    set(GGML_AVX512_VNNI OFF CACHE BOOL "" FORCE)
    set(GGML_AVX512_BF16 OFF CACHE BOOL "" FORCE)
    set(GGML_FMA OFF CACHE BOOL "" FORCE)
    set(GGML_F16C OFF CACHE BOOL "" FORCE)
  endif()

  add_subdirectory(${WHISPER_SRC}/ggml ${CMAKE_BINARY_DIR}/ggml EXCLUDE_FROM_ALL)

  # v2.0.1: whisper.cpp v1.9.6 references the ANEForge encoder hooks
  # (whisper_aneforge_*) in whisper.cpp; on Windows/Linux whisper-aneforge.cpp
  # compiles to a no-op stub that defines them. Without this file the Windows
  # link failed with 3 unresolved externals and voicewhisper.dll was silently
  # missing from the v2.0.0 ZIP.
  add_library(whisper STATIC
    ${WHISPER_SRC}/src/whisper.cpp
    ${WHISPER_SRC}/src/aneforge/whisper-aneforge.cpp
  )
  target_compile_definitions(whisper PUBLIC GGML_USE_CPU)
  target_compile_definitions(whisper PRIVATE WHISPER_VERSION="1.9.6")
  target_include_directories(whisper PUBLIC
    ${WHISPER_SRC}/include
    ${WHISPER_SRC}/src
    ${WHISPER_SRC}/ggml/include
    ${WHISPER_SRC}/ggml/src)
  target_link_libraries(whisper PUBLIC ggml)

  add_library(voicewhisper SHARED whisper/voicewhisper_capi.cpp)
  target_include_directories(voicewhisper PRIVATE ${WHISPER_SRC}/include)
  target_link_libraries(voicewhisper PRIVATE whisper ggml)
  if(NOT WIN32)
    target_link_libraries(voicewhisper PRIVATE dl pthread m)
  endif()
  set_target_properties(voicewhisper PROPERTIES OUTPUT_NAME "voicewhisper")
endif()

if(TINYASR_STATIC_LIB AND EXISTS "${TINYASR_STATIC_LIB}")
  set(TINYASR_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/tinyasr" CACHE PATH "tinyasr.h directory")
  add_library(tinya_sr_static STATIC IMPORTED)
  set_target_properties(tinya_sr_static PROPERTIES IMPORTED_LOCATION "${TINYASR_STATIC_LIB}")
  add_library(voicetinyasr SHARED tinyasr/voicetinyasr_capi.cpp)
  target_include_directories(voicetinyasr PRIVATE "${TINYASR_INCLUDE_DIR}")
  target_link_libraries(voicetinyasr PRIVATE tinya_sr_static)
  if(WIN32)
    # v2.0.1: a Rust static library linked into a C++ DLL does not pull in the
    # Windows system libraries Rust's std uses (v2.0.0 failed to link with
    # unresolved __imp_WakeByAddressSingle, __imp_closesocket, __imp_getaddrinfo,
    # __imp_NtReadFile, … so voicetinyasr.dll was missing from the ZIP).
    target_link_libraries(voicetinyasr PRIVATE
      ws2_32 ntdll userenv bcrypt advapi32 ole32 shell32 synchronization)
  else()
    target_link_libraries(voicetinyasr PRIVATE dl pthread m)
  endif()
  if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    set_target_properties(voicetinyasr PROPERTIES BUILD_RPATH "$ORIGIN")
  endif()
endif()

if(AUDIOCPP_LIB AND EXISTS "${AUDIOCPP_LIB}")
  set(AUDIOCPP_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/audiocpp" CACHE PATH "audiocpp.h directory")
  add_library(audiocpp_prebuilt UNKNOWN IMPORTED)
  set_target_properties(audiocpp_prebuilt PROPERTIES IMPORTED_LOCATION "${AUDIOCPP_LIB}")
  add_library(voiceaudiocpp SHARED audiocpp/voiceaudiocpp_capi.cpp)
  target_include_directories(voiceaudiocpp PRIVATE "${AUDIOCPP_INCLUDE_DIR}")
  target_link_libraries(voiceaudiocpp PRIVATE audiocpp_prebuilt)
  if(NOT WIN32)
    target_link_libraries(voiceaudiocpp PRIVATE dl pthread m)
  endif()
  if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    set_target_properties(voiceaudiocpp PROPERTIES BUILD_RPATH "$ORIGIN")
  endif()
endif()
