import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/core/session_scope.dart';
import 'package:alpha_wmt/ui/features/home/punch_dial.dart';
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

  Future<void> pumpDial(WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final session = SessionController();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: MaterialApp(
          theme: buildAlphaTheme(),
          home: const Scaffold(body: Center(child: PunchDial())),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'a second punch in tap does not start another punch',
    (tester) async {
      await pumpDial(tester);

      expect(find.text('PUNCH IN'), findsOneWidget);
      await tester.tap(find.text('PUNCH IN'));
      await tester.pump();

      expect(find.text('MOCK LOCATION'), findsOneWidget);
      expect(find.text('Sign in again.'), findsOneWidget);

      await tester.tap(find.text('PUNCH IN'), warnIfMissed: false);
      await tester.pump();
      expect(find.text('MOCK LOCATION'), findsOneWidget);
    },
  );
}
