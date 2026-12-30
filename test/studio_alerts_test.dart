import 'package:alpha_wmt/data/notifications/studio_alerts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    StudioAlerts.chatReady = false;
    StudioAlerts.adminWatching = false;
    StudioAlerts.taskWatching = false;
    StudioAlerts.activityWatching = false;
    StudioAlerts.latePunchWatching = false;
  });

  test('a running chat listener covers chat pushes', () {
    StudioAlerts.chatReady = true;
    expect(StudioAlerts.covers('chat'), isTrue);
    expect(StudioAlerts.covers('task'), isFalse);
  });

  test('a running task listener covers task pushes', () {
    StudioAlerts.taskWatching = true;
    expect(StudioAlerts.covers('task'), isTrue);
    expect(StudioAlerts.covers('chat'), isFalse);
  });

  test('a running activity listener covers activity pushes', () {
    StudioAlerts.activityWatching = true;
    expect(StudioAlerts.covers('activity'), isTrue);
    expect(StudioAlerts.covers('mention'), isTrue);
    expect(StudioAlerts.covers('leave'), isTrue);
    expect(StudioAlerts.covers('comment'), isTrue);
    expect(StudioAlerts.covers('task'), isTrue);
  });

  test('admin watching covers punch and admin alerts', () {
    StudioAlerts.adminWatching = true;
    expect(StudioAlerts.covers('punch'), isTrue);
    expect(StudioAlerts.covers('admin_alert'), isTrue);
    expect(StudioAlerts.covers('chat'), isFalse);
  });

  test('late punch watching covers late punch alerts', () {
    StudioAlerts.latePunchWatching = true;
    expect(StudioAlerts.covers('late_punch'), isTrue);
    expect(StudioAlerts.covers('punch'), isFalse);
  });
}
