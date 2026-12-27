import '../inference/model_format_router.dart';

/// One file inside a Hugging Face repository.
class HfFileEntry {
  final String path;
  final int size;
  final String? sha256;
  final bool lfs;

  const HfFileEntry({required this.path, required this.size, this.sha256, this.lfs = false});
}

/// A downloadable model: either one GGML/GGUF file or a group of files
/// (e.g. encoder.onnx + decoder.onnx + joiner.onnx + tokens.txt + config.json).
class ModelBundle {
  final String id;
  final String title;
  final ModelFormatInfo formatInfo;
  final String? quantization;
  final List<HfFileEntry> files;
  final int totalSizeBytes;
  final String? rootPrefix; // common folder inside the repo (e.g. 'onnx/')
  final String primaryFile;

  const ModelBundle({
    required this.id,
    required this.title,
    required this.formatInfo,
    this.quantization,
    required this.files,
    required this.totalSizeBytes,
    this.rootPrefix,
    required this.primaryFile,
  });

  bool get supported => formatInfo.supported;
  bool get requiresConversion => formatInfo.requiresConversion;
  int get fileCount => files.length;

  /// Relative path inside the local bundle folder.
  String relativePathOf(HfFileEntry file) {
    final prefix = rootPrefix;
    if (prefix != null && prefix.isNotEmpty && file.path.startsWith(prefix)) {
      return file.path.substring(prefix.length);
    }
    return file.path.split('/').last;
  }
}

class ModelGrouping {
  ModelGrouping._();

  static const Set<String> _junkNames = {
    '.gitattributes',
    'license',
    'license.md',
    'license.txt',
  };
  static const Set<String> _junkExt = {
    '.md', '.png', '.jpg', '.jpeg', '.gif', '.webp', '.pdf', '.svg', '.py', '.sh', '.toml',
  };

  static bool _isJunk(String path) {
    final lower = path.toLowerCase();
    final name = lower.split('/').last;
    if (_junkNames.contains(name)) return true;
    if (name.startsWith('readme')) return true;
    for (final ext in _junkExt) {
      if (lower.endsWith(ext)) return true;
    }
    return false;
  }

  static String _ext(String path) {
    final name = path.split('/').last.toLowerCase();
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? '' : name.substring(dot);
  }

  static String _dir(String path) {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '' : path.substring(0, i + 1);
  }

  static String _safeId(String input) {
    return input
        .replaceAll('/', '__')
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
        .replaceAll(RegExp('_+'), '_');
  }

  static bool _isGgml(String path) {
    final lower = path.toLowerCase();
    final ext = _ext(path);
    if (ext == '.gguf' || ext == '.ggml') return true;
    if (ext == '.bin') {
      return lower.contains('ggml') ||
          lower.contains('whisper') ||
          ModelFormatRouter.extractQuantization(path) != null;
    }
    return false;
  }

  /// TinyASR native packs: `.tzf.gz` / `.tzf` (and plain `.gz` packs).
  static bool _isTinyAsrModel(String path) {
    final lower = path.toLowerCase();
    final name = lower.split('/').last;
    if (name.endsWith('.tzf.gz') || name.endsWith('.tzf')) return true;
    // Auxiliary TinyASR repository files (VAD, language-id, punctuation) are not models.
    if (name.endsWith('.onnx.gz') || name.endsWith('.bin.gz') || name.endsWith('.tpar.gz') ||
        name.endsWith('.tpar') || name.endsWith('.onnx')) {
      return false;
    }
    return name.endsWith('.gz');
  }

  /// Groups repository files into user-selectable model bundles.
  static List<ModelBundle> group(List<HfFileEntry> allFiles, {String? repoId}) {
    final files = allFiles.where((f) => f.size > 0 && !_isJunk(f.path)).toList();
    final bundles = <ModelBundle>[];
    final used = <String>{};

    // 0) TinyASR native packs (.tzf.gz / .tzf / .gz): each file is a bundle.
    for (final f in files) {
      if (_isTinyAsrModel(f.path)) {
        final info = ModelFormatRouter.detectFileName(f.path);
        bundles.add(ModelBundle(
          id: _safeId(f.path),
          title: f.path.split('/').last,
          formatInfo: info,
          quantization: null,
          files: [f],
          totalSizeBytes: f.size,
          rootPrefix: null,
          primaryFile: f.path,
        ));
        used.add(f.path);
      }
    }

    // 1) GGML / GGUF: each file is its own bundle (quantization picker).
    for (final f in files) {
      if (_isGgml(f.path)) {
        final info = ModelFormatRouter.detectFileName(f.path);
        bundles.add(ModelBundle(
          id: _safeId(f.path),
          title: f.path.split('/').last,
          formatInfo: info,
          quantization: ModelFormatRouter.extractQuantization(f.path),
          files: [f],
          totalSizeBytes: f.size,
          rootPrefix: null,
          primaryFile: f.path,
        ));
        used.add(f.path);
      }
    }

    // 2) ONNX groups by directory.
    final onnxDirs = <String, List<HfFileEntry>>{};
    for (final f in files) {
      if (used.contains(f.path)) continue;
      final ext = _ext(f.path);
      if (ext == '.onnx' || ext == '.ort' || ext == '.data') {
        onnxDirs.putIfAbsent(_dir(f.path), () => []).add(f);
      }
    }
    for (final entry in onnxDirs.entries) {
      final dir = entry.key;
      final groupFiles = <HfFileEntry>[];
      final seen = <String>{};
      void add(HfFileEntry f) {
        if (used.contains(f.path) || !seen.add(f.path)) return;
        groupFiles.add(f);
      }

      for (final f in entry.value) {
        add(f);
      }
      // Include auxiliary config/token/vocab files from the same directory.
      for (final f in files) {
        if (_dir(f.path) != dir) continue;
        final ext = _ext(f.path);
        if (ext == '.onnx' || ext == '.ort' || ext == '.data' || ext == '.json' || ext == '.txt' ||
            ext == '.model' || ext == '.vocab' || ext == '.fst' || ext == '.bpe' || ext == '.bin') {
          add(f);
        }
      }
      if (groupFiles.isEmpty) continue;
      groupFiles.sort((a, b) => b.size.compareTo(a.size));
      final primary = groupFiles.first;
      final info = ModelFormatRouter.detectFileName(primary.path);
      final quant = _detectOnnxQuant(groupFiles);
      for (final f in groupFiles) {
        used.add(f.path);
      }
      final titleBase = dir.isEmpty ? 'ONNX' : dir.replaceAll(RegExp(r'/$'), '');
      bundles.add(ModelBundle(
        id: _safeId('$titleBase-${quant ?? 'model'}'),
        title: '$titleBase — ${groupFiles.length} فایل',
        formatInfo: info,
        quantization: quant,
        files: groupFiles,
        totalSizeBytes: groupFiles.fold<int>(0, (s, f) => s + f.size),
        rootPrefix: dir,
        primaryFile: primary.path,
      ));
    }

    // 3) Vosk folders: detect conf/model.conf or am/final.mdl
    final voskRoots = <String>{};
    for (final f in files) {
      final lower = f.path.toLowerCase();
      if (lower.endsWith('conf/model.conf') || lower.endsWith('am/final.mdl')) {
        final idx = lower.indexOf('conf/model.conf');
        final root = idx >= 0 ? f.path.substring(0, idx) : _dir(f.path);
        voskRoots.add(root);
      }
    }
    for (final root in voskRoots) {
      final groupFiles = files.where((f) => !used.contains(f.path) && f.path.startsWith(root)).toList();
      if (groupFiles.isEmpty) continue;
      groupFiles.sort((a, b) => b.size.compareTo(a.size));
      for (final f in groupFiles) {
        used.add(f.path);
      }
      final rootName = root.replaceAll(RegExp(r'/$'), '').split('/').last;
      const info = ModelFormatInfo(
        format: ModelFormat.vosk,
        runtime: ModelRuntime.vosk,
        supported: false,
        requiresConversion: false,
        titleFa: 'Vosk',
        noteFa: 'به کتابخانهٔ libvosk نیاز دارد که در این APK بسته‌بندی نشده است.',
      );
      bundles.add(ModelBundle(
        id: _safeId('vosk-$rootName'),
        title: rootName.isEmpty ? 'Vosk model' : rootName,
        formatInfo: info,
        quantization: null,
        files: groupFiles,
        totalSizeBytes: groupFiles.fold<int>(0, (s, f) => s + f.size),
        rootPrefix: root,
        primaryFile: groupFiles.first.path,
      ));
    }

    // 4) TFLite / LiteRT task files individually.
    for (final f in files) {
      if (used.contains(f.path)) continue;
      final ext = _ext(f.path);
      if (ext == '.tflite' || ext == '.task') {
        bundles.add(ModelBundle(
          id: _safeId(f.path),
          title: f.path.split('/').last,
          formatInfo: ModelFormatRouter.detectFileName(f.path),
          quantization: ModelFormatRouter.extractQuantization(f.path),
          files: [f],
          totalSizeBytes: f.size,
          rootPrefix: null,
          primaryFile: f.path,
        ));
        used.add(f.path);
      }
    }

    // 5) Raw PyTorch / safetensors repos → one "needs conversion" bundle.
    final torchFiles = files
        .where((f) => !used.contains(f.path) && _isTorch(_ext(f.path)))
        .toList();
    if (torchFiles.isNotEmpty) {
      torchFiles.sort((a, b) => b.size.compareTo(a.size));
      for (final f in torchFiles) {
        used.add(f.path);
      }
      final info = ModelFormatRouter.detectFileName(torchFiles.first.path);
      final repoName = (repoId ?? 'model').split('/').last;
      bundles.add(ModelBundle(
        id: _safeId('pytorch-$repoName'),
        title: '$repoName (PyTorch — نیاز به تبدیل)',
        formatInfo: info,
        quantization: null,
        files: torchFiles.take(6).toList(),
        totalSizeBytes: torchFiles.fold<int>(0, (s, f) => s + f.size),
        rootPrefix: null,
        primaryFile: torchFiles.first.path,
      ));
    }

    // Supported & smaller first; unsupported last.
    bundles.sort((a, b) {
      if (a.supported != b.supported) return a.supported ? -1 : 1;
      return a.totalSizeBytes.compareTo(b.totalSizeBytes);
    });
    return bundles;
  }

  static bool _isTorch(String ext) =>
      ext == '.safetensors' || ext == '.pt' || ext == '.pth' || ext == '.ckpt' || ext == '.h5' || ext == '.bin';

  static String? _detectOnnxQuant(List<HfFileEntry> files) {
    final names = files.map((f) => f.path.toLowerCase()).join(' ');
    if (RegExp(r'int8|quantized|q8').hasMatch(names)) return 'INT8';
    if (RegExp(r'fp16|float16').hasMatch(names)) return 'FP16';
    if (RegExp(r'fp32|float32').hasMatch(names)) return 'FP32';
    return null;
  }
}
