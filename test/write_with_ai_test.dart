import 'package:alpha_wmt/ui/features/chat/chat_message.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Enter writes the message in Write with AI', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final draft = TextEditingController();
    addTearDown(draft.dispose);
    var sent = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ChatComposer(
              controller: draft,
              hint: 'Message',
              sending: false,
              onSend: () => sent++,
              onPick: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Write with AI'));
    await tester.pumpAndSettle();

    final input = find.byType(TextField).last;
    final field = tester.widget<TextField>(input).controller!;
    final tried = find.textContaining('AI is not set up');
    await tester.enterText(input, 'say hello');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(field.text, 'say hello\n');
    expect(tried, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(tried, findsOneWidget);
    expect(sent, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
