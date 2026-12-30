import 'package:alpha_wmt/data/notifications/local_alert.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('opening the app does not announce a Firebase catch-up alert', () {
    expect(announceLiveAlert(caughtUp: false), isFalse);
  });

  test('an alert that arrives after catch-up is announced locally', () {
    expect(announceLiveAlert(caughtUp: true), isTrue);
  });
}
