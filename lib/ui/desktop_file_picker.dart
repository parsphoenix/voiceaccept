import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/env_compat.dart';
import '../system_integration/desktop_integration.dart';
import '../system_integration/desktop_support.dart';
import '../system_integration/platform_bridge.dart';
import 'providers.dart';
import 'widgets/app_widgets.dart';

/// Picks a local file on any platform:
///
/// - Android: the native file picker through `PlatformBridge.pickFile`.
/// - Desktop: a clean in-app dialog with a **native OS picker button**
///   («انتخاب فایل از کامپیوتر» — Windows `GetOpenFileNameW` in the runner,
///   Linux `zenity`/`kdialog`), which fills the path field automatically and
///   is ready to transcribe. The path can also be typed manually.
Future<PickedFile?> pickFileForImport(
  BuildContext context,
  WidgetRef ref, {
  String kind = 'audio',
}) async {
  final support = ref.read(platformSupportProvider);
  if (support.isAndroid) {
    return ref.read(platformBridgeProvider).pickFile(kind: kind);
  }
  return showDesktopPathPicker(context, kind: kind, support: support);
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

/// Pure command builders / output parsers for the Linux native file dialogs
/// (`zenity` / `kdialog`), unit tested.
class DesktopFileDialogCommands {
  DesktopFileDialogCommands._();

  static String titleFa(String kind) => switch (kind) {
        'audio' => 'انتخاب فایل صوتی',
        'backup' => 'انتخاب فایل پشتیبان',
        'dictionary' => 'انتخاب فایل واژه‌نامه',
        'model' => 'انتخاب فایل مدل',
        _ => 'انتخاب فایل',
      };

  static String filterFa(String kind) => switch (kind) {
        'audio' => 'فایل‌های صوتی (*.wav *.mp3 *.m4a *.aac *.wma *.flac *.ogg *.opus) | *.wav *.mp3 *.m4a *.aac *.wma *.flac *.ogg *.opus',
        'backup' => 'پشتیبان VoiceAccept (*.vab) | *.vab',
        'dictionary' => 'فایل واژه‌نامه (*.txt *.tsv *.csv *.json) | *.txt *.tsv *.csv *.json',
        'model' => 'مدل‌ها (*.bin *.gguf *.ggml *.tzf *.tzf.gz) | *.bin *.gguf *.ggml *.tzf *.gz',
        _ => 'همهٔ فایل‌ها | *',
      };

  static List<String> zenityArgs(String kind) => [
        '--file-selection',
        '--title=${titleFa(kind)}',
        '--file-filter=${filterFa(kind)}',
      ];

  static List<String> kdialogArgs(String kind) => [
        '--getopenfilename',
        '.',
        filterFa(kind),
      ];

  /// First non-empty line of the dialog's stdout, or null when cancelled.
  static String? parsePath(String output) {
    for (final line in output.replaceAll('\r', '\n').split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return expandUserPath(trimmed);
    }
    return null;
  }
}

/// Invokes the native OS picker (Windows runner channel / Linux zenity+kdialog)
/// and returns a validated [PickedFile] or null when cancelled/unavailable.
class DesktopNativeFilePicker {
  final DesktopPlatformSupport support;
  final Future<ProcessResult> Function(String executable, List<String> arguments)? runner;
  final Future<Map<String, Object?>?> Function({String kind})? windowsPicker;

  DesktopNativeFilePicker({
    DesktopPlatformSupport? support,
    this.runner,
    this.windowsPicker,
  }) : support = support ?? DesktopPlatformSupport.current();

  Future<PickedFile?> pick({String kind = 'audio'}) async {
    if (support.isWindows) {
      final fn = windowsPicker ??
          ({String kind = 'audio'}) => DesktopNativeBridge.pickFileNative(kind: kind);
      try {
        final map = await fn(kind: kind);
        if (map == null) return null;
        final path = (map['path'] ?? '').toString().trim();
        if (path.isEmpty) return null;
        final picked = pickedFileFromPath(path);
        if (picked != null) return picked;
        // The native dialog only returns existing files, but if the stat failed
        // still hand the path back with the native size when available.
        final size = (map['sizeBytes'] as num?)?.toInt() ?? 0;
        return PickedFile(path: expandUserPath(path), name: p.basename(path), sizeBytes: size);
      } catch (_) {
        return null;
      }
    }
    if (support.isLinux) {
      final run = runner ?? (String exe, List<String> args) => Process.run(exe, args);
      try {
        final res = await run('zenity', DesktopFileDialogCommands.zenityArgs(kind));
        if (res.exitCode == 0) {
          final path = DesktopFileDialogCommands.parsePath(res.stdout.toString());
          if (path != null) return pickedFileFromPath(path);
        }
        if (res.exitCode == 1 || res.exitCode == 5) return null; // user cancelled
      } catch (_) {}
      try {
        final res = await run('kdialog', DesktopFileDialogCommands.kdialogArgs(kind));
        if (res.exitCode == 0) {
          final path = DesktopFileDialogCommands.parsePath(res.stdout.toString());
          if (path != null) return pickedFileFromPath(path);
        }
      } catch (_) {}
      return null;
    }
    return null;
  }
}

Future<PickedFile?> showDesktopPathPicker(
  BuildContext context, {
  String kind = 'audio',
  String? initialPath,
  DesktopPlatformSupport? support,
}) {
  return showDialog<PickedFile?>(
    context: context,
    builder: (ctx) => _DesktopPathDialog(
      kind: kind,
      initialPath: initialPath,
      support: support ?? DesktopPlatformSupport.current(),
    ),
  );
}

class _DesktopPathDialog extends StatefulWidget {
  final String kind;
  final String? initialPath;
  final DesktopPlatformSupport support;

  const _DesktopPathDialog({required this.kind, this.initialPath, required this.support});

  @override
  State<_DesktopPathDialog> createState() => _DesktopPathDialogState();
}

class _DesktopPathDialogState extends State<_DesktopPathDialog> {
  late final TextEditingController _ctrl;
  String _error = '';
  String _browseNote = '';
  bool _browsing = false;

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

  String get _title => DesktopFileDialogCommands.titleFa(widget.kind);

  String get _hint => switch (widget.kind) {
        'audio' =>
          'مثلاً ~/Downloads/voice.wav — WAV بدون ابزار اضافه؛ روی ویندوز mp3/m4a/aac/wma/flac با Media Foundation بدون ffmpeg',
        'backup' => 'مثلاً ~/Downloads/VoiceAccept/voiceaccept_backup_14050101_120000.vab',
        'dictionary' => 'مثلاً ~/Downloads/words.txt  (هر خط: spoken => replacement؛ .txt و .csv و .json پشتیبانی می‌شوند)',
        'model' => 'مثلاً ~/Downloads/ggml-base-q5_1.bin  (Whisper ‎.bin/‎.ggml/‎.gguf برای ‎whisper-cli)',
        _ => 'مسیر کامل فایل',
      };

  String get _confirmLabel => switch (widget.kind) {
        'audio' => 'رونویسی فایل',
        'backup' => 'بازیابی پشتیبان',
        'dictionary' => 'وارد کردن واژه‌نامه',
        'model' => 'افزودن مدل',
        _ => 'انتخاب فایل',
      };

  Future<void> _browse() async {
    if (_browsing) return;
    setState(() {
      _browsing = true;
      _browseNote = '';
      _error = '';
    });
    try {
      final picker = DesktopNativeFilePicker(support: widget.support);
      final picked = await picker.pick(kind: widget.kind);
      if (!mounted) return;
      if (picked != null) {
        setState(() {
          _ctrl.text = picked.path;
          _browseNote = 'فایل انتخاب شد: ${picked.name}';
        });
      } else {
        setState(() => _browseNote = 'دیالوگ بومی بسته شد؛ می‌توانید مسیر را دستی وارد کنید.');
      }
    } catch (e) {
      if (mounted) setState(() => _browseNote = 'دیالوگ بومی در دسترس نبود؛ مسیر را دستی وارد کنید.');
    } finally {
      if (mounted) setState(() => _browsing = false);
    }
  }

  void _submit() {
    final picked = pickedFileFromPath(_ctrl.text);
    if (picked == null) {
      final expanded = expandUserPath(_ctrl.text);
      setState(() {
        _error = expanded.isEmpty
            ? 'مسیر فایل را وارد کنید یا از دکمهٔ «انتخاب فایل از کامپیوتر» استفاده کنید'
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
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.support.isWindows
                    ? 'با دکمهٔ زیر دیالوگ بومی ویندوز باز می‌شود و مسیر انتخاب‌شده خودکار در کادر قرار می‌گیرد؛ پیدا کردن فایل صوتی هم بدون ffmpeg ممکن است.'
                    : 'با دکمهٔ زیر دیالوگ بومی سیستم باز می‌شود و مسیر انتخاب‌شده خودکار در کادر قرار می‌گیرد. می‌توانید مسیر کامل را دستی هم وارد کنید.',
                style: const TextStyle(fontSize: 11.5, height: 1.6),
              ),
              const SizedBox(height: 8),
              TonalPillButton(
                label: _browsing ? 'در حال باز کردن دیالوگ…' : 'انتخاب فایل از کامپیوتر',
                icon: 'file_audio',
                expanded: true,
                onPressed: _browsing ? null : _browse,
              ),
              if (_browseNote.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(_browseNote,
                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.5)),
              ],
              const SizedBox(height: 10),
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
                  child: Text(_error,
                      style: TextStyle(fontSize: 11.5, color: scheme.error, height: 1.5)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
        FilledButton(onPressed: _submit, child: Text(_confirmLabel)),
      ],
    );
  }
}
