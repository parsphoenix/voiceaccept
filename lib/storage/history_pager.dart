/// Bounded, duplicate-free pagination helper used by the History screen.
///
/// Pages are appended in order; each item is identified by [keyOf] so a page
/// that overlaps a previous one (or a rebuild race) never produces duplicate
/// keys/items. Pagination stops as soon as a short/empty page arrives or a
/// page adds nothing new — so an infinite list can never happen.
class HistoryPager<T> {
  final int pageSize;
  final String Function(T item) keyOf;

  final List<T> _items = [];
  final Set<String> _keys = {};
  int _nextOffset = 0;
  bool _hasMore = true;

  HistoryPager({this.pageSize = 40, required this.keyOf});

  List<T> get items => List.unmodifiable(_items);
  int get length => _items.length;
  int get nextOffset => _nextOffset;
  bool get hasMore => _hasMore;
  bool get isEmpty => _items.isEmpty;

  /// Adds one fetched page. Returns the number of newly added items.
  int addPage(List<T> page) {
    var added = 0;
    for (final item in page) {
      final k = keyOf(item);
      if (_keys.add(k)) {
        _items.add(item);
        added++;
      }
    }
    _nextOffset += page.length;
    if (page.length < pageSize || page.isEmpty || added == 0) {
      _hasMore = false;
    }
    return added;
  }

  void reset() {
    _items.clear();
    _keys.clear();
    _nextOffset = 0;
    _hasMore = true;
  }

  /// Removes a single item (used after deleting a history row).
  bool removeWhere(bool Function(T item) test) {
    var removed = false;
    for (var i = _items.length - 1; i >= 0; i--) {
      if (test(_items[i])) {
        _keys.remove(keyOf(_items[i]));
        _items.removeAt(i);
        removed = true;
      }
    }
    return removed;
  }
}
