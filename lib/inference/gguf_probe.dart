import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Lightweight GGUF header probe: reads only the metadata block (strings) to
/// find out which model family a `.gguf` file belongs to, without loading any
/// weights. Used to route TinyASR GGUF files (audio.cpp, where
/// `general.architecture = audiocpp` and `general.name = TinyASR …`) to the
/// audio.cpp runtime even when the file name has no `tinyasr` marker.
class GgufHeader {
  final String architecture;
  final String name;
  final String description;
  final List<String> keys;

  const GgufHeader({
    this.architecture = '',
    this.name = '',
    this.description = '',
    this.keys = const [],
  });

  bool get isGguf => architecture.isNotEmpty || keys.isNotEmpty;

  bool get mentionsTinyAsr {
    final text = '$architecture $name $description ${keys.join(' ')}'.toLowerCase();
    return text.contains('tinyasr');
  }

  bool get looksLikeAudioCpp => architecture.toLowerCase() == 'audiocpp' || mentionsTinyAsr;

  /// `'tinyasr'` when the header describes a TinyASR GGUF, `'whisper'` for
  /// whisper.cpp checkpoints, otherwise null.
  String? get family {
    if (mentionsTinyAsr) return 'tinyasr';
    final a = architecture.toLowerCase();
    if (a.contains('whisper')) return 'whisper';
    return null;
  }
}

class GgufProbe {
  GgufProbe._();

  static const int _magic = 0x46554747; // 'GGUF' little-endian

  /// Parses the GGUF metadata block from the first bytes of a file.
  static GgufHeader? parse(List<int> bytes) {
    try {
      final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      final bd = ByteData.sublistView(data);
      if (data.length < 24) return null;
      if (bd.getUint32(0, Endian.little) != _magic) return null;
      final version = bd.getUint32(4, Endian.little);
      if (version < 1 || version > 3) return null;
      final kvCount = bd.getUint64(16, Endian.little);
      var off = 24;

      String readString() {
        if (off + 8 > data.length) throw const FormatException('eof');
        final len = bd.getUint64(off, Endian.little);
        off += 8;
        if (len < 0 || len > 1 << 20 || off + len > data.length) throw const FormatException('eof-string');
        final str = const Utf8Decoder(allowMalformed: true)
            .convert(data.sublist(off, off + len.toInt()));
        off += len.toInt();
        return str;
      }

      void skipValue(int type, int depth) {
        if (depth > 4) throw const FormatException('deep');
        switch (type) {
          case 0: // uint8
          case 1: // int8
          case 7: // bool
            off += 1;
            break;
          case 2: // uint16
          case 3: // int16
            off += 2;
            break;
          case 4: // uint32
          case 5: // int32
          case 6: // float32
            off += 4;
            break;
          case 10: // uint64
          case 11: // int64
          case 12: // float64
            off += 8;
            break;
          case 8: // string
            final len = bd.getUint64(off, Endian.little);
            off += 8;
            if (len < 0 || off + len > data.length) throw const FormatException('eof');
            off += len.toInt();
            break;
          case 9: // array
            final elemType = bd.getUint32(off, Endian.little);
            off += 4;
            final count = bd.getUint64(off, Endian.little);
            off += 8;
            if (count > 1 << 24) throw const FormatException('array');
            for (var i = 0; i < count; i++) {
              skipValue(elemType, depth + 1);
            }
            break;
          default:
            throw FormatException('unknown GGUF value type $type');
        }
        if (off > data.length) throw const FormatException('eof');
      }

      String architecture = '';
      String name = '';
      String description = '';
      final keys = <String>[];
      final limit = kvCount > 4096 ? 4096 : kvCount;
      for (var i = 0; i < limit; i++) {
        if (off + 12 > data.length) break;
        final key = readString();
        final type = bd.getUint32(off, Endian.little);
        off += 4;
        keys.add(key);
        if (type == 8) {
          final val = readString();
          if (key == 'general.architecture') architecture = val;
          if (key == 'general.name') name = val;
          if (key == 'general.description') description = val;
        } else {
          skipValue(type, 0);
        }
      }
      return GgufHeader(
        architecture: architecture,
        name: name,
        description: description,
        keys: keys,
      );
    } catch (_) {
      return null;
    }
  }

  /// Reads at most [maxBytes] from [path] and parses the GGUF metadata.
  static Future<GgufHeader?> fromFile(String path, {int maxBytes = 2 * 1024 * 1024}) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final raf = await file.open();
      try {
        final total = await raf.length();
        final toRead = total < maxBytes ? total : maxBytes;
        final bytes = await raf.read(toRead);
        return parse(bytes);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// Returns `'tinyasr'`, `'whisper'` or null for the file at [path].
  static Future<String?> readFamily(String path) async {
    final h = await fromFile(path);
    return h?.family;
  }
}
