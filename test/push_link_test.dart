import 'package:alpha_wmt/data/notifications/push_link.dart';
import 'package:alpha_wmt/data/notifications/task_chat_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a chat payload opens that conversation', () {
    expect(pushPayload(kind: 'chat', roomId: 'dm_AT02__AT05'), 'chat:dm_AT02__AT05');
    final notice = parsePushPayload('chat:dm_AT02__AT05');
    expect(notice.target, PushTarget.chat);
    expect(notice.roomId, 'dm_AT02__AT05');
  });

  test('punch, leave, and task alerts open their screens', () {
    expect(parsePushPayload('kind:punch').target, PushTarget.floor);
    expect(parsePushPayload('kind:late_punch').target, PushTarget.floor);
    expect(parsePushPayload('kind:leave').target, PushTarget.leave);
    expect(parsePushPayload('kind:task').target, PushTarget.tasks);
    expect(parsePushPayload('kind:activity').target, PushTarget.activity);
  });

  test('studio payload data still names the chat room', () {
    final fields = pushFields({
      'payload_data': {'kind': 'chat', 'room_id': 'dm_AT02__AT05'},
    });
    expect(fields.kind, 'chat');
    expect(fields.roomId, 'dm_AT02__AT05');
  });

  test('a task chat link stays a task chat', () {
    expect(
      pushPayload(kind: 'mention', link: '${taskChatRef}t1'),
      '${taskChatRef}t1',
    );
    expect(parsePushPayload('${taskChatRef}t1').target, PushTarget.taskChat);
  });
}
