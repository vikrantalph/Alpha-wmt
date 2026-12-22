import '../../domain/models/chat.dart';

/// Messages kept in creation order with direct lookup by id.
///
/// New ids are placed with a binary search. [watermark] is the highest change
/// time seen, so a reconnect only asks for what changed after it.
class MessageLog {
  final List<ChatMessage> items = [];
  final Map<String, int> _at = {};
  int watermark = 0;
  bool hasOlder = false;

  List<ChatMessage>? _top;
  final Map<String, List<ChatMessage>> _threads = {};

  String? get oldestId => items.isEmpty ? null : items.first.id;

  ChatMessage? byId(String id) {
    final index = _at[id];
    if (index == null || index >= items.length) return null;
    return items[index];
  }

  /// Channel messages without thread replies.
  List<ChatMessage> get top => _top ??= [
    for (final item in items)
      if (!item.inThread) item,
  ];

  List<ChatMessage> thread(String parentId) => _threads[parentId] ??= [
    for (final item in items)
      if (item.threadId == parentId) item,
  ];

  ChatMessage? get latestTop {
    final list = top;
    return list.isEmpty ? null : list.last;
  }

  void upsert(ChatMessage message) {
    final current = _at[message.id];
    if (current != null && items[current].at == message.at) {
      items[current] = message;
    } else {
      if (current != null) _removeAt(current);
      final index = _lowerBound(message);
      items.insert(index, message);
      _reindex(index);
    }
    if (message.rev > watermark) watermark = message.rev;
    _top = null;
    _threads.clear();
  }

  void _removeAt(int index) {
    _at.remove(items[index].id);
    items.removeAt(index);
    _reindex(index);
  }

  void _reindex(int from) {
    for (var i = from; i < items.length; i++) {
      _at[items[i].id] = i;
    }
  }

  int _lowerBound(ChatMessage message) {
    var low = 0;
    var high = items.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      final item = items[mid];
      final before =
          item.at < message.at ||
          (item.at == message.at && item.id.compareTo(message.id) < 0);
      if (before) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}
