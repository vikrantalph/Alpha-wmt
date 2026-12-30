import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'task_chat_link.dart';

/// Where a tapped notification should go.
enum PushTarget { chat, floor, tasks, activity, leave, taskChat }

class PushNotice {
  const PushNotice({
    required this.kind,
    this.roomId = '',
    this.link = '',
    this.title = '',
    this.body = '',
  });

  final String kind;
  final String roomId;
  final String link;
  final String title;
  final String body;

  PushTarget get target => pushTargetFor(kind: kind, roomId: roomId, link: link);
}

/// Chat rooms are stored as `chat:{roomId}`. Other alerts use `kind:{kind}`.
String pushPayload({
  String kind = '',
  String roomId = '',
  String link = '',
}) {
  final task = link.trim().isNotEmpty ? link.trim() : roomId.trim();
  if (TaskChatLink.matches(task)) return task;
  if (task.startsWith('chat:') && task.length > 5) return task;
  final room = roomId.trim();
  final type = kind.trim().toLowerCase();
  if (type == 'chat' && room.isNotEmpty) return 'chat:$room';
  if (room.startsWith('dm_') || room == 'general') return 'chat:$room';
  if (type.isNotEmpty) return 'kind:$type';
  return '';
}

/// Reads kind and room from a push, including a nested studio payload.
({String kind, String roomId}) pushFields(Map<dynamic, dynamic> data) {
  Map<dynamic, dynamic> nested = const {};
  final raw = data['payload_data'] ?? data['data'];
  if (raw is Map) {
    nested = raw;
  } else if (raw is String && raw.trim().startsWith('{')) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) nested = decoded;
    } on Object {
      nested = const {};
    }
  }
  String read(List<String> keys) {
    for (final source in [data, nested]) {
      for (final key in keys) {
        final value = source[key]?.toString().trim() ?? '';
        if (value.isNotEmpty) return value;
      }
    }
    return '';
  }

  return (
    kind: read(const ['kind', 'type']),
    roomId: read(const ['room_id', 'roomId', 'room']),
  );
}

PushNotice parsePushPayload(String? payload) {
  final value = payload?.trim() ?? '';
  if (value.startsWith('chat:') && value.length > 5) {
    return PushNotice(kind: 'chat', roomId: value.substring(5), link: value);
  }
  if (value.startsWith('kind:') && value.length > 5) {
    return PushNotice(kind: value.substring(5), link: value);
  }
  if (TaskChatLink.matches(value)) {
    return PushNotice(kind: 'mention', link: value);
  }
  return PushNotice(kind: value);
}

PushTarget pushTargetFor({
  required String kind,
  String roomId = '',
  String link = '',
}) {
  final task = link.trim().isNotEmpty ? link.trim() : roomId.trim();
  if (TaskChatLink.matches(task)) return PushTarget.taskChat;
  final type = kind.trim().toLowerCase();
  final room = roomId.trim();
  if (type == 'chat' ||
      room.startsWith('dm_') ||
      room.startsWith('chat:') ||
      link.trim().startsWith('chat:')) {
    return PushTarget.chat;
  }
  if (type == 'punch' || type == 'late_punch' || type == 'admin_alert') {
    return type == 'admin_alert' ? PushTarget.activity : PushTarget.floor;
  }
  if (type == 'leave') return PushTarget.leave;
  if (type == 'task') return PushTarget.tasks;
  return PushTarget.activity;
}

/// Holds the screen a tapped notification asked to open.
abstract final class PushLink {
  static final pending = ValueNotifier<PushNotice?>(null);

  static void open(PushNotice notice) {
    pending.value = notice;
  }

  static void onLocalTap(NotificationResponse response) {
    final payload = response.payload;
    if (TaskChatLink.matches(payload)) {
      TaskChatLink.open(payload);
      return;
    }
    final notice = parsePushPayload(payload);
    if (notice.kind.isEmpty && notice.roomId.isEmpty) return;
    open(notice);
  }

  static Future<void> fromRemote({
    String kind = '',
    String roomId = '',
    String title = '',
    String body = '',
  }) async {
    final room = roomId.trim();
    if (TaskChatLink.matches(room)) {
      await TaskChatLink.onPushTap(link: room, title: title, body: body);
      return;
    }
    if (title.trim() == taskChatTitle) {
      await TaskChatLink.onPushTap(title: title, body: body);
      if (TaskChatLink.supported) return;
    }
    open(
      PushNotice(
        kind: kind,
        roomId: room,
        title: title,
        body: body,
      ),
    );
  }
}
