import 'models.dart';

/// Filter chips shown under the History search bar.
enum HistoryFilter { all, withAudio, filesOnly, starred, pinned }

/// Sort order for the History feed.
enum HistorySort { newest, oldest, longest }

extension HistoryFilterX on HistoryFilter {
  String get labelFa => switch (this) {
        HistoryFilter.all => 'همه',
        HistoryFilter.withAudio => 'دارای صدا',
        HistoryFilter.filesOnly => 'فایل صوتی',
        HistoryFilter.starred => 'ستاره‌دار',
        HistoryFilter.pinned => 'سنجاق‌شده',
      };
}

extension HistorySortX on HistorySort {
  String get labelFa => switch (this) {
        HistorySort.newest => 'جدیدترین',
        HistorySort.oldest => 'قدیمی‌ترین',
        HistorySort.longest => 'طولانی‌ترین',
      };
}

/// Pure, testable description of a History search: builds the SQL `WHERE`,
/// bound arguments and `ORDER BY` used by [TranscriptionRepository].
///
/// Search is case-insensitive for Latin text (SQLite LIKE) and matches the
/// transcript text, model id, source, language and local date (so queries like
/// `2026/12/27` and Persian-digit dates work too). Wildcards `%`, `_` and `\`
/// typed by the user are escaped so they match literally.
class HistoryQuery {
  final String text;
  final HistoryFilter filter;
  final HistorySort sort;

  /// v1.6.0: when non-null, only notes inside this colored folder.
  final String? folderId;

  const HistoryQuery({
    this.text = '',
    this.filter = HistoryFilter.all,
    this.sort = HistorySort.newest,
    this.folderId,
  });

  String get trimmedText => text.trim();

  static const String _dateExpr = "strftime('%Y/%m/%d', created_at / 1000, 'unixepoch', 'localtime')";

  /// The local-date expression used inside the SQL search clause.
  static String get dateExpression => _dateExpr;

  /// Escapes LIKE wildcard characters using `\` as the escape character.
  static String escapeLike(String input) => input
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  /// Normalizes Persian/Arabic digits and letters for the search term so
  /// «۱۴۰۵/۱۰/۰۶» and «1405/10/06» find the same row.
  static String normalizeTerm(String input) {
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const latin = '0123456789';
    final sb = StringBuffer();
    for (final rune in input.runes) {
      final ch = String.fromCharCode(rune);
      final pi = persian.indexOf(ch);
      final ai = arabic.indexOf(ch);
      if (pi >= 0) {
        sb.write(latin[pi]);
      } else if (ai >= 0) {
        sb.write(latin[ai]);
      } else if (ch == 'ي' || ch == 'ى') {
        sb.write('ی');
      } else if (ch == 'ك') {
        sb.write('ک');
      } else {
        sb.write(ch);
      }
    }
    return sb.toString();
  }

  /// SQL `WHERE` clause (without the `WHERE` keyword) or null when unfiltered.
  String? get whereClause {
    final clauses = <String>[];
    if (trimmedText.isNotEmpty) {
      clauses.add(
        "((text || char(10) || IFNULL(title, '')) LIKE ? ESCAPE '\\' "
        "OR IFNULL(model_id, '') LIKE ? ESCAPE '\\' "
        "OR IFNULL(source, '') LIKE ? ESCAPE '\\' "
        "OR IFNULL(language, '') LIKE ? ESCAPE '\\' "
        "OR IFNULL(audio_path, '') LIKE ? ESCAPE '\\' "
        "OR $_dateExpr LIKE ? ESCAPE '\\')",
      );
    }
    switch (filter) {
      case HistoryFilter.all:
        break;
      case HistoryFilter.withAudio:
        clauses.add("(audio_path IS NOT NULL AND audio_path != '')");
        break;
      case HistoryFilter.filesOnly:
        clauses.add("source = 'file'");
        break;
      case HistoryFilter.starred:
        clauses.add('starred = 1');
        break;
      case HistoryFilter.pinned:
        clauses.add('pinned = 1');
        break;
    }
    final folder = folderId?.trim() ?? '';
    if (folder.isNotEmpty) {
      clauses.add('folder_id = ?');
    }
    return clauses.isEmpty ? null : clauses.join(' AND ');
  }

  /// Bound arguments matching [whereClause] placeholders in order.
  List<Object?> get whereArgs {
    final out = <Object?>[];
    if (trimmedText.isNotEmpty) {
      final pattern = '%${escapeLike(normalizeTerm(trimmedText))}%';
      out.addAll(List<Object?>.filled(6, pattern));
    }
    final folder = folderId?.trim() ?? '';
    if (folder.isNotEmpty) out.add(folder);
    return out;
  }

  String get orderByClause => switch (sort) {
        HistorySort.newest => 'created_at DESC, id DESC',
        HistorySort.oldest => 'created_at ASC, id ASC',
        HistorySort.longest => 'duration_ms DESC, created_at DESC, id DESC',
      };

  /// Order actually used by the repository: pinned (سنجاق) records always come
  /// first, then the selected sort order.
  String get effectiveOrderByClause => 'pinned DESC, $orderByClause';

  bool get hasSearch => trimmedText.isNotEmpty;

  HistoryQuery copyWith({String? text, HistoryFilter? filter, HistorySort? sort, String? folderId, bool clearFolder = false}) =>
      HistoryQuery(
        text: text ?? this.text,
        filter: filter ?? this.filter,
        sort: sort ?? this.sort,
        folderId: clearFolder ? null : (folderId ?? this.folderId),
      );

  @override
  bool operator ==(Object other) =>
      other is HistoryQuery &&
      other.text == text &&
      other.filter == filter &&
      other.sort == sort &&
      other.folderId == folderId;

  @override
  int get hashCode => Object.hash(text, filter, sort, folderId);
}

/// One dated section of the History feed (`امروز`، `دیروز`، `این هفته`،
/// `قدیمی‌تر`).
class HistorySection {
  final String label;
  final List<TranscriptionRecord> records;

  const HistorySection({required this.label, required this.records});
}

/// One row of the flattened, lazily-built History list: either a date header
/// or a transcript card.
class HistoryListEntry {
  final String? header;
  final TranscriptionRecord? record;

  const HistoryListEntry.header(this.header) : record = null;
  const HistoryListEntry.record(this.record) : header = null;

  bool get isHeader => header != null;
}

/// Groups records into clean date sections for the History `ListView.builder`.
class HistoryDateGrouper {
  HistoryDateGrouper._();

  static const String today = 'امروز';
  static const String yesterday = 'دیروز';
  static const String thisWeek = 'این هفته';
  static const String older = 'قدیمی‌تر';

  /// Ordered labels of the four sections.
  static const List<String> order = [today, yesterday, thisWeek, older];

  /// Section label for a record timestamp relative to [now] (local time).
  static String labelFor(int createdAtMs, DateTime now) {
    final d = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final todayStart = DateTime(now.year, now.month, now.day);
    final dayStart = DateTime(d.year, d.month, d.day);
    final diffDays = todayStart.difference(dayStart).inDays;
    if (diffDays <= 0) return today;
    if (diffDays == 1) return yesterday;
    if (diffDays < 7) return thisWeek;
    return older;
  }

  /// Groups [records] (in the order returned by the query) into sections,
  /// omitting empty sections and keeping the fixed section order.
  static List<HistorySection> group(List<TranscriptionRecord> records, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final buckets = <String, List<TranscriptionRecord>>{};
    for (final r in records) {
      buckets.putIfAbsent(labelFor(r.createdAtMs, ref), () => []).add(r);
    }
    return [
      for (final label in order)
        if (buckets[label] != null && buckets[label]!.isNotEmpty)
          HistorySection(label: label, records: List.unmodifiable(buckets[label]!)),
    ];
  }

  /// Flattens records into header + record entries so a `ListView.builder` can
  /// lazily render the grouped feed.
  static List<HistoryListEntry> entries(List<TranscriptionRecord> records, {DateTime? now}) {
    final out = <HistoryListEntry>[];
    for (final section in group(records, now: now)) {
      out.add(HistoryListEntry.header(section.label));
      for (final r in section.records) {
        out.add(HistoryListEntry.record(r));
      }
    }
    return out;
  }
}
