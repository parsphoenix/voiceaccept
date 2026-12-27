package com.parsgrand.voiceaccept

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/**
 * Decodes an audio/video file (mp3, m4a, ogg, wav, mp4, …) to 16 kHz mono
 * Float32 PCM using MediaExtractor + MediaCodec, with a pure WAV fallback.
 */
object AudioFileDecoder {

    data class Result(val samples: FloatArray, val sampleRate: Int, val durationMs: Int)

    fun decodeTo16kMono(path: String): Result? {
        val viaCodec = try {
            decodeWithCodec(path)
        } catch (_: Throwable) {
            null
        }
        if (viaCodec != null && viaCodec.first.isNotEmpty()) {
            val (mono, rate) = viaCodec
            val resampled = if (rate == 16000) mono else resample(mono, rate, 16000)
            return Result(resampled, 16000, (resampled.size * 1000 / 16000))
        }
        val wav = try {
            decodeWav(File(path).readBytes())
        } catch (_: Throwable) {
            null
        }
        if (wav != null && wav.first.isNotEmpty()) {
            val (mono, rate) = wav
            val resampled = if (rate == 16000) mono else resample(mono, rate, 16000)
            return Result(resampled, 16000, (resampled.size * 1000 / 16000))
        }
        return null
    }

    private fun decodeWithCodec(path: String): Pair<FloatArray, Int>? {
        val extractor = MediaExtractor()
        extractor.setDataSource(path)
        var trackIndex = -1
        var format: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val f = extractor.getTrackFormat(i)
            val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) {
                trackIndex = i
                format = f
                break
            }
        }
        if (trackIndex < 0 || format == null) {
            extractor.release()
            return null
        }
        extractor.selectTrack(trackIndex)
        val mime = format.getString(MediaFormat.KEY_MIME)!!
        val inputRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) else 1
        if (channels <= 0) channels = 1

        val codec = MediaCodec.createDecoderByType(mime)
        codec.configure(format, null, null, 0)
        codec.start()

        val info = MediaCodec.BufferInfo()
        val builder = FloatBuilder(16000 * 30)
        var inputDone = false
        var outputDone = false
        var pcmEncoding = 2 // AudioFormat.ENCODING_PCM_16BIT
        var outChannels = channels
        var outRate = inputRate
        var guard = 0

        while (!outputDone && guard < 200000) {
            guard++
            if (!inputDone) {
                val inIdx = codec.dequeueInputBuffer(10_000)
                if (inIdx >= 0) {
                    val inBuf: ByteBuffer = codec.getInputBuffer(inIdx) ?: ByteBuffer.allocate(0)
                    val sampleSize = extractor.readSampleData(inBuf, 0)
                    if (sampleSize < 0) {
                        codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(inIdx, 0, sampleSize, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val outIdx = codec.dequeueOutputBuffer(info, 10_000)
            if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val outFormat = codec.outputFormat
                if (outFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                    pcmEncoding = outFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
                }
                if (outFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                    outChannels = maxOf(1, outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                }
                if (outFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                    outRate = outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                }
            } else if (outIdx >= 0) {
                val outBuf = codec.getOutputBuffer(outIdx)
                if (outBuf != null && info.size > 0) {
                    outBuf.position(info.offset)
                    outBuf.limit(info.offset + info.size)
                    outBuf.order(ByteOrder.LITTLE_ENDIAN)
                    appendPcm(outBuf, info.size, pcmEncoding, outChannels, builder)
                }
                codec.releaseOutputBuffer(outIdx, false)
                if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                    outputDone = true
                }
            }
        }
        try {
            codec.stop()
        } catch (_: Throwable) {
        }
        codec.release()
        extractor.release()
        return Pair(builder.toArray(), outRate)
    }

    private fun appendPcm(buf: ByteBuffer, size: Int, encoding: Int, channels: Int, out: FloatBuilder) {
        when (encoding) {
            android.media.AudioFormat.ENCODING_PCM_FLOAT -> {
                val fb = buf.asFloatBuffer()
                val frames = (size / 4) / channels
                for (f in 0 until frames) {
                    var sum = 0f
                    for (c in 0 until channels) sum += fb.get(f * channels + c)
                    out.add(sum / channels)
                }
            }
            3 -> { // ENCODING_PCM_24BIT_PACKED is 21, but some codecs report 3 for 32-bit? handled below
                val sb = buf.asShortBuffer()
                val frames = (size / 2) / channels
                for (f in 0 until frames) {
                    var sum = 0f
                    for (c in 0 until channels) sum += sb.get(f * channels + c) / 32768f
                    out.add(sum / channels)
                }
            }
            else -> { // 16-bit PCM
                val sb = buf.asShortBuffer()
                val frames = (size / 2) / channels
                for (f in 0 until frames) {
                    var sum = 0f
                    for (c in 0 until channels) sum += sb.get(f * channels + c) / 32768f
                    out.add(sum / channels)
                }
            }
        }
    }

    private fun decodeWav(bytes: ByteArray): Pair<FloatArray, Int>? {
        if (bytes.size < 44) return null
        if (String(bytes, 0, 4, Charsets.US_ASCII) != "RIFF") return null
        if (String(bytes, 8, 4, Charsets.US_ASCII) != "WAVE") return null
        var pos = 12
        var fmt = 1
        var channels = 1
        var rate = 16000
        var bits = 16
        var dataOffset = -1
        var dataSize = 0
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        while (pos + 8 <= bytes.size) {
            val id = String(bytes, pos, 4, Charsets.US_ASCII)
            val size = bb.getInt(pos + 4)
            val body = pos + 8
            if (id == "fmt ") {
                fmt = bb.getShort(body).toInt() and 0xFFFF
                channels = maxOf(1, bb.getShort(body + 2).toInt())
                rate = bb.getInt(body + 4)
                bits = bb.getShort(body + 14).toInt()
            } else if (id == "data") {
                dataOffset = body
                dataSize = minOf(size, bytes.size - body)
                break
            }
            pos = body + size + (size % 2)
        }
        if (dataOffset < 0 || dataSize <= 0) return null
        val bytesPerSample = bits / 8
        if (bytesPerSample <= 0) return null
        val frameSize = bytesPerSample * channels
        val frames = dataSize / frameSize
        val out = FloatArray(frames)
        for (f in 0 until frames) {
            var sum = 0f
            for (c in 0 until channels) {
                val p = dataOffset + f * frameSize + c * bytesPerSample
                val v: Float = when {
                    fmt == 3 && bits == 32 -> bb.getFloat(p)
                    bits == 16 -> bb.getShort(p) / 32768f
                    bits == 8 -> ((bytes[p].toInt() and 0xFF) - 128) / 128f
                    bits == 24 -> {
                        var value = (bytes[p].toInt() and 0xFF) or
                            ((bytes[p + 1].toInt() and 0xFF) shl 8) or
                            ((bytes[p + 2].toInt() and 0xFF) shl 16)
                        if (value and 0x800000 != 0) value = value or -0x1000000
                        value / 8388608f
                    }
                    bits == 32 -> bb.getInt(p) / 2147483648f
                    else -> 0f
                }
                sum += v
            }
            out[f] = sum / channels
        }
        return Pair(out, rate)
    }

    fun resample(input: FloatArray, fromRate: Int, toRate: Int): FloatArray {
        if (fromRate == toRate || input.isEmpty()) return input
        val ratio = fromRate.toDouble() / toRate
        val outLength = (input.size / ratio).toInt()
        if (outLength <= 0) return FloatArray(0)
        val out = FloatArray(outLength)
        for (i in 0 until outLength) {
            val src = i * ratio
            val i0 = src.toInt()
            val i1 = minOf(i0 + 1, input.size - 1)
            val frac = (src - i0).toFloat()
            out[i] = input[i0] * (1 - frac) + input[i1] * frac
        }
        return out
    }

    private class FloatBuilder(initial: Int) {
        private var data = FloatArray(maxOf(initial, 1024))
        private var size = 0

        fun add(v: Float) {
            if (size >= data.size) {
                data = data.copyOf(data.size * 2)
            }
            data[size++] = v
        }

        fun toArray(): FloatArray = data.copyOf(size)
    }
}
