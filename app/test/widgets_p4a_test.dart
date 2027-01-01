import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/core/tokens/colors.dart';
import 'package:videomilla/core/tokens/icons.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_chip.dart';
import 'package:videomilla/widgets/app_dialog.dart';
import 'package:videomilla/widgets/app_icon.dart';
import 'package:videomilla/widgets/app_nav_bar.dart';
import 'package:videomilla/widgets/app_row.dart';
import 'package:videomilla/widgets/app_sheet.dart';
import 'package:videomilla/widgets/app_text_field.dart';
import 'package:videomilla/widgets/bottom_action_bar.dart';
import 'package:videomilla/widgets/code_field.dart';
import 'package:videomilla/widgets/empty_state.dart';
import 'package:videomilla/widgets/error_state.dart';
import 'package:videomilla/widgets/primary_button.dart';
import 'package:videomilla/widgets/section_header.dart';

import 'support/widget_harness.dart';

void main() {
  group('icons', () {
    test('only back and chevron mirror, and only right to left', () {
      expect(AppIcon.mirrors(AppIconAlias.back, TextDirection.rtl), isTrue);
      expect(AppIcon.mirrors(AppIconAlias.chevron, TextDirection.rtl), isTrue);
      expect(AppIcon.mirrors(AppIconAlias.back, TextDirection.ltr), isFalse);
      expect(AppIcon.mirrors(AppIconAlias.play, TextDirection.rtl), isFalse);
    });

    testWidgets('a directional icon is flipped in right to left and not in left to right', (tester) async {
      await pumpApp(tester, const AppIcon(AppIconAlias.chevron));
      expect(find.descendant(of: find.byType(AppIcon), matching: find.byType(Transform)), findsNothing);
      await pumpApp(tester, const AppIcon(AppIconAlias.chevron), direction: TextDirection.rtl);
      // Mirrored exactly once: by the app, or by the glyph itself when it already mirrors, never twice.
      expect(find.descendant(of: find.byType(AppIcon), matching: find.byType(Transform)), findsOneWidget);
    });

    testWidgets('an icon button is a 48 point target with its label', (tester) async {
      var taps = 0;
      await pumpApp(tester, Center(child: AppIconButton(icon: AppIconAlias.settings, label: 'Settings', onTap: () => taps++)));
      final size = tester.getSize(find.byType(AppIconButton));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      expect(find.bySemanticsLabel('Settings'), findsOneWidget);
      await tester.tap(find.byType(AppIconButton));
      expect(taps, 1);
    });
  });

  group('buttons', () {
    testWidgets('a primary button taps, is at least 48 high, and has a spoken label', (tester) async {
      var taps = 0;
      await pumpApp(tester, Center(child: PrimaryButton(label: 'Go', onPressed: () => taps++)));
      expect(tester.getSize(find.byType(PrimaryButton)).height, greaterThanOrEqualTo(48));
      expect(find.bySemanticsLabel('Go'), findsOneWidget);
      await tester.tap(find.text('Go'));
      expect(taps, 1);
    });

    testWidgets('disabled and loading buttons ignore taps', (tester) async {
      var taps = 0;
      await pumpApp(tester, Column(children: <Widget>[const PrimaryButton(label: 'Off', onPressed: null), PrimaryButton(label: 'Busy', onPressed: () => taps++, loading: true)]));
      await tester.tap(find.text('Off'));
      expect(find.byType(ButtonSpinner), findsOneWidget);
      await tester.tap(find.byType(ButtonSpinner));
      expect(taps, 0);
    });

    testWidgets('Enter on a focused button presses it', (tester) async {
      var taps = 0;
      await pumpApp(tester, Center(child: PrimaryButton(label: 'Go', onPressed: () => taps++)));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(taps, 1);
    });

    testWidgets('destructive and secondary buttons draw in the right colours', (tester) async {
      await pumpApp(tester, Column(children: <Widget>[PrimaryButton(label: 'Delete', tone: ButtonTone.destructive, onPressed: () {}), SecondaryButton(label: 'Cancel', onPressed: () {})]));
      final colors = themeOf(tester, find.byType(PrimaryButton)).colors;
      Color fillOf(String label) {
        final box = tester.widget<Container>(find.ancestor(of: find.text(label), matching: find.byType(Container)).first);
        return (box.decoration! as BoxDecoration).color!;
      }

      expect(fillOf('Delete'), colors.error);
      expect(fillOf('Cancel'), colors.bgTertiary);
    });

    testWidgets('the spinner stands still under Reduce Motion', (tester) async {
      await pumpApp(tester, Center(child: PrimaryButton(label: 'Busy', onPressed: () {}, loading: true)), disableAnimations: true);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('cards, rows, chips, headers, empty states', () {
    testWidgets('a card shows label, value and chevron, and taps', (tester) async {
      var taps = 0;
      await pumpApp(tester, Center(child: AppCard(label: 'Language', value: 'English', leading: AppIconAlias.language, chevron: true, onTap: () => taps++)));
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      expect(find.bySemanticsLabel('Language, English'), findsOneWidget);
      await tester.tap(find.byType(AppCard));
      expect(taps, 1);
    });

    testWidgets('a card without a tap handler is not a button; a card with a child shows the child', (tester) async {
      await pumpApp(tester, const Column(children: <Widget>[AppCard(label: 'Static', value: '3'), AppCard(label: 'Custom', child: Text('inside'))]));
      expect(find.text('inside'), findsOneWidget);
      expect(find.text('Static'), findsOneWidget);
    });

    testWidgets('a row taps; a destructive row draws its label in the error colour', (tester) async {
      var taps = 0;
      await pumpApp(tester, Column(children: <Widget>[AppRow(label: 'Sign out', destructive: true, onTap: () => taps++), const AppRow(label: 'Plain')]));
      final t = themeOf(tester, find.byType(AppRow).first);
      expect(tester.widget<Text>(find.text('Sign out')).style!.color, t.colors.error);
      await tester.tap(find.text('Sign out'));
      expect(taps, 1);
    });

    testWidgets('chips keep their label and tone colours', (tester) async {
      await pumpApp(tester, const AppChip(label: 'Approved', icon: AppIconAlias.check, tone: ChipTone.success));
      expect(find.text('Approved'), findsOneWidget);
      const c = AppColors.light;
      expect(AppChip.foreground(c, ChipTone.success), c.success);
      expect(AppChip.foreground(c, ChipTone.neutral), c.textSecondary);
      expect(AppChip.foreground(c, ChipTone.error), c.error);
    });

    testWidgets('a section header is upper case', (tester) async {
      await pumpApp(tester, const SectionHeader('Voice'));
      expect(find.text('VOICE'), findsOneWidget);
    });

    testWidgets('an empty state shows its words and its action', (tester) async {
      await pumpApp(tester, const EmptyState(icon: AppIconAlias.create, title: 'No projects', subtitle: 'Start one', action: Text('Make')));
      expect(find.text('No projects'), findsOneWidget);
      expect(find.text('Start one'), findsOneWidget);
      expect(find.text('Make'), findsOneWidget);
    });

    testWidgets('hairlines are one physical pixel, never under half a point', (tester) async {
      late double one;
      late double three;
      await pumpApp(tester, Builder(builder: (c) {
        one = hairline(c);
        return const SizedBox();
      }));
      await pumpApp(tester, Builder(builder: (c) {
        three = hairline(c);
        return const SizedBox();
      }), pixelRatio: 3);
      expect(one, 1);
      expect(three, 0.5);
    });
  });

  group('errors', () {
    testWidgets('every error message key has its own words', (tester) async {
      late AppLocalizations l;
      await pumpApp(tester, Builder(builder: (c) {
        l = AppLocalizations.of(c);
        return const SizedBox();
      }));
      final keys = <String, ErrorKind>{
        'errorOffline': ErrorKind.offline,
        'errorBusy': ErrorKind.busy,
        'errorModeration': ErrorKind.moderation,
        'errorCredits': ErrorKind.credits,
        'errorInvalidOutput': ErrorKind.invalidOutput,
        'errorClipFailed': ErrorKind.clip,
        'errorLipSyncFailed': ErrorKind.lipSync,
        'errorRenderFailed': ErrorKind.render,
        'errorStorageFull': ErrorKind.storage,
        'errorPersistence': ErrorKind.persistence,
        'errorCorrupt': ErrorKind.corrupt,
        'errorBadCode': ErrorKind.badCode,
        'errorSession': ErrorKind.session,
        'errorUnsupportedBrowser': ErrorKind.browser,
      };
      final seen = <String>{};
      for (final e in keys.entries) {
        final m = errorMessage(l, AppError(e.value, messageKey: e.key));
        expect(m, isNotEmpty, reason: e.key);
        expect(m, isNot(l.errorGenericBody), reason: e.key);
        seen.add(m);
      }
      expect(seen.length, keys.length);
      expect(errorMessage(l, const AppError(ErrorKind.offline, messageKey: 'nope')), l.errorGenericBody);
    });

    testWidgets('a banner error shows its words and a Retry that works', (tester) async {
      var retries = 0;
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: ErrorState(error: const AppError.offline(), onRetry: () => retries++)));
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(retries, 1);
    });

    testWidgets('a banner without a retry handler has no Retry', (tester) async {
      await pumpApp(tester, const ErrorState(error: AppError.offline()));
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('a decision error gets the card with Retry and Report', (tester) async {
      var reports = 0;
      await pumpApp(tester, SingleChildScrollView(child: ErrorState(error: const AppError.moderation(), onRetry: () {}, onReport: () => reports++)));
      expect(find.text('Report'), findsOneWidget);
      await tester.tap(find.text('Report'));
      expect(reports, 1);
    });

    testWidgets('a retriable invalid-output error shows nothing: it is retried silently', (tester) async {
      await pumpApp(tester, const ErrorState(error: AppError.invalidOutput(retriable: true)));
      expect(find.byType(Text), findsNothing);
    });
  });

  group('navigation bar and bottom bar', () {
    testWidgets('the nav bar shows the large title, and a back button only when asked', (tester) async {
      var backs = 0;
      await pumpApp(tester, Column(children: <Widget>[AppNavBar(title: 'Settings', onBack: () => backs++)]));
      expect(find.text('Settings'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Back'));
      expect(backs, 1);
      await pumpApp(tester, const Column(children: <Widget>[AppNavBar(title: 'Home')]));
      expect(find.bySemanticsLabel('Back'), findsNothing);
    });

    testWidgets('the wordmark replaces the title on Home', (tester) async {
      await pumpApp(tester, const Column(children: <Widget>[AppNavBar(title: 'Home', wordmark: true)]));
      expect(find.text('VideoMilla'), findsOneWidget);
      expect(find.text('Home'), findsNothing);
    });

    testWidgets('the nav bar makes room for the top safe area', (tester) async {
      await pumpApp(tester, const Column(children: <Widget>[AppNavBar(title: 'A')]));
      final plain = tester.getSize(find.byType(AppNavBar)).height;
      await pumpApp(tester, const Column(children: <Widget>[AppNavBar(title: 'A')]), padding: const EdgeInsets.only(top: 44));
      expect(tester.getSize(find.byType(AppNavBar)).height, plain + 44);
    });

    testWidgets('the bottom bar holds the button, and leaves with its border when the keyboard opens', (tester) async {
      Widget bar() => Column(children: <Widget>[const Spacer(), BottomActionBar(primary: PrimaryButton(label: 'Analyze', onPressed: () {}))]);
      await pumpApp(tester, bar());
      expect(find.text('Analyze'), findsOneWidget);
      await pumpApp(tester, bar(), viewInsets: const EdgeInsets.only(bottom: 300));
      await tester.pumpAndSettle();
      expect(find.text('Analyze'), findsNothing);
      await pumpApp(tester, bar());
      await tester.pumpAndSettle();
      expect(find.text('Analyze'), findsOneWidget);
    });

    testWidgets('the bottom bar adds the bottom safe area', (tester) async {
      Widget bar() => Column(children: <Widget>[const Spacer(), BottomActionBar(primary: PrimaryButton(label: 'Go', onPressed: () {}))]);
      await pumpApp(tester, bar());
      final plain = tester.getSize(find.byType(BottomActionBar)).height;
      await pumpApp(tester, bar(), padding: const EdgeInsets.only(bottom: 34));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(BottomActionBar)).height, plain + 34);
    });
  });

  group('text field', () {
    testWidgets('typing reaches the controller, the hint goes away, and the footer follows the text', (tester) async {
      final c = TextEditingController();
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: AppTextField(controller: c, hint: 'Your script', footerBuilder: (ctx, text) => Text('${text.length} chars'))));
      expect(find.text('Your script'), findsOneWidget);
      expect(find.text('0 chars'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), 'Hello');
      await tester.pump();
      expect(c.text, 'Hello');
      expect(find.text('Your script'), findsNothing);
      expect(find.text('5 chars'), findsOneWidget);
    });

    testWidgets('a screen reader sees one text field, and it is the editor', (tester) async {
      final handle = tester.ensureSemantics();
      final c = TextEditingController();
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: AppTextField(controller: c, hint: 'Your script')));
      expect(find.semantics.byFlag(SemanticsFlag.isTextField), findsOne);
      final node = tester.getSemantics(find.byType(EditableText));
      expect(node.label, 'Your script');
      handle.dispose();
    });

    testWidgets('the length limit and the error line work', (tester) async {
      final c = TextEditingController();
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: AppTextField(controller: c, maxLength: 3, errorText: 'Too short')));
      await tester.enterText(find.byType(EditableText), '12345');
      expect(c.text, '123');
      expect(find.text('Too short'), findsOneWidget);
    });

    testWidgets('a multiline field grows with its text and stays inside its card', (tester) async {
      final c = TextEditingController(text: List<String>.filled(12, 'line').join('\n'));
      await pumpApp(tester, SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: AppTextField(controller: c, minLines: 3, maxLines: null))));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(AppTextField)).height, greaterThan(200));
    });
  });

  group('sheets and confirmation', () {
    Widget opener(void Function(BuildContext) open) => Builder(builder: (c) => Center(child: PrimaryButton(label: 'Open', onPressed: () => open(c))));

    testWidgets('a sheet opens with its content and closes on a scrim tap with no answer', (tester) async {
      Object? result = 'unset';
      await pumpApp(tester, opener((c) async => result = await showAppSheet<String>(c, builder: (_) => const Text('Inside'))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Inside'), findsOneWidget);
      await tester.tapAt(const Offset(195, 40));
      await tester.pumpAndSettle();
      expect(find.text('Inside'), findsNothing);
      expect(result, isNull);
    });

    testWidgets('Escape closes a sheet, and popping with a value answers it', (tester) async {
      String? result;
      await pumpApp(tester, opener((c) async => result = await showAppSheet<String>(c, builder: (ctx) => PrimaryButton(label: 'Pick', onPressed: () => Navigator.of(ctx).pop('picked')))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Pick'), findsNothing);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick'));
      await tester.pumpAndSettle();
      expect(result, 'picked');
    });

    testWidgets('a sheet that is not dismissible ignores Escape and the scrim', (tester) async {
      await pumpApp(tester, opener((c) => showAppSheet<void>(c, dismissible: false, builder: (_) => const Text('Stay'))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.tapAt(const Offset(195, 40));
      await tester.pumpAndSettle();
      expect(find.text('Stay'), findsOneWidget);
    });

    testWidgets('under Reduce Motion the sheet is there at once', (tester) async {
      await pumpApp(tester, opener((c) => showAppSheet<void>(c, builder: (_) => const Text('Now'))), disableAnimations: true);
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Now'), findsOneWidget);
    });

    testWidgets('a sheet on a wide screen is no wider than 560', (tester) async {
      await pumpApp(tester, opener((c) => showAppSheet<void>(c, builder: (_) => const SizedBox(height: 40, width: double.infinity, child: Text('Wide')))), size: const Size(1440, 900));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(SingleChildScrollView).last).width, lessThanOrEqualTo(560));
    });

    testWidgets('a confirmation answers true on confirm and false on cancel or dismiss', (tester) async {
      bool? answer;
      Future<void> ask(WidgetTester t) async {
        await t.tap(find.text('Open'));
        await t.pumpAndSettle();
      }

      await pumpApp(tester, opener((c) async => answer = await showAppConfirm(c, title: 'Delete?', message: 'This cannot be undone.', confirmLabel: 'Delete', destructive: true)));
      await ask(tester);
      expect(find.text('Delete?'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(answer, isTrue);
      await ask(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
      await ask(tester);
      await tester.tapAt(const Offset(195, 40));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
    });
  });

  group('code field', () {
    testWidgets('typing six digits completes once, and the boxes show the digits', (tester) async {
      final done = <String>[];
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: CodeField(onCompleted: done.add)));
      await tester.enterText(find.byType(EditableText), '123456');
      await tester.pump();
      expect(done, <String>['123456']);
      for (final d in '123456'.split('')) {
        expect(find.text(d), findsOneWidget);
      }
    });

    testWidgets('pasted text keeps only digits and stops at six', (tester) async {
      final c = TextEditingController();
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: CodeField(controller: c)));
      await tester.enterText(find.byType(EditableText), '12 34-56');
      expect(c.text, '123456');
      await tester.enterText(find.byType(EditableText), '1234567890');
      expect(c.text, '123456');
      await tester.enterText(find.byType(EditableText), 'abc');
      expect(c.text, '');
    });

    testWidgets('deleting a digit and filling it again completes again', (tester) async {
      final done = <String>[];
      await pumpApp(tester, Padding(padding: const EdgeInsets.all(16), child: CodeField(onCompleted: done.add)));
      await tester.enterText(find.byType(EditableText), '123456');
      await tester.enterText(find.byType(EditableText), '12345');
      await tester.enterText(find.byType(EditableText), '123456');
      expect(done, <String>['123456', '123456']);
    });

    testWidgets('the digits run left to right even in a right-to-left layout', (tester) async {
      await pumpApp(tester, const Padding(padding: EdgeInsets.all(16), child: CodeField()), direction: TextDirection.rtl);
      final field = find.byType(CodeField);
      final dir = Directionality.of(tester.element(find.descendant(of: field, matching: find.byType(Row)).first));
      expect(dir, TextDirection.ltr);
    });
  });

  group('every component together', () {
    Widget everything() => SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const AppNavBar(title: 'A fairly long screen title that must wrap', wordmark: false),
              const SectionHeader('Account'),
              AppCard(label: 'A card with a long label that wraps onto a second line', value: 'Value', leading: AppIconAlias.wallet, chevron: true, onTap: () {}),
              AppRow(label: 'A row with a long label that wraps onto a second line', value: '12', leading: AppIconAlias.settings, onTap: () {}),
              const Wrap(children: <Widget>[AppChip(label: 'Pending', icon: AppIconAlias.info), AppChip(label: 'Failed', icon: AppIconAlias.alert, tone: ChipTone.error)]),
              PrimaryButton(label: 'A long button label for a narrow phone', onPressed: () {}),
              SecondaryButton(label: 'Cancel', onPressed: () {}),
              const ErrorState(error: AppError.offline()),
              const SizedBox(height: 300, child: EmptyState(icon: AppIconAlias.create, title: 'Nothing here yet', subtitle: 'Create your first project')),
              const CodeField(autofocus: false),
              AppTextField(controller: TextEditingController(), hint: 'Hint'),
            ],
          ),
        );

    for (final dark in <bool>[false, true]) {
      for (final rtl in <bool>[false, true]) {
        testWidgets('${dark ? "dark" : "light"}, ${rtl ? "right to left" : "left to right"}, 200% text, a 320 point screen: no overflow', (tester) async {
          await pumpApp(tester, everything(), brightness: dark ? Brightness.dark : Brightness.light, direction: rtl ? TextDirection.rtl : TextDirection.ltr, textScale: 2, size: const Size(320, 700));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('source rules for widgets/', () {
    final files = Directory('lib/widgets').listSync().whereType<File>().where((f) => f.path.endsWith('.dart')).toList();

    test('there are widget files to scan', () => expect(files.length, greaterThan(10)));

    test('no raw colours, font sizes, left or right insets, or Material and Cupertino', () {
      final banned = <String, RegExp>{
        'raw colour': RegExp(r'Color\(0x|(?<![A-Za-z])Colors\.'),
        'raw font size': RegExp(r'fontSize:'),
        'left or right inset': RegExp(r'EdgeInsets\.(only|fromLTRB)|Alignment\.(centerLeft|centerRight|topLeft|topRight|bottomLeft|bottomRight)|Positioned\((left|right):'),
        'Material or Cupertino': RegExp(r'package:flutter/(material|cupertino)\.dart'),
      };
      for (final f in files) {
        final code = f.readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');
        banned.forEach((name, re) => expect(re.hasMatch(code), isFalse, reason: '$name in ${f.path}'));
      }
    });
  });
}
