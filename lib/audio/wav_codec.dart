import 'dart:typed_data';

/// Decoded PCM audio (mono, 16 kHz, normalized Float32 in [-1, 1]).
class DecodedPcm {
  final Float32List samples;
  final int sampleRate;
  final int originalChannels;
  final int originalSampleRate;
  final int bitsPerSample;

  const DecodedPcm({
    required this.samples,
    required this.sampleRate,
    required this.originalChannels,
    required this.originalSampleRate,
    required this.bitsPerSample,
  });

  int get durationMs => (samples.length * 1000 / sampleRate).round();
}

/// Pure-Dart WAV parser + encoder (PCM 8/16/24/32-bit & IEEE float 32-bit,
/// any channel count, linear resample to 16 kHz mono).
class WavCodec {
  WavCodec._();

  static const int targetSampleRate = 16000;

  static DecodedPcm? decodeTo16kMono(Uint8List bytes) {
    if (bytes.length < 44) return null;
    final bd = ByteData.sublistView(bytes);
    // RIFF header
    final riff = String.fromCharCodes(bytes.sublist(0, 4));
    final wave = String.fromCharCodes(bytes.sublist(8, 12));
    if (riff != 'RIFF' || wave != 'WAVE') return null;

    int? fmtAudioFormat;
    int? channels;
    int? sampleRate;
    int? bitsPerSample;
    int? dataOffset;
    int? dataLength;

    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final size = bd.getUint32(offset + 4, Endian.little);
      final body = offset + 8;
      if (id == 'fmt ' && body + 16 <= bytes.length) {
        fmtAudioFormat = bd.getUint16(body, Endian.little);
        channels = bd.getUint16(body + 2, Endian.little);
        sampleRate = bd.getUint32(body + 4, Endian.little);
        bitsPerSample = bd.getUint16(body + 14, Endian.little);
        // WAVE_FORMAT_EXTENSIBLE (0xFFFE): real format is in the sub-format GUID
        if (fmtAudioFormat == 0xFFFE && size >= 40 && body + 26 <= bytes.length) {
          fmtAudioFormat = bd.getUint16(body + 24, Endian.little);
        }
      } else if (id == 'data') {
        dataOffset = body;
        dataLength = size;
        if (body + size > bytes.length) dataLength = bytes.length - body;
        break;
      }
      offset = body + size + (size % 2);
    }

    if (fmtAudioFormat == null ||
        channels == null ||
        sampleRate == null ||
        bitsPerSample == null ||
        dataOffset == null ||
        dataLength == null ||
        channels <= 0 ||
        sampleRate <= 0) {
      return null;
    }

    final bytesPerSample = bitsPerSample ~/ 8;
    if (bytesPerSample <= 0) return null;
    final frameSize = bytesPerSample * channels;
    final frameCount = dataLength ~/ frameSize;
    if (frameCount <= 0) return null;

    final mono = Float32List(frameCount);
    for (var f = 0; f < frameCount; f++) {
      var sum = 0.0;
      for (var c = 0; c < channels; c++) {
        final pos = dataOffset + f * frameSize + c * bytesPerSample;
        double v;
        if (fmtAudioFormat == 3 && bitsPerSample == 32) {
          v = bd.getFloat32(pos, Endian.little);
        } else if (fmtAudioFormat == 1 && bitsPerSample == 16) {
          v = bd.getInt16(pos, Endian.little) / 32768.0;
        } else if (fmtAudioFormat == 1 && bitsPerSample == 8) {
          v = (bd.getUint8(pos) - 128) / 128.0;
        } else if (fmtAudioFormat == 1 && bitsPerSample == 24) {
          var value = bd.getUint8(pos) | (bd.getUint8(pos + 1) << 8) | (bd.getUint8(pos + 2) << 16);
          if (value & 0x800000 != 0) value -= 0x1000000;
          v = value / 8388608.0;
        } else if (fmtAudioFormat == 1 && bitsPerSample == 32) {
          v = bd.getInt32(pos, Endian.little) / 2147483648.0;
        } else {
          return null; // unsupported codec
        }
        sum += v;
      }
      mono[f] = (sum / channels).clamp(-1.0, 1.0);
    }

    final resampled = sampleRate == targetSampleRate ? mono : resample(mono, sampleRate, targetSampleRate);
    return DecodedPcm(
      samples: resampled,
      sampleRate: targetSampleRate,
      originalChannels: channels,
      originalSampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
    );
  }

  /// Linear-interpolation resampler.
  static Float32List resample(Float32List input, int fromRate, int toRate) {
    if (fromRate == toRate || input.isEmpty) return input;
    final ratio = fromRate / toRate;
    final outLength = (input.length / ratio).floor();
    final out = Float32List(outLength);
    for (var i = 0; i < outLength; i++) {
      final src = i * ratio;
      final i0 = src.floor();
      final i1 = (i0 + 1).clamp(0, input.length - 1);
      final frac = src - i0;
      out[i] = input[i0] * (1 - frac) + input[i1] * frac;
    }
    return out;
  }

  /// Encodes Float32 mono PCM as a 16-bit WAV file.
  static Uint8List encodeWav16(Float32List samples, {int sampleRate = targetSampleRate}) {
    final dataLength = samples.length * 2;
    final out = Uint8List(44 + dataLength);
    final bd = ByteData.sublistView(out);
    out.setRange(0, 4, 'RIFF'.codeUnits);
    bd.setUint32(4, 36 + dataLength, Endian.little);
    out.setRange(8, 12, 'WAVE'.codeUnits);
    out.setRange(12, 16, 'fmt '.codeUnits);
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little); // PCM
    bd.setUint16(22, 1, Endian.little); // mono
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, sampleRate * 2, Endian.little);
    bd.setUint16(32, 2, Endian.little);
    bd.setUint16(34, 16, Endian.little);
    out.setRange(36, 40, 'data'.codeUnits);
    bd.setUint32(40, dataLength, Endian.little);
    var pos = 44;
    for (final s in samples) {
      final v = (s.clamp(-1.0, 1.0) * 32767).round();
      bd.setInt16(pos, v, Endian.little);
      pos += 2;
    }
    return out;
  }
}
