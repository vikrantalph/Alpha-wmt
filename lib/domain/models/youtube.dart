import 'dart:convert';

/// YouTube video ids are 11 URL-safe characters.
final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

String _text(Object? value) => value?.toString() ?? '';
int _int(Object? value) => value is num ? value.toInt() : 0;

/// Reads a YouTube video id from a link, or from a bare id.
String? youtubeId(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  if (_videoId.hasMatch(text)) return text;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || uri.host.isEmpty) return null;
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  if (host == 'youtu.be') {
    final id = uri.pathSegments.isEmpty ? '' : uri.pathSegments.first;
    return _videoId.hasMatch(id) ? id : null;
  }
  if (host != 'youtube.com' &&
      host != 'm.youtube.com' &&
      host != 'music.youtube.com' &&
      host != 'youtube-nocookie.com') {
    return null;
  }
  final query = uri.queryParameters['v'] ?? '';
  if (_videoId.hasMatch(query)) return query;
  final parts = uri.pathSegments;
  if (parts.length >= 2 &&
      const {'embed', 'shorts', 'live', 'v', 'e'}.contains(parts.first) &&
      _videoId.hasMatch(parts[1])) {
    return parts[1];
  }
  return null;
}

String youtubeWatchUrl(String id) => 'https://www.youtube.com/watch?v=$id';

String youtubeThumbUrl(String id) => 'https://i.ytimg.com/vi/$id/hqdefault.jpg';

class YoutubeVideo {
  const YoutubeVideo({
    required this.id,
    required this.videoId,
    required this.title,
    this.channel = '',
    this.url = '',
    this.thumb = '',
    this.adderId = '',
    this.adderName = '',
    this.addedAt = 0,
  });

  final String id;
  final String videoId;
  final String title;
  final String channel;
  final String url;
  final String thumb;
  final String adderId;
  final String adderName;
  final int addedAt;

  bool matches(String query) {
    final text = '$title $channel $adderName $url'.toLowerCase();
    return query.toLowerCase().split(RegExp(r'\s+')).every(text.contains);
  }

  Map<String, Object?> toMap() => {
    'video_id': videoId,
    'title': title,
    'channel': channel,
    'url': url,
    'thumb': thumb,
    'adder_id': adderId,
    'adder_name': adderName,
    'added_at': addedAt,
  };

  static YoutubeVideo? fromMap(String id, Object? raw) {
    if (raw is! Map) return null;
    final videoId = _text(raw['video_id']);
    if (!_videoId.hasMatch(videoId)) return null;
    final url = _text(raw['url']);
    final thumb = _text(raw['thumb']);
    return YoutubeVideo(
      id: id,
      videoId: videoId,
      title: _text(raw['title']),
      channel: _text(raw['channel']),
      url: url.isEmpty ? youtubeWatchUrl(videoId) : url,
      thumb: thumb.isEmpty ? youtubeThumbUrl(videoId) : thumb,
      adderId: _text(raw['adder_id']),
      adderName: _text(raw['adder_name']),
      addedAt: _int(raw['added_at']),
    );
  }
}

/// A message from the YouTube player page.
class YoutubeEvent {
  const YoutubeEvent({
    required this.type,
    this.state = -1,
    this.time = 0,
    this.duration = 0,
    this.code = 0,
  });

  final String type;
  final int state;
  final double time;
  final double duration;
  final int code;

  bool get ready => type == 'ready';
  bool get ended => type == 'state' && state == 0;
  bool get playing => type == 'state' && state == 1;
  bool get paused => type == 'state' && state == 2;

  static YoutubeEvent? parse(Object? raw) {
    Object? value = raw;
    if (raw is String) {
      try {
        value = jsonDecode(raw);
      } on Object {
        return null;
      }
    }
    if (value is! Map) return null;
    final type = _text(value['type']);
    if (type.isEmpty) return null;
    return YoutubeEvent(
      type: type,
      state: _int(value['state']),
      time: value['time'] is num ? (value['time'] as num).toDouble() : 0,
      duration: value['duration'] is num
          ? (value['duration'] as num).toDouble()
          : 0,
      code: _int(value['code']),
    );
  }
}
