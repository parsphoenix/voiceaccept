import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/storage/backup.dart';
import 'package:voiceaccept/storage/models.dart';

void main() {
  group('BackupCrypto (D4 encrypted backup)', () {
    test('AES-GCM round-trip recovers exact plaintext with the right password', () async {
      final plain = Uint8List.fromList(utf8.encode('سلام VoiceAccept — رونویسی محرمانه 12345'));
      final packed = await BackupCrypto.encrypt(plain, 'correct horse battery', iterations: 2000);
      // Header magic + version
      expect(packed.sublist(0, 4), BackupCrypto.magic);
      expect(packed[4], BackupCrypto.formatVersion);
      // Ciphertext must not contain the plaintext.
      expect(String.fromCharCodes(packed).contains('VoiceAccept'), isFalse);
      final clear = await BackupCrypto.decrypt(packed, 'correct horse battery');
      expect(clear, plain);
    });

    test('wrong password fails with a clear exception (no plaintext leak)', () async {
      final packed = await BackupCrypto.encrypt(
          Uint8List.fromList(utf8.encode('secret payload')), 'right-password', iterations: 2000);
      expect(
        () => BackupCrypto.decrypt(packed, 'wrong-password'),
        throwsA(isA<BackupException>()),
      );
    });

    test('tampered ciphertext or truncated file is rejected', () async {
      final packed = await BackupCrypto.encrypt(
          Uint8List.fromList(utf8.encode('secret payload')), 'right-password', iterations: 2000);
      final tampered = Uint8List.fromList(packed);
      tampered[tampered.length - 20] ^= 0xFF;
      expect(() => BackupCrypto.decrypt(tampered, 'right-password'), throwsA(isA<BackupException>()));
      expect(() => BackupCrypto.decrypt(Uint8List.fromList([1, 2, 3]), 'x'), throwsA(isA<BackupException>()));
      final notOurs = Uint8List.fromList(packed);
      notOurs[0] = 0x00;
      expect(() => BackupCrypto.decrypt(notOurs, 'right-password'), throwsA(isA<BackupException>()));
    });

    test('empty password is refused', () async {
      expect(() => BackupCrypto.encrypt(Uint8List.fromList([1]), ''), throwsA(isA<BackupException>()));
    });

    test('two encryptions of the same data use different salt/nonce (no deterministic ciphertext)', () async {
      final plain = Uint8List.fromList(utf8.encode('same data'));
      final a = await BackupCrypto.encrypt(plain, 'pw123456', iterations: 1000);
      final b = await BackupCrypto.encrypt(plain, 'pw123456', iterations: 1000);
      expect(a, isNot(equals(b)));
    });
  });

  group('BackupData payload', () {
    BackupData sample() => BackupData(
          exportedAtMs: 1700000000000,
          settings: const AppSettings().copyWith(languageMode: 'persian', selectedModelId: 'repo::m'),
          history: const [
            TranscriptionRecord(id: 1, text: 'سلام دنیا', createdAtMs: 100, durationMs: 1200, audioPath: '/x/a.wav'),
            TranscriptionRecord(id: 2, text: 'hello', createdAtMs: 200, source: 'file'),
          ],
          dictionary: const [
            DictionaryEntry(id: 1, spoken: 'گیت هاب', replacement: 'GitHub', kind: 'phonetic'),
          ],
          snippets: const [Snippet(id: 1, trigger: 'ایمیل من', expansion: 'me@example.com')],
        );

    test('encryptBackup → decryptBackup round-trip keeps all sections', () async {
      final data = sample();
      final packed = await BackupCrypto.encryptBackup(data, 'my-pass-123', iterations: 1500);
      final back = await BackupCrypto.decryptBackup(packed, 'my-pass-123');
      expect(back.settings.languageMode, 'persian');
      expect(back.settings.selectedModelId, 'repo::m');
      expect(back.history.length, 2);
      expect(back.history.first.text, 'سلام دنیا');
      expect(back.history.first.audioPath, '/x/a.wav');
      expect(back.dictionary.single.replacement, 'GitHub');
      expect(back.snippets.single.expansion, 'me@example.com');
      expect(back.exportedAtMs, 1700000000000);
    });

    test('decryptBackup with wrong password throws BackupException', () async {
      final packed = await BackupCrypto.encryptBackup(sample(), 'my-pass-123', iterations: 1500);
      expect(() => BackupCrypto.decryptBackup(packed, 'nope'), throwsA(isA<BackupException>()));
    });

    test('JSON round-trip is lossless', () {
      final data = sample();
      final back = BackupData.fromJson(jsonDecode(jsonEncode(data.toJson())) as Map<String, dynamic>);
      expect(back.toJson().toString(), data.toJson().toString());
    });
  });
}
