import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/hf_hub/curated_packs.dart';
import 'package:voiceaccept/hf_hub/model_grouping.dart';
import 'package:voiceaccept/inference/gguf_probe.dart';
import 'package:voiceaccept/inference/model_format_router.dart';
import 'package:voiceaccept/inference/tiny_asr_language.dart';

/// Builds a minimal GGUF v3 header (metadata only) for probe tests.
Uint8List fakeGguf(Map<String, String> strings) {
  final b = BytesBuilder();
  void u32(int v) => b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u64(int v) => b.add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());
  void str(String s) {
    final bytes = utf8.encode(s);
    u64(bytes.length);
    b.add(bytes);
  }

  u32(0x46554747); // 'GGUF'
  u32(3); // version
  u64(0); // tensor count
  u64(strings.length); // kv count
  strings.forEach((k, v) {
    str(k);
    u32(8); // string type
    str(v);
  });
  return b.toBytes();
}

void main() {
  group('ModelFormatRouter v1.2.0 (TinyASR .tzf.gz + audio.cpp GGUF)', () {
    test('.tzf.gz / .tzf / .gz route to the TinyASR native engine', () {
      for (final name in ['en-fa.tzf.gz', 'fa.tzf.gz', 'models/en-fa.tzf.gz', 'fa.tzf', 'pack.gz']) {
        final info = ModelFormatRouter.detectFileName(name);
        expect(info.format, ModelFormat.tzf, reason: name);
        expect(info.runtime, ModelRuntime.tinyAsr, reason: name);
        expect(info.supported, isTrue, reason: name);
      }
    });

    test('TinyASR GGUF routes to audio.cpp; Whisper GGUF stays on whisper.cpp', () {
      final t = ModelFormatRouter.detectFileName('tinyasr-en-fa-q4_0.gguf');
      expect(t.format, ModelFormat.gguf);
      expect(t.runtime, ModelRuntime.audioCpp);
      expect(t.supported, isTrue);

      final w = ModelFormatRouter.detectFileName('whisper-small-Q4_K_M.gguf');
      expect(w.format, ModelFormat.gguf);
      expect(w.runtime, ModelRuntime.whisperCpp);
      expect(w.supported, isTrue);

      // Renamed GGUF identified by header family:
      final renamed = ModelFormatRouter.detectFileName('model.gguf', ggufFamily: 'tinyasr');
      expect(renamed.runtime, ModelRuntime.audioCpp);
      expect(renamed.supported, isTrue);

      final renamedWhisper = ModelFormatRouter.detectFileName('model.gguf', ggufFamily: 'whisper');
      expect(renamedWhisper.runtime, ModelRuntime.whisperCpp);
    });

    test('.bin / .ggml route to whisper.cpp and auxiliary files are unknown', () {
      expect(ModelFormatRouter.detectFileName('ggml-base-q5_1.bin').runtime, ModelRuntime.whisperCpp);
      expect(ModelFormatRouter.detectFileName('ggml-base-persian-q8_0.bin').runtime, ModelRuntime.whisperCpp);
      expect(ModelFormatRouter.detectFileName('model.ggml').runtime, ModelRuntime.whisperCpp);
      expect(ModelFormatRouter.detectFileName('silero_vad.onnx.gz').format, ModelFormat.unknown);
      expect(ModelFormatRouter.detectFileName('model.tpar.gz').format, ModelFormat.unknown);
    });

    test('infoForKeys keeps TinyASR runtimes supported', () {
      final tzf = ModelFormatRouter.infoForKeys('tzf', 'tinyAsr');
      expect(tzf.supported, isTrue);
      final acpp = ModelFormatRouter.infoForKeys('gguf', 'audioCpp');
      expect(acpp.supported, isTrue);
      final whisper = ModelFormatRouter.infoForKeys('ggml', 'whisperCpp');
      expect(whisper.supported, isTrue);
      final onnx = ModelFormatRouter.infoForKeys('onnx', 'onnxRuntime');
      expect(onnx.supported, isFalse);
    });

    test('TinyAsrLanguage resolves single-language packs and reports mismatch', () {
      const enFa = ['en', 'fa'];
      const faOnly = ['fa'];
      const enRuUk = ['en', 'ru', 'uk'];

      expect(TinyAsrLanguage.resolve('auto', enFa), 'fa'); // Persian-first default
      expect(TinyAsrLanguage.resolve('fa', enFa), 'fa');
      expect(TinyAsrLanguage.resolve('fa-en', enFa), 'fa');
      expect(TinyAsrLanguage.resolve('en', enFa), 'en');
      expect(TinyAsrLanguage.resolve('auto', faOnly), 'fa');
      expect(TinyAsrLanguage.resolve('fa', faOnly), 'fa');
      expect(TinyAsrLanguage.resolve('en', faOnly), isNull);
      expect(TinyAsrLanguage.resolve('fa', enRuUk), isNull);
      expect(TinyAsrLanguage.resolve('auto', enRuUk), 'en');
      expect(TinyAsrLanguage.resolve('ru-RU', enRuUk), 'ru');
      expect(TinyAsrLanguage.mismatchDetail('fa', enRuUk), contains('en, ru, uk'));
    });
  });

  group('GgufProbe', () {
    test('recognises audio.cpp TinyASR GGUF metadata', () {
      final bytes = fakeGguf({
        'general.architecture': 'audiocpp',
        'general.name': 'TinyASR en-fa',
        'general.description': 'TinyASR en-fa speech recognition weights',
      });
      final header = GgufProbe.parse(bytes);
      expect(header, isNotNull);
      expect(header!.architecture, 'audiocpp');
      expect(header.name, 'TinyASR en-fa');
      expect(header.family, 'tinyasr');
      expect(header.looksLikeAudioCpp, isTrue);
    });

    test('recognises whisper GGUF and rejects junk', () {
      final whisper = GgufProbe.parse(fakeGguf({'general.architecture': 'whisper', 'general.name': 'base'}));
      expect(whisper, isNotNull);
      expect(whisper!.family, 'whisper');

      expect(GgufProbe.parse([1, 2, 3, 4]), isNull);
      expect(GgufProbe.parse(Uint8List(0)), isNull);
    });
  });

  group('Curated TinyASR packs and repository grouping', () {
    test('catalog includes the TinyASR packs (incl. Lombalo Persian) with real repos/files', () {
      final tiny = curatedPacks.where((p) => p.section == 'tinyasr').toList();
      // v1.5.0 added the Lombalo Persian fine-tune (lombalo/persian-lombalo);
      // v2.2.0 added the en-ru-uk English companion → 5 TinyASR packs.
      expect(tiny.length, 5);
      // v2.2.0: the official fa.tzf mixed pack is first in the whole catalog
      // and en-ru-uk right below it.
      expect(curatedPacks.first.id, 'tinyasr-fa-tzf');
      expect(curatedPacks[1].id, 'tinyasr-en-ru-uk-tzf');
      expect(tiny.first.id, 'tinyasr-fa-tzf');
      expect(tiny[1].id, 'tinyasr-en-ru-uk-tzf');

      final enFa = tiny.firstWhere((p) => p.id == 'tinyasr-en-fa-tzf');
      expect(enFa.repoId, 'TelegramMessenger/TinyASR');
      expect(enFa.fileName, 'en-fa.tzf.gz');
      expect(enFa.language, 'fa');
      expect(enFa.tags, contains('پیشنهادی'));
      expect(enFa.tags, contains('فوق‌سریع'));

      final fa = tiny.firstWhere((p) => p.id == 'tinyasr-fa-tzf');
      expect(fa.repoId, 'TelegramMessenger/TinyASR');
      expect(fa.fileName, 'fa.tzf.gz');

      final gguf = tiny.firstWhere((p) => p.id == 'tinyasr-en-fa-gguf');
      expect(gguf.repoId, 'amx-community/TinyASR-GGUF');
      expect(gguf.fileName, 'tinyasr-en-fa-q4_0.gguf');

      final lombalo = tiny.firstWhere((p) => p.id == 'lombalo-persian-tzf');
      expect(lombalo.repoId, 'lombalo/persian-lombalo');
      expect(lombalo.fileName, 'en-fa.tzf');
      expect(lombalo.tags, contains('پیشنهادی'));

      // Whisper packs are intact.
      expect(curatedPacks.any((p) => p.id == 'givia-turbo-gguf'), isTrue);
      expect(curatedPacks.any((p) => p.id == 'armantee-base-persian-ggml'), isTrue);
      expect(curatedPacks.any((p) => p.id == 'persian-balanced'), isTrue);
    });

    test('ModelGrouping creates bundles for .tzf.gz but not auxiliary .gz files', () {
      final bundles = ModelGrouping.group([
        const HfFileEntry(path: 'models/en-fa.tzf.gz', size: 30111631),
        const HfFileEntry(path: 'models/fa.tzf.gz', size: 35815690),
        const HfFileEntry(path: 'models/en-ru-uk.tzf.gz', size: 33400935),
        const HfFileEntry(path: 'models/silero_vad.onnx.gz', size: 1936861),
        const HfFileEntry(path: 'models/tinypar.tpar.gz', size: 714826),
        const HfFileEntry(path: 'models/tinylid.bin.gz', size: 3877996),
        const HfFileEntry(path: 'README.md', size: 1000),
      ], repoId: 'TelegramMessenger/TinyASR');
      final names = bundles.map((b) => b.primaryFile).toList();
      expect(names, containsAll(['models/en-fa.tzf.gz', 'models/fa.tzf.gz', 'models/en-ru-uk.tzf.gz']));
      expect(names.any((n) => n.contains('silero') || n.contains('tinypar') || n.contains('tinylid')), isFalse);
      for (final b in bundles) {
        expect(b.formatInfo.runtime, ModelRuntime.tinyAsr);
        expect(b.supported, isTrue);
      }
    });

    test('ModelGrouping routes TinyASR .gguf files to audio.cpp', () {
      final bundles = ModelGrouping.group([
        const HfFileEntry(path: 'tinyasr-en-fa-q4_0.gguf', size: 38902272),
        const HfFileEntry(path: 'tinyasr-en-ru-uk-q8_0.gguf', size: 71760992),
      ], repoId: 'amx-community/TinyASR-GGUF');
      expect(bundles.every((b) => b.formatInfo.runtime == ModelRuntime.audioCpp), isTrue);
    });
  });
}
