package com.parsgrand.voiceaccept

/**
 * JNI declarations for libvoiceaudiocpp.so → libaudiocpp.so (audio.cpp C API,
 * TinyASR GGUF family only). libaudiocpp.so must be loaded first so the
 * dynamic linker finds it from the same native library directory.
 */
object AudioCppNative {
    init {
        System.loadLibrary("audiocpp")
        System.loadLibrary("voiceaudiocpp")
    }

    external fun nativeVersion(): String
    external fun nativeLastError(): String
    external fun nativeInit(modelPath: String, threads: Int): Long
    external fun nativeFree(handle: Long)
    external fun nativeLanguages(handle: Long): String
    external fun nativeFamily(handle: Long): String
    external fun nativeTranscribeJson(handle: Long, samples: FloatArray, language: String, beams: Int): String
}
