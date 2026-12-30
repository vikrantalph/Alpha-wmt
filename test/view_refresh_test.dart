import 'package:alpha_wmt/ui/core/view_refresh.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(ViewRefresh.reset);

  test('refresh reloads the app and every mounted screen', () async {
    final seen = <String>[];
    ViewRefresh.bindApp(() async => seen.add('app'));
    ViewRefresh.bind('tasks', () async => seen.add('tasks'));
    ViewRefresh.bind('chat', () async => seen.add('chat'));
    await ViewRefresh.run();
    expect(seen, ['app', 'tasks', 'chat']);
  });

  testWidgets('command R refreshes on a Mac', (tester) async {
    var refreshed = 0;
    ViewRefresh.bindApp(() async => refreshed += 1);
    await tester.pumpWidget(const RefreshShortcuts(child: SizedBox()));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(refreshed, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('control R refreshes on Windows', (tester) async {
    var refreshed = 0;
    ViewRefresh.bindApp(() async => refreshed += 1);
    await tester.pumpWidget(const RefreshShortcuts(child: SizedBox()));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(refreshed, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('R alone does not refresh', (tester) async {
    var refreshed = 0;
    ViewRefresh.bindApp(() async => refreshed += 1);
    await tester.pumpWidget(const RefreshShortcuts(child: SizedBox()));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(refreshed, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
