import 'dart:async';
import 'dart:io';

/// Auto-saved draft of the Dictation Studio writing surface.
///
/// Persists the editor text to a small file inside the app documents directory
/// (debounced) so an unfinished transcript survives app restarts.
class DraftStore {
  final Directory? directory;
  final Duration debounce;
  Timer? _timer;
  String _pending = '';
  final String fileName;

  DraftStore({this.directory, this.debounce = const Duration(milliseconds: 700), this.fileName = 'studio_draft.txt'});

  File? get _file => directory == null ? null : File('${directory!.path}${Platform.pathSeparator}$fileName');

  Future<String> load() async {
    final f = _file;
    if (f == null) return '';
    try {
      if (await f.exists()) return await f.readAsString();
    } catch (_) {}
    return '';
  }

  /// Schedules a debounced write of [text].
  void save(String text) {
    _pending = text;
    _timer?.cancel();
    _timer = Timer(debounce, () => flush());
  }

  /// Writes the pending text immediately.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final f = _file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      await f.writeAsString(_pending);
    } catch (_) {}
  }

  Future<void> clear() async {
    _pending = '';
    _timer?.cancel();
    _timer = null;
    final f = _file;
    if (f == null) return;
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
