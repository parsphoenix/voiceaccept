import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/storage/history_pager.dart';
import 'package:voiceaccept/storage/models.dart';

TranscriptionRecord _rec(int id) => TranscriptionRecord(
      id: id,
      text: 'متن $id',
      createdAtMs: 1000 - id,
    );

void main() {
  group('HistoryPager (A6 bounded pagination)', () {
    test('stops at the end after a short page and never repeats keys', () {
      final all = [for (var i = 1; i <= 95; i++) _rec(i)];
      final pager = HistoryPager<TranscriptionRecord>(
        pageSize: 40,
        keyOf: (r) => r.id.toString(),
      );
      var pages = 0;
      while (pager.hasMore && pages < 100) {
        final start = pager.nextOffset;
        final page = all.skip(start).take(40).toList();
        pager.addPage(page);
        pages++;
      }
      expect(pages, 3); // 40 + 40 + 15 → terminates
      expect(pager.hasMore, isFalse);
      expect(pager.length, 95);
      expect(pager.items.map((r) => r.id).toSet().length, 95);
      // Calling addPage after the end (e.g. a stale footer trigger) does nothing.
      expect(pager.addPage(const []), 0);
      expect(pager.length, 95);
      expect(pager.hasMore, isFalse);
    });

    test('a page full of duplicates adds nothing and terminates pagination', () {
      final pager = HistoryPager<TranscriptionRecord>(
        pageSize: 3,
        keyOf: (r) => r.id.toString(),
      );
      expect(pager.addPage([_rec(1), _rec(2), _rec(3)]), 3);
      expect(pager.hasMore, isTrue);
      // Server returns the same rows again (duplicate keys).
      expect(pager.addPage([_rec(1), _rec(2), _rec(3)]), 0);
      expect(pager.hasMore, isFalse);
      expect(pager.length, 3);
    });

    test('a full unique page keeps hasMore true; empty page ends it', () {
      final pager = HistoryPager<TranscriptionRecord>(
        pageSize: 2,
        keyOf: (r) => r.id.toString(),
      );
      expect(pager.addPage([_rec(1), _rec(2)]), 2);
      expect(pager.hasMore, isTrue);
      expect(pager.addPage(const []), 0);
      expect(pager.hasMore, isFalse);
    });

    test('reset restarts cleanly and removeWhere drops deleted rows', () {
      final pager = HistoryPager<TranscriptionRecord>(pageSize: 2, keyOf: (r) => r.id.toString());
      pager.addPage([_rec(1), _rec(2)]);
      expect(pager.removeWhere((r) => r.id == 2), isTrue);
      expect(pager.length, 1);
      expect(pager.removeWhere((r) => r.id == 99), isFalse);
      pager.reset();
      expect(pager.length, 0);
      expect(pager.hasMore, isTrue);
      expect(pager.nextOffset, 0);
      pager.addPage([_rec(2)]);
      expect(pager.length, 1); // key was released on removeWhere
    });
  });
}
