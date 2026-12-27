import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../cloud/cloud_key_store.dart';

class AudioCryptoException implements Exception {
  final String message;
  const AudioCryptoException(this.message);
  @override
  String toString() => message;
}

/// Cross-platform AES-256-GCM encryption for history audio files
/// (Android + Linux + Windows + macOS).
///
/// Binary layout of an encrypted audio file (`.vaenc`):
///
/// `magic "VAAU1" (5 bytes) | nonce (12 bytes) | ciphertext (N bytes) | tag (16 bytes)`
///
/// - 256-bit random master key, stored through [CloudKeyStore] (Android
///   Keystore on phones; a `chmod 600` file in the OS app-data directory on
///   desktop).
/// - Any legacy unencrypted file (for example an old `.wav`) does not start
///   with [magic] and is passed through untouched by [isEncryptedBytes] /
///   [decryptOrPassthrough], so existing recordings keep working.
class AudioFileCrypto {
  AudioFileCrypto._();

  /// `V A A U 1` — VoiceAccept Audio (encrypted) format version 1.
  static const List<int> magic = [0x56, 0x41, 0x41, 0x55, 0x31];
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int keyLength = 32;
  static const int headerLength = 5 + nonceLength;

  /// Generates a fresh random 256-bit key.
  static Uint8List generateKey() {
    final random = math.Random.secure();
    return Uint8List.fromList(List<int>.generate(keyLength, (_) => random.nextInt(256)));
  }

  static Uint8List _randomBytes(int length) {
    final random = math.Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => random.nextInt(256)));
  }

  static bool isEncryptedBytes(List<int> data) {
    if (data.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (data[i] != magic[i]) return false;
    }
    return true;
  }

  /// True when the file at [path] starts with the VAAU1 magic header.
  static bool isEncryptedFileSync(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) return false;
      final raf = f.openSync();
      try {
        final head = raf.readSync(magic.length);
        return isEncryptedBytes(head);
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isEncryptedFile(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return false;
      final raf = await f.open();
      try {
        final head = await raf.read(magic.length);
        return isEncryptedBytes(head);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List> encrypt(
    Uint8List plainBytes,
    Uint8List key, {
    Uint8List? nonce,
  }) async {
    if (key.length != keyLength) {
      throw const AudioCryptoException('کلید رمزنگاری صدا باید ۳۲ بایت (۲۵۶ بیت) باشد');
    }
    final nonceBytes = nonce ?? _randomBytes(nonceLength);
    if (nonceBytes.length != nonceLength) {
      throw const AudioCryptoException('طول nonce باید ۱۲ بایت باشد');
    }
    final aes = AesGcm.with256bits();
    final box = await aes.encrypt(
      plainBytes,
      secretKey: SecretKey(key),
      nonce: nonceBytes,
    );
    final out = BytesBuilder(copy: false);
    out.add(magic);
    out.add(nonceBytes);
    out.add(box.cipherText);
    out.add(box.mac.bytes);
    return out.toBytes();
  }

  static Future<Uint8List> decrypt(Uint8List packed, Uint8List key) async {
    if (key.length != keyLength) {
      throw const AudioCryptoException('کلید رمزنگاری صدا باید ۳۲ بایت (۲۵۶ بیت) باشد');
    }
    if (packed.length < headerLength + macLength) {
      throw const AudioCryptoException('فایل صوتی رمزنگاری‌شده معتبر نیست');
    }
    if (!isEncryptedBytes(packed)) {
      throw const AudioCryptoException('فایل صوتی با فرمت VAAU1 رمزنگاری نشده است');
    }
    final nonce = Uint8List.sublistView(packed, magic.length, magic.length + nonceLength);
    final cipherEnd = packed.length - macLength;
    final cipherText = Uint8List.sublistView(packed, headerLength, cipherEnd);
    final mac = Mac(Uint8List.sublistView(packed, cipherEnd));
    final aes = AesGcm.with256bits();
    try {
      final clear = await aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: SecretKey(key),
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const AudioCryptoException('رمزگشایی فایل صوتی ناموفق بود؛ کلید اشتباه است یا فایل آسیب دیده');
    } catch (e) {
      if (e is AudioCryptoException) rethrow;
      throw AudioCryptoException('رمزگشایی فایل صوتی ناموفق بود: $e');
    }
  }

  /// Decrypts VAAU1 data, and returns legacy unencrypted bytes unchanged.
  /// Throws when the data is encrypted and [key] is missing/wrong.
  static Future<Uint8List> decryptOrPassthrough(Uint8List data, Uint8List? key) async {
    if (!isEncryptedBytes(data)) return data;
    if (key == null) {
      throw const AudioCryptoException('کلید رمزنگاری صدا پیدا نشد');
    }
    return decrypt(data, key);
  }
}

/// Stores the 256-bit history-audio master key via [CloudKeyStore]
/// (Android Keystore on Android, `cloud_keys.json` with `chmod 600` on desktop).
class AudioMasterKeyStore {
  final CloudKeyStore store;

  /// Overridable for tests so no real key file is created.
  final Uint8List Function()? keyGenerator;

  static const String keyName = 'audio_master_key';

  AudioMasterKeyStore({CloudKeyStore? store, this.keyGenerator})
      : store = store ?? PlatformCloudKeyStore();

  Future<Uint8List?> read() async {
    try {
      final raw = await store.read(keyName);
      if (raw == null || raw.trim().isEmpty) return null;
      final bytes = base64Decode(raw.trim());
      if (bytes.length != AudioFileCrypto.keyLength) return null;
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> getOrCreate() async {
    final existing = await read();
    if (existing != null) return existing;
    final key = (keyGenerator ?? AudioFileCrypto.generateKey)();
    await store.write(keyName, base64Encode(key));
    // Verify a concurrent writer did not win the race; keep the stored key.
    final stored = await read();
    return stored ?? key;
  }

  Future<void> rotate() async {
    final key = (keyGenerator ?? AudioFileCrypto.generateKey)();
    await store.write(keyName, base64Encode(key));
  }
}
