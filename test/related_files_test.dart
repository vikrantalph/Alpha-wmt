import 'package:alpha_wmt/data/firestore/project_directory.dart';
import 'package:alpha_wmt/ui/features/admin/related_files_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('related files can be added and show who added them', (
    tester,
  ) async {
    const file = ProjectFile(
      name: 'logo.png',
      url: 'https://example.com/logo.png',
      label: 'Logo',
      addedById: 'B2',
      addedByName: 'Ravi Shah',
    );
    final project = ProjectRecord.fromMap({
      'id': 'p1',
      'name': 'Launch',
      'files': [file.toMap()],
    });
    expect(project.files.single.addedById, 'B2');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RelatedFilesPanel(project: project, onChanged: (_) {}),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Add more related files'), findsOneWidget);
    expect(find.text('Added by Ravi Shah'), findsOneWidget);
  });
}
