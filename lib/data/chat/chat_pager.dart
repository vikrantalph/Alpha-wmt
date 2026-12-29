import '../../domain/models/chat.dart';

/// Whole days to show, both ends included.
class ChatDates {
  ChatDates(DateTime from, DateTime to)
    : from = DateTime(from.year, from.month, from.day),
      to = DateTime(to.year, to.month, to.day);

  final DateTime from;
  final DateTime to;

  int get start => from.millisecondsSinceEpoch;

  /// First moment after the range.
  int get end => DateTime(to.year, to.month, to.day + 1).millisecondsSinceEpoch;

  bool holds(int at) => at >= start && at < end;
}

/// One stored message. [message] is null when it could not be read.
typedef ChatRow = ({String key, ChatMessage? message});

/// Reads up to [limit] of the newest rows with keys in `[from, before)`.
typedef ChatFetch = Future<List<ChatRow>> Function({
  String? from,
  String? before,
  required int limit,
});

const _pushChars =
    '-0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz';

/// The time part of a Firebase push id made at [millis].
String pushKeyAt(int millis) {
  final chars = List.filled(8, '-');
  var rest = millis;
  for (var i = 7; i >= 0; i--) {
    chars[i] = _pushChars[rest % 64];
    rest ~/= 64;
  }
  return chars.join();
}

/// Reads one conversation a page at a time, newest page first.
///
/// Pages already read are kept, so moving back and forth costs nothing.
class ChatPager {
  ChatPager(this._fetch, {this.dates, this.size = 50}) {
    final range = dates;
    if (range != null) {
      // Keys carry the sender's clock and are made before an upload starts,
      // so read a little wider and filter on the server time.
      const slack = 12 * 60 * 60 * 1000;
      _from = pushKeyAt(range.start - slack);
      _cursor = pushKeyAt(range.end + slack);
    }
  }

  final ChatFetch _fetch;
  final ChatDates? dates;
  final int size;

  final List<List<ChatMessage>> _pages = [];
  final List<ChatMessage> _ahead = [];
  String? _from;
  String? _cursor;
  bool _done = false;
  int _index = 0;

  /// Zero for the newest page.
  int get index => _index;

  List<ChatMessage> get page =>
      _index < _pages.length ? _pages[_index] : const [];

  bool get hasNewer => _index > 0;

  bool get hasOlder => _index + 1 < _pages.length || _ahead.isNotEmpty;

  Future<void> first() async {
    if (_pages.isEmpty) await _readPage();
  }

  Future<void> older() async {
    if (!hasOlder) return;
    if (_index + 1 >= _pages.length) await _readPage();
    _index++;
  }

  void newer() {
    if (hasNewer) _index--;
  }

  Future<void> _readPage() async {
    // One extra message tells whether an older page exists.
    while (!_done && _ahead.length <= size) {
      final limit = size + 1;
      final rows = await _fetch(from: _from, before: _cursor, limit: limit);
      final newestFirst = [...rows]..sort((a, b) => b.key.compareTo(a.key));
      for (final row in newestFirst) {
        final message = row.message;
        if (message == null || message.inThread) continue;
        if (dates != null && !dates!.holds(message.at)) continue;
        _ahead.add(message);
      }
      if (newestFirst.length < limit) {
        _done = true;
      } else {
        _cursor = newestFirst.last.key;
      }
    }
    final count = _ahead.length < size ? _ahead.length : size;
    _pages.add(_ahead.sublist(0, count));
    _ahead.removeRange(0, count);
  }
}
