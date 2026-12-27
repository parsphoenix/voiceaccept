import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/storage/database.dart';
import 'package:voiceaccept/storage/history_search.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/ui/providers.dart';

TranscriptionRecord _rec(int id, DateTime at, {String? audio, String text = 'سلام', String? source}) =>
    TranscriptionRecord(
      id: id,
      text: text,
      createdAtMs: at.millisecondsSinceEpoch,
      durationMs: 1500,
      audioPath: audio,
      source: source ?? 'mic',
    );

void main() {
  group('HistoryQuery (SQL-backed search)', () {
    test('empty query builds no WHERE clause and newest order by default', () {
      const q = HistoryQuery();
      expect(q.whereClause, isNull);
      expect(q.whereArgs, isEmpty);
      expect(q.hasSearch, isFalse);
      expect(q.orderByClause, 'created_at DESC, id DESC');
    });

    test('text search matches transcript, title, model, source, language, audio path and local date', () {
      const q = HistoryQuery(text: '  گزارش  ');
      final where = q.whereClause!;
      expect(where, contains('text'));
      expect(where, contains('IFNULL(title'));
      expect(where, contains('LIKE ?'));
      expect(where, contains('model_id'));
      expect(where, contains('source'));
      expect(where, contains('language'));
      expect(where, contains('audio_path'));
      expect(where, contains(HistoryQuery.dateExpression));
      // Six bound placeholders, all using the same literal %term% pattern.
      expect('?'.allMatches(where).length, 6);
      expect(q.whereArgs, everyElement('%گزارش%'));
      expect(q.whereArgs.length, 6);
    });

    test('LIKE wildcards typed by the user are escaped so they match literally', () {
      const q = HistoryQuery(text: '50%_a\\b');
      expect(q.whereArgs.length, 6);
      expect(q.whereArgs.first, r'%50\%\_a\\b%');
      expect(q.whereArgs.toSet().length, 1);
      expect(HistoryQuery.escapeLike('100%'), r'100\%');
      expect(HistoryQuery.escapeLike('a_b'), r'a\_b');
      expect(HistoryQuery.escapeLike(r'c:\x'), r'c:\\x');
    });

    test('Persian and Arabic digits/letters are normalized for date and word search', () {
      expect(HistoryQuery.normalizeTerm('۱۴۰۵/۱۰/۰۶'), '1405/10/06');
      expect(HistoryQuery.normalizeTerm('٢٠٢٦/١٢/٢٧'), '2026/12/27');
      expect(HistoryQuery.normalizeTerm('كتاب عربي'), 'کتاب عربی');
      expect(const HistoryQuery(text: '۱۴۰۵').whereArgs.first, '%1405%');
    });

    test('filter chips add their clause and combine with search via AND', () {
      const audio = HistoryQuery(filter: HistoryFilter.withAudio);
      expect(audio.whereClause, "(audio_path IS NOT NULL AND audio_path != '')");
      expect(audio.whereArgs, isEmpty);

      const files = HistoryQuery(filter: HistoryFilter.filesOnly);
      expect(files.whereClause, "source = 'file'");

      const combined = HistoryQuery(text: 'جلسه', filter: HistoryFilter.withAudio);
      expect(combined.whereClause, contains(' AND '));
      expect(combined.whereArgs.length, 6);
    });

    test('sort order switches between newest, oldest and longest', () {
      expect(const HistoryQuery(sort: HistorySort.newest).orderByClause, 'created_at DESC, id DESC');
      expect(const HistoryQuery(sort: HistorySort.oldest).orderByClause, 'created_at ASC, id ASC');
      expect(const HistoryQuery(sort: HistorySort.longest).orderByClause, 'duration_ms DESC, created_at DESC, id DESC');
    });

    test('copyWith and equality work for state updates', () {
      const base = HistoryQuery();
      final next = base.copyWith(text: 'API', filter: HistoryFilter.withAudio, sort: HistorySort.oldest);
      expect(next.text, 'API');
      expect(next.filter, HistoryFilter.withAudio);
      expect(next.sort, HistorySort.oldest);
      expect(next == base, isFalse);
      expect(next == const HistoryQuery(text: 'API', filter: HistoryFilter.withAudio, sort: HistorySort.oldest), isTrue);
    });

    test('filter and sort extensions expose Persian labels', () {
      expect(HistoryFilter.all.labelFa, 'همه');
      expect(HistoryFilter.withAudio.labelFa, 'دارای صدا');
      expect(HistoryFilter.filesOnly.labelFa, 'فایل صوتی');
      expect(HistorySort.newest.labelFa, 'جدیدترین');
      expect(HistorySort.oldest.labelFa, 'قدیمی‌ترین');
      expect(HistorySort.longest.labelFa, 'طولانی‌ترین');
    });
  });

  group('Database schema v2 index for History pagination/search', () {
    test('schema version is 4 and ships the ordered created_at/id index', () {
      expect(AppDatabase.schemaVersion, 5);
      expect(AppDatabase.v2IndexStatements.length, 1);
      final stmt = AppDatabase.v2IndexStatements.single;
      expect(stmt, contains('idx_transcriptions_created_id'));
      expect(stmt, contains('created_at DESC, id DESC'));
      expect(stmt, contains('IF NOT EXISTS'));
    });
  });

  group('HistoryDateGrouper (date sections)', () {
    final now = DateTime(2026, 12, 27, 14, 30);

    test('labelFor classifies today, yesterday, this week and older (and future as today)', () {
      expect(HistoryDateGrouper.labelFor(DateTime(2026, 12, 27, 0, 5).millisecondsSinceEpoch, now), 'امروز');
      expect(HistoryDateGrouper.labelFor(DateTime(2026, 12, 28, 9, 0).millisecondsSinceEpoch, now), 'امروز');
      expect(HistoryDateGrouper.labelFor(DateTime(2026, 12, 26, 23, 59).millisecondsSinceEpoch, now), 'دیروز');
      expect(HistoryDateGrouper.labelFor(DateTime(2026, 12, 25, 12, 0).millisecondsSinceEpoch, now), 'این هفته');
      expect(HistoryDateGrouper.labelFor(DateTime(2026, 12, 21, 0, 0).millisecondsSinceEpoch, now), 'این هفته');
      expect(HistoryDateGrouper.labelFor(DateTime(2026, 12, 20, 23, 0).millisecondsSinceEpoch, now), 'قدیمی‌تر');
      expect(HistoryDateGrouper.labelFor(DateTime(2025, 1, 1).millisecondsSinceEpoch, now), 'قدیمی‌تر');
    });

    test('group keeps fixed section order, preserves record order and omits empty sections', () {
      final records = [
        _rec(1, DateTime(2026, 12, 27, 12)),
        _rec(2, DateTime(2026, 12, 27, 8)),
        _rec(3, DateTime(2026, 12, 24, 10)),
        _rec(4, DateTime(2026, 12, 10, 10)),
      ];
      final sections = HistoryDateGrouper.group(records, now: now);
      expect(sections.map((s) => s.label).toList(), ['امروز', 'این هفته', 'قدیمی‌تر']);
      expect(sections.first.records.map((r) => r.id).toList(), [1, 2]);
      expect(sections[1].records.single.id, 3);
      expect(sections.last.records.single.id, 4);
    });

    test('entries flattens headers + records for lazy ListView.builder', () {
      final records = [
        _rec(1, DateTime(2026, 12, 27, 12)),
        _rec(2, DateTime(2026, 12, 26, 12)),
      ];
      final entries = HistoryDateGrouper.entries(records, now: now);
      expect(entries.length, 4);
      expect(entries[0].isHeader, isTrue);
      expect(entries[0].header, 'امروز');
      expect(entries[1].record?.id, 1);
      expect(entries[2].header, 'دیروز');
      expect(entries[3].record?.id, 2);
      expect(HistoryDateGrouper.entries(const [], now: now), isEmpty);
    });
  });

  group('HistoryState copyWith (search + filter + sort)', () {
    test('keeps existing fields unless overridden', () {
      const s = HistoryState(query: 'سلام', filter: HistoryFilter.withAudio, sort: HistorySort.longest);
      final next = s.copyWith(loading: true);
      expect(next.query, 'سلام');
      expect(next.filter, HistoryFilter.withAudio);
      expect(next.sort, HistorySort.longest);
      expect(next.loading, isTrue);
    });
  });
}
