import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

final chatLinkPattern = RegExp(
  r'''((?:https?:\/\/|www\.)[^\s<>"']+)''',
  caseSensitive: false,
);

final _trailingPunctuation = RegExp(r'[.,;:!?)\]]+$');

/// Web addresses in [text], with sentence punctuation removed.
List<String> chatLinksIn(String text) {
  final links = <String>[];
  final seen = <String>{};
  for (final match in chatLinkPattern.allMatches(text)) {
    var link = match.group(0)!;
    final trailing = _trailingPunctuation.firstMatch(link);
    if (trailing != null) link = link.substring(0, trailing.start);
    if (link.isEmpty) continue;
    final address = normalizeChatLink(link);
    if (address == null || !seen.add(address)) continue;
    links.add(address);
  }
  return links;
}

/// Turns a typed address into an http or https URL.
String? normalizeChatLink(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final address = text.toLowerCase().startsWith('www.')
      ? 'https://$text'
      : text;
  final uri = Uri.tryParse(address);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  return uri.toString();
}

/// Title, site, and image shown under a chat link.
class ChatLinkPreview {
  const ChatLinkPreview({
    required this.url,
    required this.host,
    this.title = '',
    this.description = '',
    this.imageUrl = '',
    this.siteName = '',
  });

  final String url;
  final String host;
  final String title;
  final String description;
  final String imageUrl;
  final String siteName;

  String get heading => title.trim().isEmpty ? host : title.trim();

  String get site => siteName.trim().isEmpty ? host : siteName.trim();
}

/// Reads Open Graph tags, or YouTube oEmbed, for links in chat.
class ChatLinkPreviewDirectory {
  ChatLinkPreviewDirectory({http.Client? client})
    : _client = client ?? http.Client();

  static ChatLinkPreviewDirectory instance = ChatLinkPreviewDirectory();

  final http.Client _client;
  final Map<String, Future<ChatLinkPreview>> _pending = {};

  static const _limit = 400 * 1024;
  static const _timeout = Duration(seconds: 8);

  Future<ChatLinkPreview> load(String raw) {
    final url = normalizeChatLink(raw);
    if (url == null) {
      return Future.value(ChatLinkPreview(url: raw, host: raw));
    }
    return _pending[url] ??= _load(url);
  }

  Future<ChatLinkPreview> _load(String url) async {
    final uri = Uri.parse(url);
    final fallback = ChatLinkPreview(url: url, host: uri.host);
    try {
      if (_youtube(uri)) {
        final preview = await _youtubePreview(fallback);
        if (preview != null) return preview;
      }
      return await _pagePreview(uri, fallback);
    } on Object catch (error) {
      debugPrint('Link preview was not read: $error');
      return fallback;
    }
  }

  Future<ChatLinkPreview> _pagePreview(
    Uri uri,
    ChatLinkPreview fallback,
  ) async {
    final response = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'text/html,application/xhtml+xml',
            'User-Agent': 'Mozilla/5.0 (compatible; AlphaAgency/1.0; +https://thealphagency.com)',
          },
        )
        .timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return fallback;
    }
    final type = response.headers['content-type'] ?? '';
    if (type.startsWith('image/')) {
      return ChatLinkPreview(
        url: fallback.url,
        host: fallback.host,
        title: fallback.host,
        imageUrl: fallback.url,
      );
    }
    if (type.isNotEmpty &&
        !type.contains('html') &&
        !type.contains('xml') &&
        !type.contains('text/plain')) {
      return fallback;
    }
    final html = _clip(response.bodyBytes);
    return parseChatLinkHtml(html, fallback);
  }

  Future<ChatLinkPreview?> _youtubePreview(ChatLinkPreview fallback) async {
    final oembed = Uri.https('www.youtube.com', '/oembed', {
      'url': fallback.url,
      'format': 'json',
    });
    final response = await _client.get(oembed).timeout(_timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    final data = jsonDecode(response.body);
    if (data is! Map) return null;
    return ChatLinkPreview(
      url: fallback.url,
      host: fallback.host,
      title: '${data['title'] ?? ''}'.trim(),
      description: '${data['author_name'] ?? ''}'.trim(),
      imageUrl: '${data['thumbnail_url'] ?? ''}'.trim(),
      siteName: 'YouTube',
    );
  }

  String _clip(List<int> bytes) {
    final slice = bytes.length > _limit ? bytes.sublist(0, _limit) : bytes;
    return utf8.decode(slice, allowMalformed: true);
  }
}

bool _youtube(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'youtu.be' ||
      host == 'youtube.com' ||
      host.endsWith('.youtube.com') ||
      host == 'youtube-nocookie.com' ||
      host.endsWith('.youtube-nocookie.com');
}

/// Reads title, description, and image from a page's HTML.
ChatLinkPreview parseChatLinkHtml(String html, ChatLinkPreview fallback) {
  final title = _decode(
    _meta(html, const ['og:title', 'twitter:title']) ?? _titleTag(html) ?? '',
  );
  final description = _decode(
    _meta(html, const [
          'og:description',
          'twitter:description',
          'description',
        ]) ??
        '',
  );
  final image = _absolute(
    fallback.url,
    _decode(_meta(html, const ['og:image', 'twitter:image']) ?? ''),
  );
  final site = _decode(_meta(html, const ['og:site_name']) ?? '');
  return ChatLinkPreview(
    url: fallback.url,
    host: fallback.host,
    title: title,
    description: description,
    imageUrl: image,
    siteName: site,
  );
}

String? _meta(String html, List<String> keys) {
  for (final key in keys) {
    final escaped = RegExp.escape(key);
    final patterns = [
      RegExp(
        '<meta[^>]+(?:property|name)=["\']$escaped["\'][^>]+content=["\']([^"\']*)["\']',
        caseSensitive: false,
      ),
      RegExp(
        '<meta[^>]+content=["\']([^"\']*)["\'][^>]+(?:property|name)=["\']$escaped["\']',
        caseSensitive: false,
      ),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(html);
      final value = match?.group(1)?.trim() ?? '';
      if (value.isNotEmpty) return value;
    }
  }
  return null;
}

String? _titleTag(String html) {
  final match = RegExp(
    r'<title[^>]*>([^<]*)</title>',
    caseSensitive: false,
  ).firstMatch(html);
  final value = match?.group(1)?.trim() ?? '';
  return value.isEmpty ? null : value;
}

String _absolute(String page, String image) {
  if (image.isEmpty) return '';
  final uri = Uri.tryParse(image);
  if (uri == null) return '';
  if (uri.hasScheme) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return '';
    return uri.toString();
  }
  return Uri.parse(page).resolve(image).toString();
}

String _decode(String value) {
  return value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
        final code = int.tryParse(match.group(1)!);
        if (code == null) return match.group(0)!;
        return String.fromCharCode(code);
      })
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
