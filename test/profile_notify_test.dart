import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/core/session_scope.dart';
import 'package:alpha_wmt/ui/features/profile/profile_view.dart';
import 'package:alpha_wmt/ui/session/session_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpProfile(WidgetTester tester) async {
    final session = SessionController();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: MaterialApp(
          theme: buildAlphaTheme(),
          home: Scaffold(body: ProfileView(onSignOut: () {})),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('phone profile shows notification and message toggles', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await pumpProfile(tester);

    expect(find.text('NOTIFICATIONS'), findsOneWidget);
    expect(find.text('Notification'), findsOneWidget);
    expect(find.text('Message'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(2));
  });

  testWidgets('profile offers an upload image option for the display picture', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await pumpProfile(tester);

    expect(find.text('Upload image'), findsOneWidget);
    expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
  });

  testWidgets('desktop profile hides the notification toggles', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await pumpProfile(tester);

    expect(find.text('NOTIFICATIONS'), findsNothing);
    expect(find.text('Notification'), findsNothing);
    expect(find.byType(Switch), findsNothing);
  });
}
