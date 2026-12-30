/// Decides which devices should get a push.
///
/// A chat message is skipped when that same conversation is open on the
/// phone or in the Windows or macOS app.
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
