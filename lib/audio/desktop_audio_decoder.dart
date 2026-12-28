import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../system_integration/desktop_integration.dart';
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

/// Format detection + small helpers shared by the decoder, the desktop audio
/// player and the file-import UI (v2.0.1).
///
/// Android accepts many audio containers (wav/mp3/m4a/aac/ogg/opus/flac/wma/
/// webm/amr/aiff and the audio track of video files). The desktop build now
/// has the same list: WAV is decoded in pure Dart, everything else through the
/// bundled/discovered `ffmpeg`.
class DesktopAudioFormat {
  DesktopAudioFormat._();

  /// Formats the pure-Dart [WavCodec] decodes without any external tool.
  static const Set<String> wavExtensions = {'wav', 'wave'};

  /// Every container/extension ffmpeg can decode to 16 kHz mono PCM.
  static const Map<String, String> extensionAliases = {
    'wav': 'wav',
    'wave': 'wav',
    'mp3': 'mp3',
    'mpga': 'mp3',
    'm4a': 'm4a',
    'mp4': 'm4a',
    'aac': 'aac',
    'ogg': 'ogg',
    'oga': 'ogg',
    'opus': 'opus',
    'flac': 'flac',
    'wma': 'wma',
    'asf': 'wma',
    'webm': 'webm',
    'mka': 'mka',
    'mkv': 'webm',
    'mov': 'm4a',
    '3gp': 'm4a',
    'amr': 'amr',
    'aiff': 'aiff',
    'aif': 'aiff',
    'caf': 'caf',
    'm4b': 'm4a',
    'weba': 'webm',
  };

  /// Normalised format key for a file path or name (extension based).
  static String? detect(String pathOrName) {
    final ext = p.extension(pathOrName).toLowerCase().replaceFirst('.', '').trim();
    if (ext.isEmpty) return null;
    return extensionAliases[ext];
  }

  /// Sniffs the first bytes of a file when the name carries no usable
  /// extension (e.g. a downloaded attachment called `audio`).
  static String? sniffHeader(List<int> head) {
    if (head.length < 4) return null;
    bool startsWith(List<int> sig, [int offset = 0]) {
      if (head.length < offset + sig.length) return false;
      for (var i = 0; i < sig.length; i++) {
        if (head[offset + i] != sig[i]) return false;
      }
      return true;
    }

    // RIFF....WAVE
    if (startsWith([0x52, 0x49, 0x46, 0x46]) && head.length >= 12 &&
        head[8] == 0x57 && head[9] == 0x41 && head[10] == 0x56 && head[11] == 0x45) {
      return 'wav';
    }
    if (startsWith([0x66, 0x4C, 0x61, 0x43])) return 'flac'; // fLaC
    if (startsWith([0x4F, 0x67, 0x67, 0x53])) return 'ogg'; // OggS
    if (startsWith([0x1A, 0x45, 0xDF, 0xA3])) return 'webm'; // EBML
    if (startsWith([0x30, 0x26, 0xB2, 0x75])) return 'wma'; // ASF
    if (startsWith([0x49, 0x44, 0x33])) return 'mp3'; // ID3
    if (head.length >= 8 && head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70) {
      return 'm4a'; // ....ftyp
    }
    if (head[0] == 0xFF && (head[1] & 0xE0) == 0xE0) return 'mp3'; // MPEG sync
    if (startsWith([0x23, 0x21, 0x41, 0x4D, 0x52])) return 'amr'; // #!AMR
    if (startsWith([0x46, 0x4F, 0x52, 0x4D]) && head.length >= 12 &&
        head[8] == 0x41 && head[9] == 0x49 && head[10] == 0x46 && head[11] == 0x46) {
      return 'aiff'; // FORM....AIFF
    }
    return null;
  }

  /// True when this build can decode [pathOrName] (name or sniffed header).
  static bool isSupported(String pathOrName, {List<int>? head}) {
    final byName = detect(pathOrName);
    if (byName != null) return true;
    if (head != null && sniffHeader(head) != null) return true;
    return false;
  }

  static bool needsFfmpeg(String pathOrName, {List<int>? head}) {
    final format = detect(pathOrName) ?? (head != null ? sniffHeader(head) : null);
    if (format == null) return true;
    return format != 'wav';
  }

  /// Human list used in UI hints.
  static const String supportedListFa = 'wav، mp3، m4a/aac، ogg/opus، flac، wma، webm و صدای داخل ویدئو';

  /// Duration of a WAV header in milliseconds (pure Dart), or null when the
  /// header is not a parseable PCM WAV.
  static int? wavDurationMs(Uint8List head) {
    try {
      if (head.length < 44) return null;
      bool tag(int at, String ascii) {
        for (var i = 0; i < ascii.length; i++) {
          if (head[at + i] != ascii.codeUnitAt(i)) return false;
        }
        return true;
      }

      if (!tag(0, 'RIFF') || !tag(8, 'WAVE')) return null;
      int? byteRate;
      int? dataBytes;
      var offset = 12;
      while (offset + 8 <= head.length) {
        final id = String.fromCharCodes(head.sublist(offset, offset + 4));
        final size = ByteData.sublistView(head, offset + 4, offset + 8).getUint32(0, Endian.little);
        if (id == 'fmt ' && offset + 16 <= head.length) {
          byteRate = ByteData.sublistView(head, offset + 16, offset + 20).getUint32(0, Endian.little);
        } else if (id == 'data') {
          dataBytes = size;
        }
        if (byteRate != null && dataBytes != null) break;
        // Chunks are word-aligned.
        offset += 8 + size + (size.isOdd ? 1 : 0);
        if (size <= 0 || offset > 1 << 20) break;
      }
      if (byteRate == null || byteRate <= 0 || dataBytes == null || dataBytes <= 0) return null;
      return (dataBytes * 1000 / byteRate).round();
    } catch (_) {
      return null;
    }
  }
}

/// Desktop file decoding into the 16 kHz mono Float32 PCM the transcription
/// pipeline expects.
///
/// - WAV files (PCM 8/16/24/32-bit and IEEE float 32, any channel count) are
///   decoded with the pure-Dart [WavCodec] — no external tool needed.
/// - Every other format (`.mp3`, `.ogg`, `.opus`, `.m4a`, `.aac`, `.flac`,
///   `.wma`, `.webm`, video containers, …) is decoded with `ffmpeg` when it is
///   installed on `PATH` or bundled beside the executable:
///   `ffmpeg -nostdin -v error -i <file> -f f32le -ac 1 -ar 16000 -`.
///   When `ffmpeg` is missing, a clear Persian error explains what to install.
class DesktopAudioDecoder {
  DesktopAudioDecoder._();

  /// Test hook for the Windows Media Foundation decoder (`decodeAudioNative`).
  static Future<Map<String, Object?>> Function(String path)? windowsNativeDecoderOverride;

  /// ffmpeg arguments used to decode [path] into raw float32 mono 16 kHz PCM.
  static List<String> ffmpegDecodeArgs(String path) => [
        '-nostdin',
        '-v',
        'error',
        '-i',
        path,
        '-f',
        'f32le',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-',
      ];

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

    // v2.1.0: Windows native decode through Windows Media Foundation
    // (mp3/m4a/aac/wma/wav/flac and whatever codecs Windows 10 supports, e.g.
    // ogg/opus with Web Media Extensions). No ffmpeg installation needed.
    String? nativeDecodeError;
    if (Platform.isWindows) {
      try {
        final decoder = windowsNativeDecoderOverride ?? DesktopNativeBridge.decodeAudioNative;
        final map = await decoder(path);
        final decoded = decodeWindowsNativeMap(map, displayName);
        if (decoded != null) return decoded;
        nativeDecodeError = (map['error'] ?? 'empty_result').toString();
      } catch (e) {
        nativeDecodeError = '$e';
      }
    }

    final tools = toolchain ?? DesktopToolchain.detect();
    final ffmpeg = tools.ffmpegPath;
    if (ffmpeg == null) {
      final ext = p.extension(displayName).toLowerCase();
      if (nativeDecodeError != null) {
        throw DesktopAudioDecodeException(
          'رمزگشایی ${ext.isEmpty ? 'این فایل' : ext} با Media Foundation ویندوز ناموفق بود',
          detail: 'خطای دیکودر بومی: $nativeDecodeError — اگر این فرمت توسط خود ویندوز پشتیبانی نمی‌شود، '
              'ffmpeg سیستمی را نصب کنید (winget install Gyan.FFmpeg) یا فایل WAV را انتخاب کنید.',
        );
      }
      throw DesktopAudioDecodeException(
        'فرمت ${ext.isEmpty ? 'این فایل' : ext} روی دسکتاپ بدون ffmpeg رمزگشایی نمی‌شود',
        detail: 'برای رونویسی mp3/ogg/opus/m4a/flac/wma/webm ابزار ffmpeg را نصب کنید '
            '(Linux: sudo apt install ffmpeg — Windows: winget install Gyan.FFmpeg) '
            'یا فایل WAV را انتخاب کنید. در نسخهٔ رسمی v2.0.1 ویندوز/لینوکس، ffmpeg کنار برنامه بسته‌بندی شده است.',
      );
    }
    try {
      return await decodeWithFfmpeg(ffmpeg, path, name: displayName);
    } on DesktopAudioDecodeException catch (e) {
      if (nativeDecodeError != null) {
        throw DesktopAudioDecodeException(e.message,
            detail: 'خطای دیکودر بومی ویندوز: $nativeDecodeError — ${e.detail ?? ''}');
      }
      rethrow;
    }
  }

  /// Converts the map returned by the native Windows Media Foundation decoder
  /// (`{ok, samples: Uint8List float32 LE, sampleRate, durationMs, decoder}`)
  /// into [DesktopDecodedAudio]. Returns null when the map did not succeed.
  static DesktopDecodedAudio? decodeWindowsNativeMap(
      Map<String, Object?> map, String displayName) {
    if (map['ok'] == false) return null;
    final raw = map['samples'];
    Float32List? samples;
    if (raw is Float32List) {
      samples = raw;
    } else if (raw is Uint8List) {
      final count = raw.lengthInBytes ~/ 4;
      if (count == 0) return null;
      // Copy to a fresh aligned buffer so Float32List.view is safe regardless
      // of the platform-message offset.
      final copy = Uint8List.fromList(raw);
      final view = Float32List.view(copy.buffer, copy.offsetInBytes, count);
      samples = Float32List.fromList(view);
      for (var i = 0; i < samples.length; i++) {
        final v = samples[i];
        samples[i] = v.isFinite ? v.clamp(-1.0, 1.0) : 0.0;
      }
    } else if (raw is Float64List) {
      samples = Float32List.fromList([for (final v in raw) v.clamp(-1.0, 1.0)]);
    } else if (raw is List) {
      samples = Float32List.fromList([
        for (final v in raw)
          if (v is num) v.toDouble().clamp(-1.0, 1.0),
      ]);
    }
    if (samples == null || samples.isEmpty) return null;
    final sampleRate = (map['sampleRate'] as num?)?.toInt() ?? 16000;
    final durationMs =
        (map['durationMs'] as num?)?.toInt() ?? (samples.length * 1000 / sampleRate).round();
    return DesktopDecodedAudio(
      samples: samples,
      sampleRate: sampleRate,
      durationMs: durationMs,
      name: displayName,
      decoder: (map['decoder'] ?? 'mf').toString(),
    );
  }

  /// Runs ffmpeg and collects raw little-endian float32 mono 16 kHz PCM from
  /// stdout. Stream errors and early exits become honest exceptions — never an
  /// unhandled asynchronous error.
  static Future<DesktopDecodedAudio> decodeWithFfmpeg(
    String ffmpegPath,
    String path, {
    String? name,
    Future<Process> Function(String executable, List<String> arguments)? launcher,
  }) async {
    final displayName = name ?? p.basename(path);
    Process process;
    try {
      final start = launcher ?? (exe, args) => Process.start(exe, args);
      process = await start(ffmpegPath, ffmpegDecodeArgs(path));
    } catch (e) {
      throw DesktopAudioDecodeException('اجرای ffmpeg ناموفق بود', detail: '$e');
    }

    final outChunks = <List<int>>[];
    final errChunks = <List<int>>[];
    final outDone = process.stdout.listen(
      (d) => outChunks.add(d),
      onError: (Object _) {},
      cancelOnError: false,
    ).asFuture<void>();
    final errDone = process.stderr.listen(
      (d) => errChunks.add(d),
      onError: (Object _) {},
      cancelOnError: false,
    ).asFuture<void>();
    // Drain stdin immediately and disable interactive stdin so ffmpeg never blocks.
    try {
      await process.stdin.close();
    } catch (_) {}
    int exitCode;
    try {
      exitCode = await process.exitCode;
    } catch (e) {
      throw DesktopAudioDecodeException('رمزگشایی فایل صوتی با ffmpeg ناموفق بود', detail: '$e');
    }
    try {
      await Future.wait([outDone, errDone]).timeout(const Duration(seconds: 5));
    } catch (_) {}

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
