import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/hf_hub/hf_api.dart';
import 'package:voiceaccept/hf_hub/hf_url_parser.dart';
import 'package:voiceaccept/hf_hub/model_grouping.dart';
import 'package:voiceaccept/inference/model_format_router.dart';

void main() {
  group('HfUrlParser', () {
    test('bare repo id', () {
      final r = HfUrlParser.parse('ggerganov/whisper.cpp')!;
      expect(r.kind, HfInputKind.repo);
      expect(r.repoId, 'ggerganov/whisper.cpp');
    });

    test('repo URL', () {
      final r = HfUrlParser.parse('https://huggingface.co/ggerganov/whisper.cpp')!;
      expect(r.kind, HfInputKind.repo);
      expect(r.repoId, 'ggerganov/whisper.cpp');
    });

    test('repo URL with /models prefix and trailing slash', () {
      final r = HfUrlParser.parse('https://huggingface.co/models/givia/whisper-large-v3-turbo-persian/')!;
      expect(r.repoId, 'givia/whisper-large-v3-turbo-persian');
    });

    test('tree URL with subfolder', () {
      final r = HfUrlParser.parse('https://huggingface.co/x/y/tree/main/onnx')!;
      expect(r.kind, HfInputKind.repoTree);
      expect(r.repoId, 'x/y');
      expect(r.revision, 'main');
      expect(r.filePath, 'onnx');
    });

    test('blob URL gives repoFile', () {
      final r = HfUrlParser.parse('https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-base-q5_1.bin')!;
      expect(r.kind, HfInputKind.repoFile);
      expect(r.repoId, 'ggerganov/whisper.cpp');
      expect(r.filePath, 'ggml-base-q5_1.bin');
    });

    test('resolve URL is a direct file URL tied to a repo', () {
      final r = HfUrlParser.parse(
          'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin?download=true')!;
      expect(r.kind, HfInputKind.directFile);
      expect(r.repoId, 'ggerganov/whisper.cpp');
      expect(r.filePath, 'ggml-small-q5_1.bin');
      expect(r.directUrl, contains('resolve/main'));
    });

    test('non-HF direct URL', () {
      final r = HfUrlParser.parse('https://example.com/models/foo.gguf')!;
      expect(r.kind, HfInputKind.directFile);
      expect(r.repoId, isNull);
      expect(r.directUrl, 'https://example.com/models/foo.gguf');
    });

    test('wrapping quotes and spaces are stripped', () {
      final r = HfUrlParser.parse('  "owner/repo"  ')!;
      expect(r.repoId, 'owner/repo');
    });

    test('datasets URLs are rejected', () {
      expect(HfUrlParser.parse('https://huggingface.co/datasets/owner/repo'), isNull);
    });

    test('invalid input returns null', () {
      expect(HfUrlParser.parse(''), isNull);
      expect(HfUrlParser.parse('   '), isNull);
      expect(HfUrlParser.parse('just-a-word'), isNull);
      expect(HfUrlParser.parse('a/b/c d/e'), isNull);
    });

    test('custom mirror host is accepted', () {
      final r = HfUrlParser.parse('https://mirror.example.org/owner/repo', endpoint: 'https://mirror.example.org')!;
      expect(r.kind, HfInputKind.repo);
      expect(r.repoId, 'owner/repo');
    });

    test('hf:// scheme', () {
      final r = HfUrlParser.parse('hf://owner/repo/tree/main/sub')!;
      expect(r.repoId, 'owner/repo');
      expect(r.kind, HfInputKind.repoTree);
    });
  });

  group('ModelGrouping', () {
    test('each GGML/GGUF file is its own bundle sorted by size', () {
      final bundles = ModelGrouping.group(const [
        HfFileEntry(path: 'ggml-small-q5_1.bin', size: 190000000),
        HfFileEntry(path: 'ggml-base-q5_1.bin', size: 59700000),
        HfFileEntry(path: 'ggml-base-q5_0.bin', size: 58000000, sha256: 'abc', lfs: true),
        HfFileEntry(path: 'README.md', size: 20000),
        HfFileEntry(path: '.gitattributes', size: 100),
      ], repoId: 'ggerganov/whisper.cpp');
      expect(bundles.length, 3);
      expect(bundles.first.title, 'ggml-base-q5_0.bin');
      expect(bundles.first.quantization, 'Q5_0');
      expect(bundles.first.files.single.sha256, 'abc');
      expect(bundles.last.title, 'ggml-small-q5_1.bin');
      expect(bundles.every((b) => b.supported), isTrue);
    });

    test('ONNX multi-file bundle grouped by directory with aux files', () {
      final bundles = ModelGrouping.group(const [
        HfFileEntry(path: 'onnx/encoder.int8.onnx', size: 50000000),
        HfFileEntry(path: 'onnx/decoder.int8.onnx', size: 30000000),
        HfFileEntry(path: 'onnx/tokens.txt', size: 1000),
        HfFileEntry(path: 'onnx/config.json', size: 500),
        HfFileEntry(path: 'README.md', size: 1000),
      ], repoId: 'owner/onnx-model');
      expect(bundles.length, 1);
      final b = bundles.single;
      expect(b.files.length, 4);
      expect(b.totalSizeBytes, 50000000 + 30000000 + 1000 + 500);
      expect(b.rootPrefix, 'onnx/');
      expect(b.relativePathOf(b.files.first), 'encoder.int8.onnx');
      expect(b.quantization, 'INT8');
      expect(b.formatInfo.runtime, ModelRuntime.onnxRuntime);
      expect(b.supported, isFalse);
      expect(b.primaryFile, 'onnx/encoder.int8.onnx');
    });

    test('Vosk folder detected from conf/model.conf', () {
      final bundles = ModelGrouping.group(const [
        HfFileEntry(path: 'vosk-model-small-fa/conf/model.conf', size: 200),
        HfFileEntry(path: 'vosk-model-small-fa/am/final.mdl', size: 20000000),
        HfFileEntry(path: 'vosk-model-small-fa/graph/words.txt', size: 50000),
      ]);
      expect(bundles.length, 1);
      expect(bundles.single.formatInfo.format, ModelFormat.vosk);
      expect(bundles.single.rootPrefix, 'vosk-model-small-fa/');
      final rels = bundles.single.files.map((f) => bundles.single.relativePathOf(f)).toSet();
      expect(rels, containsAll(['am/final.mdl', 'conf/model.conf', 'graph/words.txt']));
    });

    test('raw PyTorch repo becomes one conversion-needed bundle', () {
      final bundles = ModelGrouping.group(const [
        HfFileEntry(path: 'model.safetensors', size: 3000000000),
        HfFileEntry(path: 'config.json', size: 1200),
        HfFileEntry(path: 'tokenizer.json', size: 3900000),
      ], repoId: 'givia/whisper-large-v3-turbo-persian');
      expect(bundles.length, 1);
      expect(bundles.single.requiresConversion, isTrue);
      expect(bundles.single.formatInfo.format, ModelFormat.safetensors);
      expect(bundles.single.title, contains('PyTorch'));
    });

    test('TFLite files are individual bundles', () {
      final bundles = ModelGrouping.group(const [
        HfFileEntry(path: 'moonshine.tflite', size: 120000000),
        HfFileEntry(path: 'whisper.task', size: 80000000),
      ]);
      expect(bundles.length, 2);
      expect(bundles.every((b) => b.formatInfo.runtime == ModelRuntime.liteRt), isTrue);
    });

    test('supported bundles come before unsupported ones', () {
      final bundles = ModelGrouping.group(const [
        HfFileEntry(path: 'encoder.onnx', size: 1000),
        HfFileEntry(path: 'ggml-tiny-q5_1.bin', size: 32000000),
      ]);
      expect(bundles.first.supported, isTrue);
      expect(bundles.last.supported, isFalse);
    });

    test('empty file list', () {
      expect(ModelGrouping.group(const []), isEmpty);
    });
  });

  group('HfModelSummary.fromJson', () {
    test('derives languages and formats from tags and siblings', () {
      final s = HfModelSummary.fromJson({
        'id': 'owner/repo',
        'downloads': 1200,
        'likes': 34,
        'pipeline_tag': 'automatic-speech-recognition',
        'tags': ['fa', 'en', 'gguf', 'whisper', 'asr'],
        'siblings': [
          {'rfilename': 'ggml-base-q5_1.bin'},
          {'rfilename': 'README.md'}
        ],
        'gated': false,
      });
      expect(s.languages, containsAll(['fa', 'en']));
      expect(s.languages, isNot(contains('asr')));
      expect(s.formats, containsAll(['gguf', 'ggml']));
      expect(s.author, 'owner');
      expect(s.name, 'repo');
    });
  });
}
