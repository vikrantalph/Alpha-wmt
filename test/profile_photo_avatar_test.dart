import 'package:alpha_wmt/data/firestore/profile_photo.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/features/chat/chat_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(ProfilePhoto.clear);

  test('a saved display picture is kept for that employee', () {
    ProfilePhoto.remember('at05', 'https://example.com/dp.jpg');

    expect(ProfilePhoto.of('AT05'), 'https://example.com/dp.jpg');
    expect(ProfilePhoto.of('AT06'), isEmpty);
  });

  testWidgets('an avatar keeps initials until a display picture is saved', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAlphaTheme(),
        home: const Scaffold(
          body: ChatAvatar(name: 'Vikrant Jain', employeeId: 'AT05'),
        ),
      ),
    );

    expect(find.text('VJ'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('an avatar shows the uploaded display picture', (tester) async {
    ProfilePhoto.remember('AT05', 'https://example.com/dp.jpg');

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAlphaTheme(),
        home: const Scaffold(
          body: ChatAvatar(name: 'Vikrant Jain', employeeId: 'AT05'),
        ),
      ),
    );

    expect(find.byType(Image), findsOneWidget);
  });
}
