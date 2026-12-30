import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('display titles split numbers out of Sinoreta', () {
    final runs = AlphaType.displayRuns('MPI 1234');
    expect(runs.map((run) => run.text).toList(), ['MPI ', '1234']);
    expect(runs.map((run) => run.digits).toList(), [false, true]);
  });

  testWidgets('a numbered project title draws digits in Manrope', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: AlphaDisplayText('MPI 1234', size: 30)),
    );
    final text = tester.widget<Text>(find.byType(Text));
    final root = text.textSpan! as TextSpan;
    final spans = root.children!.cast<TextSpan>();
    expect(root.style!.fontFamily, 'Sinoreta');
    expect(spans[0].text, 'MPI ');
    expect(spans[0].style, isNull);
    expect(spans[1].text, '1234');
    expect(spans[1].style!.fontFamily, 'Manrope');
  });
}
