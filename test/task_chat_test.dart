import 'dart:async';

import 'package:alpha_wmt/data/firestore/project_directory.dart';
import 'package:alpha_wmt/data/firestore/project_task_directory.dart';
import 'package:alpha_wmt/data/firestore/task_chat_directory.dart';
import 'package:alpha_wmt/data/firestore/task_manager_directory.dart';
import 'package:alpha_wmt/data/notifications/task_chat_link.dart';
import 'package:alpha_wmt/ui/features/admin/task_chat_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const me = ProjectTeamMember(id: 'A1', name: 'Asha Rao');
const ravi = ProjectTeamMember(id: 'B2', name: 'Ravi Shah');
const neha = ProjectTeamMember(id: 'C3', name: 'Neha Jain');

const project = ProjectRecord(
  id: 'p1',
  name: 'Launch',
  companyId: '',
  company: '',
  client: '',
  type: '',
  description: '',
  files: [],
);

final task = ProjectTask(
  id: 't1',
  projectId: 'p1',
  project: 'Launch',
  heading: 'Website',
  startDate: DateTime(2026, 12, 1),
  endDate: DateTime(2026, 12, 31),
  description: '',
  active: true,
  teams: const [],
  members: const [me, ravi, neha],
);

class _Store extends TaskChatStore {
  final sent = <TaskChatMessage>[];
  final _changes = StreamController<List<TaskChatMessage>>.broadcast();

  DateTime? seen;

  @override
  Stream<DateTime?> watchSeen(ProjectTask task, String employeeId) =>
      Stream.value(seen);

  @override
  Future<void> markSeen(
    ProjectTask task,
    String employeeId,
    DateTime at,
  ) async => seen = at;

  @override
  Stream<List<TaskChatMessage>> watch(ProjectTask task) async* {
    yield [...sent];
    yield* _changes.stream;
  }

  @override
  Future<void> send(ProjectTask task, TaskChatMessage message) async {
    sent.add(message);
    _changes.add([...sent]);
  }
}

void main() {
  late _Store store;
  late List<TaskChatMessage> notified;

  Future<void> pump(WidgetTester tester) async {
    store = _Store();
    notified = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskChatPanel(
            project: project,
            task: task,
            author: me,
            store: store,
            notify: (_, message) => notified.add(message),
            loadBoard: (_) async => (
              items: [
                TaskManagerItem(
                  id: 'i1',
                  projectTaskId: 't1',
                  projectTask: 'Website',
                  project: 'Launch',
                  title: 'Homepage',
                  description: '',
                  stage: TaskManagerStage.tech,
                  notes: [
                    TaskManagerNote(
                      id: 'n1',
                      text: 'Old note',
                      authorId: 'B2',
                      authorName: 'Ravi Shah',
                      createdAt: DateTime(2026, 12, 2),
                    ),
                  ],
                ),
              ],
              columns: const <TaskManagerColumnTags>[],
              teamPeople: const <ProjectTeamMember>[],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('mentioning someone notifies only that person', (tester) async {
    await pump(tester);
    expect(find.text('Website'), findsOneWidget);
    expect(find.text('Chats'), findsOneWidget);
    expect(find.text('Note on Homepage'), findsOneWidget);
    expect(find.text('Ravi Shah'), findsOneWidget);
    expect(find.byTooltip('Send'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Hi @');
    await tester.pump();
    expect(find.text('Neha Jain'), findsOneWidget);
    expect(find.text('Asha Rao'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Hi @ra');
    await tester.pump();
    expect(find.text('Neha Jain'), findsNothing);
    await tester.tap(find.text('Ravi Shah').last);
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'Hi @Ravi Shah ');

    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(store.sent.single.note.text, 'Hi @Ravi Shah');
    expect(notified.single.mentions.map((person) => person.id), ['B2']);
  });

  testWidgets('Enter picks a mention and then sends on desktop', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), '@ne');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(store.sent, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(notified.single.mentions.single.id, 'C3');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a plain message notifies nobody', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'Hello all');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(store.sent, hasLength(1));
    expect(notified, isEmpty);
  });

  testWidgets('new messages count live on the Chats button', (tester) async {
    final store = _Store();
    final closed = Completer<void>();
    var minute = 0;
    Future<void> say(ProjectTeamMember from) async {
      minute++;
      await store.send(
        task,
        TaskChatMessage(
          note: TaskManagerNote(
            id: '$minute',
            text: 'Hello',
            authorId: from.id,
            authorName: from.name,
            createdAt: DateTime(2026, 12, 29, 10, minute),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: TaskChatButton(
            task: task,
            employeeId: me.id,
            store: store,
            onOpen: () => closed.future,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await say(me);
    expect(find.text('1'), findsNothing);
    await say(ravi);
    expect(find.text('1'), findsOneWidget);
    await say(neha);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.text('Chats'));
    await say(ravi);
    closed.complete();
    await tester.pumpAndSettle();
    expect(find.text('3'), findsNothing);
    expect(store.seen, DateTime(2026, 12, 29, 10, 4));

    await say(neha);
    expect(find.text('1'), findsOneWidget);
  });

  test('mentions match whole names', () {
    const ann = ProjectTeamMember(id: '1', name: 'Ann');
    const anna = ProjectTeamMember(id: '2', name: 'Anna');
    expect(mentionedPeople('@Anna and @anna', [ann, anna]), [anna]);
    expect(mentionedPeople('mail@ann.com @Annie', [ann, anna]), isEmpty);
  });

  test('only the desktop software follows a link', () async {
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TaskChatLink.stop();
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TaskChatLink.open(taskChatLinkFor(task));
    expect(TaskChatLink.pending.value, isNull);

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await TaskChatLink.onPushTap(title: taskChatTitle, body: 'text');
    await TaskChatLink.start((body) async => taskChatLinkFor(task));
    expect(TaskChatLink.pending.value, 'taskchat:t1');
  });
}
