import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../audio/wav_codec.dart';

/// One unfinished recording found on disk after an app kill / crash (v1.6.0).
class RecoverableSession {
  final String id;
  final int startedAtMs;
  final String text;
  final int durationMs;
  final List<String> audioChunks;

  const RecoverableSession({
    required this.id,
    required this.startedAtMs,
    required this.text,
    required this.durationMs,
    this.audioChunks = const [],
  });

  bool get hasAudio => audioChunks.isNotEmpty;
  bool get hasContent => text.trim().isNotEmpty || hasAudio;
}

/// Crash-safe append-only journal for long recordings (v1.6.0).
///
/// While recording, the controller writes:
///  - every audio chunk (~20 s, 16 kHz mono WAV) to `sessions/<id>/chunk_*.wav`
///  - a JSON line with the latest confirmed/provisional transcript.
///
/// On a clean finish [complete] writes a `done` marker; on the next launch
/// [listRecoverable] returns every session folder without that marker, and
/// [recoverAudio] concatenates the audio chunks into one WAV so the recording
/// and its transcript are not lost when Android kills the app mid-recording.
class SessionJournal {
  final Directory sessionDir;
  final String id;
  final int startedAtMs;

  final List<Float32List> _pending = [];
  int _pendingSamples = 0;
  int _chunkIndex = 0;
  int _totalSamples = 0;

  static const int flushIntervalSamples = 16000 * 20; // ~20 s
  static const String journalFile = 'journal.jsonl';

  SessionJournal._(this.sessionDir, this.id, this.startedAtMs);

  /// Creates a new session folder and writes its meta line.
  static Future<SessionJournal> start(Directory root, {String? id, DateTime? now}) async {
    final sid = id ?? now?.millisecondsSinceEpoch.toString() ?? DateTime.now().millisecondsSinceEpoch.toString();
    final dir = Directory(p.join(root.path, 'sessions', sid));
    await dir.create(recursive: true);
    final started = now?.millisecondsSinceEpoch ?? DateTime.now().millisecondsSinceEpoch;
    final journal = SessionJournal._(dir, sid, started);
    await journal._appendLine({'type': 'meta', 'id': sid, 'startedAtMs': started});
    return journal;
  }

  File get _journal => File(p.join(sessionDir.path, journalFile));
  File get _doneMarker => File(p.join(sessionDir.path, 'done'));

  Future<void> _appendLine(Map<String, Object?> line) async {
    await _journal.writeAsString('${jsonEncode(line)}\n', mode: FileMode.append, flush: true);
  }

  /// Buffers [samples] (16 kHz mono PCM); returns true when a flush is due.
  bool appendAudio(Float32List samples) {
    if (samples.isEmpty) return false;
    _pending.add(samples);
    _pendingSamples += samples.length;
    _totalSamples += samples.length;
    return _pendingSamples >= flushIntervalSamples;
  }

  /// Writes buffered audio to a new chunk WAV file and journals its name.
  Future<void> flushAudio() async {
    if (_pending.isEmpty) return;
    final total = _pendingSamples;
    final merged = Float32List(total);
    var off = 0;
    for (final part in _pending) {
      merged.setRange(off, off + part.length, part);
      off += part.length;
    }
    _pending.clear();
    _pendingSamples = 0;
    final name = 'chunk_${_chunkIndex.toString().padLeft(4, '0')}.wav';
    final file = File(p.join(sessionDir.path, name));
    await file.writeAsBytes(WavCodec.encodeWav16(merged), flush: true);
    await _appendLine({
      'type': 'audio',
      'file': name,
      'samples': total,
      'offsetMs': (_totalSamples - total) * 1000 ~/ 16000,
    });
    _chunkIndex++;
  }

  /// Journals the latest transcript text (confirmed, optionally + provisional).
  Future<void> appendTranscript(String confirmed, {String provisional = ''}) async {
    await _appendLine({
      'type': 'text',
      't': DateTime.now().millisecondsSinceEpoch,
      'confirmed': confirmed,
      if (provisional.trim().isNotEmpty) 'provisional': provisional,
    });
  }

  /// Flushes everything and marks the session as finished (no recovery needed).
  Future<void> complete() async {
    await flushAudio();
    try {
      await _doneMarker.writeAsString('${DateTime.now().millisecondsSinceEpoch}', flush: true);
    } catch (_) {}
  }

  /// Discards the session files without completing (used when the user
  /// chooses not to recover or when the session produced nothing).
  Future<void> discard() async {
    try {
      if (await sessionDir.exists()) await sessionDir.delete(recursive: true);
    } catch (_) {}
  }

  int get bufferedSamples => _pendingSamples;

  // ---------------------------------------------------------------------------
  // Recovery (static, used on app launch)
  // ---------------------------------------------------------------------------

  static Future<List<RecoverableSession>> listRecoverable(Directory root) async {
    final sessionsDir = Directory(p.join(root.path, 'sessions'));
    if (!await sessionsDir.exists()) return const [];
    final out = <RecoverableSession>[];
    final entries = await sessionsDir.list().toList();
    for (final e in entries) {
      if (e is! Directory) continue;
      final id = p.basename(e.path);
      if (await File(p.join(e.path, 'done')).exists()) continue;
      final journal = File(p.join(e.path, journalFile));
      if (!await journal.exists()) continue;
      final rec = await _parseSession(e, id);
      if (rec != null && rec.hasContent) out.add(rec);
    }
    out.sort((a, b) => b.startedAtMs.compareTo(a.startedAtMs));
    return out;
  }

  static Future<RecoverableSession?> _parseSession(Directory dir, String id) async {
    final journal = File(p.join(dir.path, journalFile));
    var startedAt = 0;
    var text = '';
    var audioSamples = 0;
    final chunks = <String>[];
    try {
      final lines = await journal.readAsLines();
      for (final line in lines) {
        if (line.trim().isEmpty) continue;
        final dec = jsonDecode(line);
        if (dec is! Map) continue;
        final type = dec['type'];
        if (type == 'meta') {
          startedAt = (dec['startedAtMs'] as num?)?.toInt() ?? startedAt;
        } else if (type == 'audio') {
          final f = dec['file'];
          if (f is String && f.isNotEmpty) {
            chunks.add(f);
            audioSamples += (dec['samples'] as num?)?.toInt() ?? 0;
          }
        } else if (type == 'text') {
          final c = (dec['confirmed'] as String?)?.trim() ?? '';
          final prov = (dec['provisional'] as String?)?.trim() ?? '';
          final combined = [c, prov].where((s) => s.isNotEmpty).join(' ').trim();
          if (combined.isNotEmpty) text = combined;
        }
      }
    } catch (_) {
      return null;
    }
    return RecoverableSession(
      id: id,
      startedAtMs: startedAt,
      text: text,
      durationMs: audioSamples * 1000 ~/ 16000,
      audioChunks: chunks,
    );
  }

  /// Concatenates all audio chunks of [session] into a single WAV file under
  /// `<root>/sessions/recovered_<id>.wav`. Returns its path (null if no audio).
  static Future<String?> recoverAudio(Directory root, RecoverableSession session) async {
    if (session.audioChunks.isEmpty) return null;
    final dir = Directory(p.join(root.path, 'sessions', session.id));
    final parts = <Float32List>[];
    var total = 0;
    for (final name in session.audioChunks) {
      try {
        final file = File(p.join(dir.path, name));
        if (!await file.exists()) continue;
        final dec = WavCodec.decodeTo16kMono(await file.readAsBytes());
        if (dec == null || dec.samples.isEmpty) continue;
        parts.add(dec.samples);
        total += dec.samples.length;
      } catch (_) {}
    }
    if (parts.isEmpty || total == 0) return null;
    final merged = Float32List(total);
    var off = 0;
    for (final part in parts) {
      merged.setRange(off, off + part.length, part);
      off += part.length;
    }
    final outPath = p.join(root.path, 'sessions', 'recovered_${session.id}.wav');
    await File(outPath).writeAsBytes(WavCodec.encodeWav16(merged), flush: true);
    return outPath;
  }

  /// Removes a recovered session's journal folder.
  static Future<void> discardSession(Directory root, String id) async {
    final dir = Directory(p.join(root.path, 'sessions', id));
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}
