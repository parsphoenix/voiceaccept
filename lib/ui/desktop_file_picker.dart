import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/env_compat.dart';
import '../system_integration/platform_bridge.dart';
import 'providers.dart';

/// Picks a local file on any platform:
///
/// - Android: the native file picker through `PlatformBridge.pickFile`.
/// - Desktop: a clean in-app path dialog (absolute path or `~/…`), validated
///   on disk. This needs no extra native plugin (no GTK dialog dependency), so
///   desktop builds stay lightweight and never fail on missing plugin code.
Future<PickedFile?> pickFileForImport(
  BuildContext context,
  WidgetRef ref, {
  String kind = 'audio',
}) async {
  final support = ref.read(platformSupportProvider);
  if (support.isAndroid) {
    return ref.read(platformBridgeProvider).pickFile(kind: kind);
  }
  return showDesktopPathPicker(context, kind: kind);
}

/// Expands a leading `~` and normalises the path.
String expandUserPath(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return value;
  // Strip matching quotes pasted from a file manager address bar.
  if (value.length >= 2 &&
      ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'")))) {
    value = value.substring(1, value.length - 1).trim();
  }
  if (value == '~' || value.startsWith('~/') || value.startsWith(r'~\')) {
    final home = EnvCompat.nonEmpty('HOME') ?? EnvCompat.nonEmpty('USERPROFILE') ?? '';
    if (home.isNotEmpty) {
      value = p.join(home, value.length > 1 ? value.substring(2) : '');
    }
  }
  if (value.toLowerCase().startsWith('file://')) {
    try {
      value = Uri.parse(value).toFilePath();
    } catch (_) {}
  }
  return value;
}

/// Checks a path on disk and builds a [PickedFile] for it.
PickedFile? pickedFileFromPath(String rawPath) {
  final path = expandUserPath(rawPath);
  if (path.isEmpty) return null;
  final type = FileSystemEntity.typeSync(path);
  if (type != FileSystemEntityType.file) return null;
  final stat = FileStat.statSync(path);
  return PickedFile(
    path: path,
    name: p.basename(path),
    sizeBytes: stat.size < 0 ? 0 : stat.size,
  );
}

Future<PickedFile?> showDesktopPathPicker(
  BuildContext context, {
  String kind = 'audio',
  String? initialPath,
}) {
  return showDialog<PickedFile?>(
    context: context,
    builder: (ctx) => _DesktopPathDialog(kind: kind, initialPath: initialPath),
  );
}

class _DesktopPathDialog extends StatefulWidget {
  final String kind;
  final String? initialPath;

  const _DesktopPathDialog({required this.kind, this.initialPath});

  @override
  State<_DesktopPathDialog> createState() => _DesktopPathDialogState();
}

class _DesktopPathDialogState extends State<_DesktopPathDialog> {
  late final TextEditingController _ctrl;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialPath ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String get _title => switch (widget.kind) {
        'audio' => 'انتخاب فایل صوتی',
        'backup' => 'انتخاب فایل پشتیبان',
        'dictionary' => 'انتخاب فایل واژه‌نامه',
        'model' => 'انتخاب فایل مدل',
        _ => 'انتخاب فایل',
      };

  String get _hint => switch (widget.kind) {
        'audio' => 'مثلاً ~/Downloads/voice.wav  —  WAV بدون ابزار اضافه؛ mp3/ogg/opus/m4a/flac با ffmpeg',
        'backup' => 'مثلاً ~/Downloads/VoiceAccept/voiceaccept_backup_14050101_120000.vab',
        'dictionary' => 'مثلاً ~/Downloads/words.txt  (هر خط: spoken => replacement)',
        'model' => 'مثلاً ~/Downloads/ggml-base-q5_1.bin  (Whisper ‎.bin/‎.ggml/‎.gguf برای ‎whisper-cli)',
        _ => 'مسیر کامل فایل',
      };

  void _submit() {
    final picked = pickedFileFromPath(_ctrl.text);
    if (picked == null) {
      final expanded = expandUserPath(_ctrl.text);
      setState(() {
        _error = expanded.isEmpty
            ? 'مسیر فایل را وارد کنید'
            : 'فایلی در این مسیر پیدا نشد: $expanded';
      });
      return;
    }
    Navigator.pop(context, picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(_title),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'در نسخهٔ دسکتاپ فایل را با مسیر کامل آن انتخاب کنید (کپی مسیر از مدیر فایل کافی است). '
              'دکمهٔ کپی مسیر فایل در پوشهٔ خروجی هم در دیالوگ خروجی‌ها در دسترس است.',
              style: TextStyle(fontSize: 11.5, height: 1.6),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _ctrl,
              autofocus: true,
              textDirection: TextDirection.ltr,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'مسیر فایل',
                hintText: _hint,
                isDense: true,
              ),
            ),
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error, style: TextStyle(fontSize: 11.5, color: scheme.error, height: 1.5)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
        FilledButton(onPressed: _submit, child: const Text('انتخاب فایل')),
      ],
    );
  }
}
