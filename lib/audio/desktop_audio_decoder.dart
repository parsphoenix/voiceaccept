import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../system_integration/desktop_tools.dart';
import 'wav_codec.dart';

class DesktopAudioDecodeException implements Exception {
  final String message;
  final String? detail;

  DesktopAudioDecodeException(this.message, {this.detail});

  @override
  String toString() => detail == null || detail!.isEmpty ? message : '$message — $detail';
}

class DesktopDecodedAudio {
  final Float32List samples;
  final int sampleRate;
  final int durationMs;
  final String name;

  /// `wav` (pure Dart) or `ffmpeg` (external CLI decoder).
  final String decoder;

  const DesktopDecodedAudio({
    required this.samples,
    required this.sampleRate,
    required this.durationMs,
    required this.name,
    required this.decoder,
  });
}

/// Desktop file decoding into the 16 kHz mono Float32 PCM the transcription
/// pipeline expects.
///
/// - WAV files (PCM 8/16/24/32-bit and IEEE float 32, any channel count) are
///   decoded with the pure-Dart [WavCodec] — no external tool needed.
/// - Every other format (`.mp3`, `.ogg`, `.opus`, `.m4a`, `.flac`, `.webm`, …)
///   is decoded with `ffmpeg` when it is installed on `PATH`:
///   `ffmpeg -v error -i <file> -f f32le -ac 1 -ar 16000 -`.
///   When `ffmpeg` is missing, a clear Persian error explains what to install.
class DesktopAudioDecoder {
  DesktopAudioDecoder._();

  static Future<DesktopDecodedAudio> decodeFile(
    String path, {
    String? name,
    DesktopToolchain? toolchain,
  }) async {
    final file = File(path);
    if (!await file.exists()) {
      throw DesktopAudioDecodeException('فایل صوتی پیدا نشد', detail: path);
    }
    final displayName = name ?? p.basename(path);
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw DesktopAudioDecodeException('فایل صوتی خالی است', detail: displayName);
    }

    // Fast path: pure-Dart WAV decode.
    final wav = WavCodec.decodeTo16kMono(bytes);
    if (wav != null && wav.samples.isNotEmpty) {
      return DesktopDecodedAudio(
        samples: wav.samples,
        sampleRate: WavCodec.targetSampleRate,
        durationMs: wav.durationMs,
        name: displayName,
        decoder: 'wav',
      );
    }

    final tools = toolchain ?? DesktopToolchain.detect();
    final ffmpeg = tools.ffmpegPath;
    if (ffmpeg == null) {
      final ext = p.extension(displayName).toLowerCase();
      throw DesktopAudioDecodeException(
        'فرمت ${ext.isEmpty ? 'این فایل' : ext} روی دسکتاپ بدون ffmpeg رمزگشایی نمی‌شود',
        detail: 'برای رونویسی mp3/ogg/opus/m4a/flac ابزار ffmpeg را نصب کنید '
            '(Linux: apt install ffmpeg — Windows: winget install ffmpeg) '
            'یا فایل WAV را انتخاب کنید.',
      );
    }
    return decodeWithFfmpeg(ffmpeg, path, name: displayName);
  }

  /// Runs ffmpeg and collects raw little-endian float32 mono 16 kHz PCM from
  /// stdout.
  static Future<DesktopDecodedAudio> decodeWithFfmpeg(
    String ffmpegPath,
    String path, {
    String? name,
  }) async {
    final displayName = name ?? p.basename(path);
    Process process;
    try {
      process = await Process.start(
        ffmpegPath,
        ['-v', 'error', '-i', path, '-f', 'f32le', '-ac', '1', '-ar', '16000', '-'],
        runInShell: Platform.isWindows,
      );
    } catch (e) {
      throw DesktopAudioDecodeException('اجرای ffmpeg ناموفق بود', detail: '$e');
    }

    final outChunks = <List<int>>[];
    final errChunks = <List<int>>[];
    final outDone = process.stdout.listen((d) => outChunks.add(d)).asFuture<void>();
    final errDone = process.stderr.listen((d) => errChunks.add(d)).asFuture<void>();
    // Drain stdin immediately so ffmpeg never blocks.
    try {
      await process.stdin.close();
    } catch (_) {}
    final exitCode = await process.exitCode;
    await Future.wait([outDone, errDone]);

    final stderrText = String.fromCharCodes(errChunks.expand((e) => e)).trim();
    if (exitCode != 0) {
      throw DesktopAudioDecodeException(
        'رمزگشایی فایل صوتی با ffmpeg ناموفق بود',
        detail: stderrText.isEmpty ? 'exit code $exitCode' : stderrText,
      );
    }
    final outBytes = _joinChunks(outChunks);
    if (outBytes.isEmpty) {
      throw DesktopAudioDecodeException('ffmpeg صدایی از فایل استخراج نکرد', detail: displayName);
    }
    final sampleCount = outBytes.length ~/ 4;
    final samples = Float32List(sampleCount);
    final data = ByteData.sublistView(outBytes, 0, sampleCount * 4);
    for (var i = 0; i < sampleCount; i++) {
      samples[i] = data.getFloat32(i * 4, Endian.little).clamp(-1.0, 1.0);
    }
    return DesktopDecodedAudio(
      samples: samples,
      sampleRate: 16000,
      durationMs: (sampleCount * 1000 / 16000).round(),
      name: displayName,
      decoder: 'ffmpeg',
    );
  }

  static Uint8List _joinChunks(List<List<int>> chunks) {
    var total = 0;
    for (final c in chunks) {
      total += c.length;
    }
    final out = Uint8List(total);
    var offset = 0;
    for (final c in chunks) {
      out.setRange(offset, offset + c.length, c);
      offset += c.length;
    }
    return out;
  }
}
