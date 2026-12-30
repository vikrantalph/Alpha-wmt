import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/core/session_scope.dart';
import 'package:alpha_wmt/ui/features/admin/admin_tasks_view.dart';
import 'package:alpha_wmt/ui/features/tasks/project_daily_tasks.dart';
import 'package:alpha_wmt/ui/session/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('search matches a person or a project', () {
    expect(
      projectDailyMatchesSearch(
        query: 'asha',
        personName: 'Asha Rao',
        personId: 'CS1',
        projectName: 'Launch',
      ),
      isTrue,
    );
    expect(
      projectDailyMatchesSearch(
        query: 'launch',
        personName: 'Asha Rao',
        personId: 'CS1',
        projectName: 'Launch Site',
      ),
      isTrue,
    );
    expect(
      projectDailyMatchesSearch(
        query: 'cs1',
        personName: 'Asha Rao',
        personId: 'CS1',
        projectName: 'Launch',
      ),
      isTrue,
    );
    expect(
      projectDailyMatchesSearch(
        query: 'billing',
        personName: 'Asha Rao',
        personId: 'CS1',
        projectName: 'Launch',
      ),
      isFalse,
    );
    expect(
      projectDailyMatchesSearch(
        query: '  ',
        personName: 'Asha Rao',
        personId: 'CS1',
        projectName: 'Launch',
      ),
      isTrue,
    );
  });

  testWidgets('admin tasks shows a person and project search bar', (
    tester,
  ) async {
    final session = SessionController();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: MaterialApp(
          theme: buildAlphaTheme(),
          home: const Scaffold(body: AdminTasksView()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Search by person or project'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Asha');
    await tester.pump();
    expect(find.byTooltip('Clear search'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('Search by person or project'), findsOneWidget);
    expect(find.byTooltip('Clear search'), findsNothing);
  });
}
