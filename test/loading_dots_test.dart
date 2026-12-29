import 'package:alpha_wmt/ui/core/widgets/loading_dots.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('three dots move one after another', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: TypingBubble(label: 'Thinking')),
      ),
    );
    final dots = find.descendant(
      of: find.byType(LoadingDots),
      matching: find.byType(Transform),
    );
    List<double> lifts() => [
      for (final dot in tester.widgetList<Transform>(dots))
        dot.transform.getTranslation().y,
    ];
    expect(lifts(), hasLength(3));
    await tester.pump(const Duration(milliseconds: 300));
    final now = lifts();
    expect(now[0], lessThan(now[1]));
    expect(now[1], lessThan(now[2]));
    expect(find.bySemanticsLabel('Thinking'), findsOneWidget);
  });
}
