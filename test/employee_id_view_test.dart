import 'package:alpha_wmt/app_const.dart';
import 'package:alpha_wmt/ui/features/splash/employee_id_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late List<String> signedIn;

  setUp(() {
    signedIn = [];
    AppConst.adminIds = const ['ADM1'];
    AppConst.adminPassword = 'test-pass';
  });

  tearDown(() {
    AppConst.adminIds = const [];
    AppConst.adminPassword = '';
  });

  Future<void> open(WidgetTester tester, String id) async {
    await tester.pumpWidget(
      MaterialApp(
        home: EmployeeIdView(
          onSubmit: (code) async {
            signedIn.add(code);
            return null;
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), id);
    await next(tester);
  }

  testWidgets('members sign in without a password', (tester) async {
    await open(tester, 'EMP1');
    expect(signedIn, ['EMP1']);
    expect(find.text('ADMIN PASSWORD'), findsNothing);
  });

  testWidgets('admins enter the password on the same screen', (tester) async {
    await open(tester, 'ADM1');
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('ADMIN PASSWORD'), findsOneWidget);
    await next(tester);
    expect(signedIn, isEmpty);

    await tester.enterText(find.byType(TextField).last, 'nope');
    await next(tester);
    expect(find.text('Wrong password.'), findsOneWidget);
    expect(signedIn, isEmpty);

    await tester.enterText(find.byType(TextField).last, 'test-pass');
    await next(tester);
    expect(signedIn, ['ADM1']);
  });

  testWidgets('changing the ID hides the password', (tester) async {
    await open(tester, 'ADM1');
    await tester.enterText(find.byType(TextField).first, 'EMP1');
    await tester.pump();
    expect(find.text('ADMIN PASSWORD'), findsNothing);
    await next(tester);
    expect(signedIn, ['EMP1']);
  });
}

Future<void> next(WidgetTester tester) async {
  await tester.pump();
  await tester.ensureVisible(find.text('CONTINUE'));
  await tester.tap(find.text('CONTINUE'));
  await tester.pumpAndSettle();
}
