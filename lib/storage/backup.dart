import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'models.dart';

class BackupException implements Exception {
  final String message;
  BackupException(this.message);
  @override
  String toString() => message;
}

/// Portable backup payload: settings, history, custom dictionary entries and
/// snippets. Serialized to JSON, then encrypted as one blob.
class BackupData {
  final int version;
  final int exportedAtMs;
  final AppSettings settings;
  final List<TranscriptionRecord> history;
  final List<DictionaryEntry> dictionary;
  final List<Snippet> snippets;

  const BackupData({
    this.version = 1,
    required this.exportedAtMs,
    required this.settings,
    required this.history,
    required this.dictionary,
    required this.snippets,
  });

  Map<String, Object?> toJson() => {
        'version': version,
        'exportedAtMs': exportedAtMs,
        'settings': settings.toJson(),
        'history': [for (final h in history) h.toJson()],
        'dictionary': [for (final d in dictionary) d.toJson()],
        'snippets': [for (final s in snippets) s.toJson()],
      };

  factory BackupData.fromJson(Map<String, Object?> json) {
    final settingsJson = json['settings'];
    final history = <TranscriptionRecord>[];
    if (json['history'] is List) {
      for (final item in json['history'] as List) {
        if (item is Map) {
          history.add(TranscriptionRecord.fromJson(item.cast<String, Object?>()));
        }
      }
    }
    final dictionary = <DictionaryEntry>[];
    if (json['dictionary'] is List) {
      for (final item in json['dictionary'] as List) {
        if (item is Map) dictionary.add(DictionaryEntry.fromJson(item.cast<String, Object?>()));
      }
    }
    final snippets = <Snippet>[];
    if (json['snippets'] is List) {
      for (final item in json['snippets'] as List) {
        if (item is Map) snippets.add(Snippet.fromJson(item.cast<String, Object?>()));
      }
    }
    return BackupData(
      version: (json['version'] as num?)?.toInt() ?? 1,
      exportedAtMs: (json['exportedAtMs'] as num?)?.toInt() ?? 0,
      settings: settingsJson is Map
          ? AppSettings.fromJson(settingsJson.cast<String, Object?>())
          : const AppSettings(),
      history: history,
      dictionary: dictionary,
      snippets: snippets,
    );
  }
}

/// AES-256-GCM encrypted backup container with a PBKDF2-HMAC-SHA256 key
/// derivation from a user password.
///
/// Binary layout (little-endian):
/// `magic "VABK"(4) | version(1) | iterations(uint32) | salt(16) | nonce(12) | ciphertext+tag`
class BackupCrypto {
  BackupCrypto._();

  static const List<int> magic = [0x56, 0x41, 0x42, 0x4B]; // VABK
  static const int formatVersion = 1;
  static const int saltLength = 16;
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int defaultIterations = 120000;

  static Future<Uint8List> encrypt(
    Uint8List plainBytes,
    String password, {
    int iterations = defaultIterations,
    Uint8List? salt,
    Uint8List? nonce,
  }) async {
    if (password.isEmpty) {
      throw BackupException('برای پشتیبان‌گیری رمز عبور لازم است');
    }
    final random = math.Random.secure();
    final saltBytes = salt ?? Uint8List.fromList(List.generate(saltLength, (_) => random.nextInt(256)));
    final nonceBytes = nonce ?? Uint8List.fromList(List.generate(nonceLength, (_) => random.nextInt(256)));
    final key = await _deriveKey(password, saltBytes, iterations);
    final aes = AesGcm.with256bits();
    final box = await aes.encrypt(plainBytes, secretKey: key, nonce: nonceBytes);
    // Layout after the nonce: cipherText || mac (the nonce is stored once in the header).
    final cipherAndMac = <int>[...box.cipherText, ...box.mac.bytes];
    final out = BytesBuilder(copy: false);
    out.add(magic);
    out.addByte(formatVersion);
    final header = ByteData(4)..setUint32(0, iterations, Endian.little);
    out.add(header.buffer.asUint8List());
    out.add(saltBytes);
    out.add(nonceBytes);
    out.add(cipherAndMac);
    return out.toBytes();
  }

  static Future<Uint8List> decrypt(Uint8List packed, String password) async {
    if (password.isEmpty) throw BackupException('رمز عبور پشتیبان را وارد کنید');
    const minLen = 4 + 1 + 4 + saltLength + nonceLength + macLength;
    if (packed.length < minLen) {
      throw BackupException('فایل پشتیبان معتبر نیست');
    }
    for (var i = 0; i < 4; i++) {
      if (packed[i] != magic[i]) throw BackupException('فایل پشتیبان VoiceAccept نیست');
    }
    final version = packed[4];
    if (version != formatVersion) {
      throw BackupException('نسخهٔ فایل پشتیبان پشتیبانی نمی‌شود ($version)');
    }
    final bd = ByteData.sublistView(packed, 5, 9);
    final iterations = bd.getUint32(0, Endian.little);
    if (iterations < 1000 || iterations > 10000000) {
      throw BackupException('فایل پشتیبان معتبر نیست (تعداد تکرار KDF)');
    }
    var offset = 9;
    final salt = packed.sublist(offset, offset + saltLength);
    offset += saltLength;
    final nonce = packed.sublist(offset, offset + nonceLength);
    offset += nonceLength;
    final body = packed.sublist(offset);
    if (body.length < macLength) throw BackupException('فایل پشتیبان معتبر نیست');
    final cipherText = body.sublist(0, body.length - macLength);
    final mac = Mac(body.sublist(body.length - macLength));
    try {
      final key = await _deriveKey(password, Uint8List.fromList(salt), iterations);
      final aes = AesGcm.with256bits();
      final clear = await aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: key,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw BackupException('رمز عبور اشتباه است یا فایل پشتیبان آسیب دیده');
    } catch (e) {
      if (e is BackupException) rethrow;
      throw BackupException('بازگشایی پشتیبان ناموفق بود: $e');
    }
  }

  static Future<SecretKey> _deriveKey(String password, Uint8List salt, int iterations) {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKeyFromPassword(password: password, nonce: salt);
  }

  /// Convenience: encrypt JSON backup data into the binary container.
  static Future<Uint8List> encryptBackup(BackupData data, String password, {int iterations = defaultIterations}) {
    final json = utf8.encode(jsonEncode(data.toJson()));
    return encrypt(Uint8List.fromList(json), password, iterations: iterations);
  }

  static Future<BackupData> decryptBackup(Uint8List packed, String password) async {
    final clear = await decrypt(packed, password);
    try {
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map) throw const FormatException('not a map');
      return BackupData.fromJson(decoded.cast<String, Object?>());
    } on BackupException {
      rethrow;
    } catch (e) {
      throw BackupException('محتوای پشتیبان قابل خواندن نبود');
    }
  }
}
