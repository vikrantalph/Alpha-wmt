/// Decides which devices should get a push.
///
/// A chat message is skipped only when that same conversation is open in the
/// Windows or macOS app. Phones do not offer chat, so a phone session never
/// counts as that conversation being open.
/// `notify_messages` turns off chat pushes on the phone. Software still
/// receives chat pushes unless that conversation is open.
class ChatNotice {
  static bool roomOpen({
    required Iterable<Map<dynamic, dynamic>> sessions,
    required String roomId,
  }) {
    final room = roomId.trim();
    if (room.isEmpty) return false;
    return sessions.any(
      (session) =>
          session['platform'] == 'software' &&
          session['open'] == true &&
          session['open_room']?.toString() == room,
    );
  }

  static ({bool phone, bool software}) targets({
    required bool chat,
    required bool notifyEnabled,
    required bool notifyMessages,
    required bool roomOpen,
    required bool phoneOpen,
    required bool softwareOpen,
  }) {
    if (!notifyEnabled) return (phone: false, software: false);
    if (chat && roomOpen) return (phone: false, software: false);
    if (chat) return (phone: notifyMessages, software: true);
    final phone = !softwareOpen || phoneOpen;
    final software = !phoneOpen || softwareOpen;
    return (phone: phone, software: software);
  }
}
