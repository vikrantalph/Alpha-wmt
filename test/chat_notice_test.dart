import 'package:alpha_wmt/data/notifications/chat_notice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, Object?> session({
    required String platform,
    required bool open,
    String room = '',
  }) {
    return {
      'platform': platform,
      'open': open,
      'open_room': room,
      'chat_visible': room.isNotEmpty,
    };
  }

  test('same chat open on software skips phone and software', () {
    final sessions = [session(platform: 'software', open: true, room: 'dm_me')];
    expect(ChatNotice.roomOpen(sessions: sessions, roomId: 'dm_me'), isTrue);
    final send = ChatNotice.targets(
      chat: true,
      notifyEnabled: true,
      notifyMessages: true,
      roomOpen: true,
      phoneOpen: true,
      softwareOpen: true,
    );
    expect(send.phone, isFalse);
    expect(send.software, isFalse);
  });

  test('same chat open on the phone skips phone and software', () {
    final sessions = [session(platform: 'phone', open: true, room: 'dm_me')];
    expect(ChatNotice.roomOpen(sessions: sessions, roomId: 'dm_me'), isTrue);
    final send = ChatNotice.targets(
      chat: true,
      notifyEnabled: true,
      notifyMessages: true,
      roomOpen: true,
      phoneOpen: true,
      softwareOpen: false,
    );
    expect(send.phone, isFalse);
    expect(send.software, isFalse);
  });

  test('phone chat list does not count as that conversation being open', () {
    final sessions = [session(platform: 'phone', open: true)];
    expect(ChatNotice.roomOpen(sessions: sessions, roomId: 'dm_me'), isFalse);
  });

  test('another chat open still notifies', () {
    final sessions = [
      session(platform: 'software', open: true, room: 'dm_other'),
    ];
    expect(ChatNotice.roomOpen(sessions: sessions, roomId: 'dm_me'), isFalse);
    final send = ChatNotice.targets(
      chat: true,
      notifyEnabled: true,
      notifyMessages: true,
      roomOpen: false,
      phoneOpen: false,
      softwareOpen: true,
    );
    expect(send.phone, isTrue);
    expect(send.software, isTrue);
  });

  test('notify_messages off blocks the phone only', () {
    final send = ChatNotice.targets(
      chat: true,
      notifyEnabled: true,
      notifyMessages: false,
      roomOpen: false,
      phoneOpen: false,
      softwareOpen: true,
    );
    expect(send.phone, isFalse);
    expect(send.software, isTrue);
  });

  test('notify_messages off still notifies software on another chat', () {
    final send = ChatNotice.targets(
      chat: true,
      notifyEnabled: true,
      notifyMessages: false,
      roomOpen: false,
      phoneOpen: false,
      softwareOpen: true,
    );
    expect(send.software, isTrue);
  });
}
