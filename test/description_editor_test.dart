import 'package:alpha_wmt/ui/features/admin/description_editor.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('keeps links, bold text, and lists when a description is reopened', () {
    const source =
        'See **details** at [Alpha](https://example.com) and https://google.com\n\n- one\n- two';
    final controller = descriptionController(source);
    final saved = descriptionMarkdown(controller);
    final reopened = descriptionMarkdown(descriptionController(saved));

    expect(saved, contains('[Alpha](https://example.com)'));
    expect(saved, contains('**details**'));
    expect(saved, contains('- one'));
    expect(reopened, saved);

    final links = controller.document
        .toDelta()
        .toList()
        .where((op) => op.attributes?.containsKey('link') ?? false)
        .map((op) => op.attributes!['link'])
        .toList();
    expect(links, contains('https://example.com'));
  });

  testWidgets('shows the rich text toolbar and formatted description', (
    tester,
  ) async {
    final controller = descriptionController(
      'Visit [Alpha](https://example.com)',
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: Scaffold(body: DescriptionEditor(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(QuillSimpleToolbar), findsOneWidget);
    expect(find.byType(QuillEditor), findsOneWidget);
    expect(find.textContaining('Alpha', findRichText: true), findsWidgets);
    expect(find.textContaining('](https://', findRichText: true), findsNothing);
    controller.dispose();
  });
}
