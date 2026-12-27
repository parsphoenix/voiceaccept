package com.parsgrand.voiceaccept

/**
 * JNI declarations for libvoicewhisper.so (whisper.cpp 1.9.6 built with the Android NDK).
 * Symbol names follow Java_com_parsgrand_voiceaccept_WhisperNative_*.
 */
object WhisperNative {
    init {
        System.loadLibrary("voicewhisper")
    }

    external fun nativeInit(modelPath: String, threads: Int): Long
    external fun nativeFree(ctx: Long)

    external fun nativeTranscribe(
        ctx: Long,
        samples: FloatArray,
        language: String,
        prompt: String,
        threads: Int,
        beamSize: Int,
        temperature: Float,
    ): String

    external fun nativeTranscribeJson(
        ctx: Long,
        samples: FloatArray,
        language: String,
        prompt: String,
        threads: Int,
        beamSize: Int,
        temperature: Float,
        singleSegment: Boolean,
        noContext: Boolean,
    ): String

    external fun nativeSystemInfo(): String
}
