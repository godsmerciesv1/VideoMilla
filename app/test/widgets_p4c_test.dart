import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/logic/animation_planner.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/motion_plan.dart';
import 'package:videomilla/core/providers/auth_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/report_provider.dart';
import 'package:videomilla/widgets/animate_warning_card.dart';
import 'package:videomilla/widgets/auth_sheet.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/reference_warning.dart';
import 'package:videomilla/widgets/report_sheet.dart';
import 'package:videomilla/widgets/style_picker_tile.dart';

import 'support/p3b_fakes.dart';
import 'support/provider_support.dart';
import 'support/widget_harness.dart';

MotionPlan _plan(int n, int k) => MotionPlan(
      n: n,
      recommended: recommended(n),
      heavierMax: heavierMax(n),
      selectedShotIds: <String>[for (var i = 0; i < k; i++) 's$i'],
      zone: zoneFor(n, k),
      credits: 10 * k,
      animatedSeconds: 5 * k,
    );

Widget _opener(Future<void> Function(BuildContext) open) => Builder(
      builder: (context) => Center(child: PrimaryButton(label: 'open', onPressed: () => open(context))),
    );

void main() {
  group('animation warning card', () {
    Future<void> show(WidgetTester tester, MotionPlan plan, {bool confirmed = false, bool all = false, VoidCallback? onConfirm}) => pumpApp(
          tester,
          SingleChildScrollView(
            child: AnimateWarningCard(plan: plan, confirmedHigh: confirmed, allChecked: all, onConfirm: onConfirm ?? () {}, onAllChanged: (_) {}),
          ),
        );

    testWidgets('green says the video will look complete and asks nothing', (tester) async {
      await show(tester, _plan(9, 3));
      expect(find.text('The video will look complete'), findsOneWidget);
      expect(find.byType(PrimaryButton), findsNothing);
    });

    testWidgets('amber lists what heavier use means, without a confirmation', (tester) async {
      await show(tester, _plan(9, 5));
      expect(find.text('Heavier use of credits'), findsOneWidget);
      expect(find.textContaining('about 10 credits'), findsOneWidget);
      expect(find.byType(PrimaryButton), findsNothing);
    });

    testWidgets('red needs a confirmation that states shots and credits', (tester) async {
      var confirmed = 0;
      await show(tester, _plan(9, 6), onConfirm: () => confirmed++);
      final button = find.text('I understand, animate 6 shots for 60 credits');
      await tester.ensureVisible(button);
      await tester.tap(button);
      expect(confirmed, 1);
    });

    testWidgets('every shot also needs the tick before the button works', (tester) async {
      var confirmed = 0;
      await show(tester, _plan(9, 9), onConfirm: () => confirmed++);
      expect(find.text('Animate every shot'), findsOneWidget);
      final button = find.text('I understand, animate 9 shots for 90 credits');
      await tester.ensureVisible(button);
      await tester.tap(button);
      expect(confirmed, 0);
      await show(tester, _plan(9, 9), all: true, onConfirm: () => confirmed++);
      await tester.ensureVisible(button);
      await tester.tap(button);
      expect(confirmed, 1);
    });
  });

  group('reference rights warning', () {
    for (final (label, expected) in <(String, bool)>[('Accept', true), ('Stop', false)]) {
      testWidgets('$label answers $expected', (tester) async {
        bool? answer;
        await pumpApp(tester, _opener((c) async => answer = await showReferenceRights(c)));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.textContaining('impersonate'), findsOneWidget);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(answer, expected);
      });
    }
  });

  testWidgets('a report carries the chosen reason', (tester) async {
    final service = FakeReport();
    final report = ReportProvider(service);
    await pumpApp(tester, _opener((c) => showReportSheet(c, report: report, kind: 'picture', ref: 'shot-1')));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Looks like a real person'));
    await tester.pumpAndSettle();
    expect(service.sent, <(String, String)>[('picture', 'shot-1#real_person')]);
    expect(find.textContaining('Thank you'), findsOneWidget);
  });

  testWidgets('the sign-in sheet sends a code, then signs in with it', (tester) async {
    final service = FakeAuth();
    final auth = AuthProvider(service);
    final remote = FakeRemote()..config = const AppConfig(flags: <String, bool>{'google_signin_enabled': false});
    final flags = FlagsProvider(remote);
    bool? signedIn;
    await pumpApp(tester, _opener((c) async => signedIn = await showAuthSheet(c, auth: auth, flags: flags, language: 'en')));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Continue with Google'), findsNothing);
    await tester.enterText(find.byType(EditableText).first, 'a@b.co');
    await tester.tap(find.text('Send code'));
    await tester.pump();
    await tester.pump();
    expect(service.emails, <String>['a@b.co']);
    await tester.enterText(find.byType(EditableText).first, '123456');
    await tester.pumpAndSettle();
    expect(service.codes, <String>['123456']);
    expect(signedIn, isTrue);
  });

  test('palette colours are read from hex; bad entries are skipped', () {
    expect(StylePickerTile.swatch('#FF6B4A'), const Color.fromARGB(255, 255, 107, 74));
    expect(StylePickerTile.swatch('FF6B4A'), isNull);
    expect(StylePickerTile.swatch('#zzzzzz'), isNull);
  });
}
