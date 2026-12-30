import 'package:alpha_wmt/app_const.dart';
import 'package:alpha_wmt/ui/core/alpha_theme.dart';
import 'package:alpha_wmt/ui/features/splash/force_update_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('desktop update view stays in a centered panel', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    AppConst.softwareVersion = '1.0.1';
    addTearDown(() => AppConst.softwareVersion = '');

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(theme: buildAlphaTheme(), home: const ForceUpdateView()),
    );

    expect(find.text('Update'), findsOneWidget);
    expect(find.text('DOWNLOAD'), findsOneWidget);
    expect(find.text('This software'), findsOneWidget);
    expect(find.text(AppConst.installedSoftwareVersion), findsOneWidget);
    expect(find.text('Required'), findsOneWidget);
    expect(find.text('1.0.1'), findsOneWidget);

    final button = tester.getSize(find.text('DOWNLOAD'));
    expect(button.width, lessThanOrEqualTo(420));
    expect(button.width, lessThan(1400));

    final panel = tester.getRect(find.text('Update'));
    expect(panel.left, greaterThan(400));
    expect(panel.right, lessThan(1000));
  });
}
