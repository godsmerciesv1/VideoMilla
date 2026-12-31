import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/app_shell.dart';
import 'package:videomilla/core/providers/narration_provider.dart';
import 'package:videomilla/core/providers/theme_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/router.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/home_screen.dart';
import 'package:videomilla/screens/settings_screen.dart';
import 'package:videomilla/screens/welcome_screen.dart';
import 'package:videomilla/widgets/auth_sheet.dart';

import 'support/app_fixture.dart';
import 'support/p3b_fakes.dart';
import 'support/provider_support.dart';

final AppLocalizations en = lookupAppLocalizations(const Locale('en'));

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<(AppProviders, AppRouter)> _start(WidgetTester tester, {bool welcome = false, bool Function()? degraded, FakeHost? host, VoidCallback? reload}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final app = buildTestApp(await openStore(), degraded: degraded, host: host);
  final router = AppRouter(openProjectId: () => app.current.project?.id, showWelcome: welcome);
  await tester.pumpWidget(AppShell(app: app, router: router, reload: reload));
  await _settle(tester);
  return (app, router);
}

Future<void> _close(WidgetTester tester, AppProviders app) async {
  await tester.pumpWidget(const SizedBox.shrink());
  unawaited(app.dispose());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  const limit = Timeout(Duration(seconds: 30));

  test('language codes become locales, and languages without strings show English', () {
    expect(localeFor('pt_BR'), const Locale('pt', 'BR'));
    expect(localeFor('zh_Hant'), const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'));
    expect(shownLocale('xx'), const Locale('en'));
  });

  testWidgets('Welcome is shown once and leads to Home', (tester) async {
    final (app, _) = await _start(tester, welcome: true);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await tester.tap(find.text(en.welcomeStart));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(WelcomeScreen), findsNothing);
    expect(await app.deps.services.store.readMeta(welcomeSeenKey), '1');
    await _close(tester, app);
  }, timeout: limit);

  testWidgets('the system Back button returns from Settings to Home', (tester) async {
    final (app, router) = await _start(tester);
    router.go(AppRoute.settings);
    await _settle(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(router.stack.length, 1);
    await _close(tester, app);
  }, timeout: limit);

  testWidgets('Back on Home while a video is being made sends the app away instead of closing it', (tester) async {
    final host = FakeHost();
    final (app, _) = await _start(tester, host: host);
    app.narration.view.value = const NarrationStatus(busy: true);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(host.sentAway, 1);
    expect(find.byType(HomeScreen), findsOneWidget);
    await _close(tester, app);
  }, timeout: limit);

  testWidgets('a request to sign in opens the sheet, and closing it answers no', (tester) async {
    final (app, router) = await _start(tester);
    final answer = app.auth.requireSignIn();
    await _settle(tester);
    expect(find.byType(AuthSheetBody), findsOneWidget);
    router.navigatorKey.currentState!.pop();
    await _settle(tester);
    expect(await answer, isFalse);
    expect(app.auth.view.value.signInRequested, isFalse);
    await _close(tester, app);
  }, timeout: limit);

  testWidgets('a store running in memory shows the warning', (tester) async {
    final (app, _) = await _start(tester, degraded: () => true);
    expect(find.text(en.errorPersistence), findsOneWidget);
    await _close(tester, app);
  }, timeout: limit);

  testWidgets('an app that is too old shows the update page, and the web can reload', (tester) async {
    var reloads = 0;
    final (app, _) = await _start(tester, reload: () => reloads++);
    app.flags.updateRequired.value = true;
    await _settle(tester);
    expect(find.text(en.errorUpdateRequired), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    await tester.tap(find.text(en.actionReload));
    expect(reloads, 1);
    app.flags.updateRequired.value = false;
    await _close(tester, app);
  }, timeout: limit);

  testWidgets('the theme choice changes the colours', (tester) async {
    final (app, _) = await _start(tester);
    await app.theme.set(AppThemeMode.dark);
    await _settle(tester);
    expect(AppTheme.of(tester.element(find.byType(HomeScreen))).brightness, Brightness.dark);
    await _close(tester, app);
  }, timeout: limit);
}
