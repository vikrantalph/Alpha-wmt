/// Tracks whether the running software is already showing local alerts.
class StudioAlerts {
  static bool chatReady = false;
  static bool adminWatching = false;
  static bool taskWatching = false;
  static bool activityWatching = false;
  static bool latePunchWatching = false;

  /// True when a running desktop listener already posts this kind of alert.
  static bool covers(String kind) {
    final value = kind.trim().toLowerCase();
    if (value == 'chat') return chatReady;
    if (value == 'admin_alert' || value == 'punch') return adminWatching;
    if (value == 'late_punch') return latePunchWatching;
    if (value == 'task') return taskWatching || activityWatching;
    if (value == 'activity' ||
        value == 'leave' ||
        value == 'mention' ||
        value == 'comment') {
      return activityWatching;
    }
    return false;
  }
}
