import 'package:alpha_wmt/data/firestore/project_directory.dart';
import 'package:alpha_wmt/data/firestore/project_task_directory.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/core/session_scope.dart';
import 'package:alpha_wmt/ui/features/admin/admin_punches_view.dart';
import 'package:alpha_wmt/ui/features/admin/project_task_manager.dart';
import 'package:alpha_wmt/ui/session/session_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _project = ProjectRecord(
  id: 'p1',
  name: 'Launch',
  companyId: '',
  company: '',
  client: '',
  type: '',
  description: '',
  files: [],
);

final _task = ProjectTask(
  id: 't1',
  projectId: 'p1',
  project: 'Launch',
  heading: 'Website',
  startDate: DateTime(2026, 12, 1),
  endDate: DateTime(2026, 12, 31),
  description: '',
  active: true,
  teams: const [],
  members: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('phone punch details use the full screen', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(punchHoldPanelSize(const Size(390, 844)), const Size(390, 844));
    debugDefaultTargetPlatformOverride = null;
  });

  test('software punch details stay half the screen', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(punchHoldPanelSize(const Size(1200, 800)), const Size(600, 800));
    debugDefaultTargetPlatformOverride = null;
  });

  test('phone punch details open on tap', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(punchHoldOnTap(), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  test('software punch details stay on long press', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(punchHoldOnTap(), isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('phone task manager stays below the status bar', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final session = SessionController();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      SessionScope(
        controller: session,
        child: MaterialApp(
          theme: buildAlphaTheme(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => openProjectTaskManager(
                context,
                project: _project,
                task: _task,
                canManage: true,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    tester.view.padding = const FakeViewPadding(top: 47);
    tester.view.viewPadding = const FakeViewPadding(top: 47);
    await tester.pump();
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Task manager'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Task manager')).dy,
      greaterThanOrEqualTo(47),
    );
    expect(find.text('Website'), findsOneWidget);
    expect(find.text('Task board'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
