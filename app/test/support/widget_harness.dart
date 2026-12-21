import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';

/// Puts [child] inside the app's own shell: the theme scope, localizations, a navigator (for sheets), and optional
/// overrides for text direction, text size, screen size, keyboard and Reduce Motion.
Future<void> pumpApp(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  TextDirection? direction,
  Size size = const Size(390, 844),
  double pixelRatio = 1,
  double textScale = 1,
  bool disableAnimations = false,
  EdgeInsets viewInsets = EdgeInsets.zero,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  tester.view.devicePixelRatio = pixelRatio;
  tester.view.physicalSize = size * pixelRatio;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppThemeScope(
      theme: buildTheme(brightness),
      child: WidgetsApp(
        color: const Color(0xFF000000),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
            PageRouteBuilder<T>(settings: settings, pageBuilder: (c, a, s) => builder(c)),
        home: child,
        builder: (context, navigator) {
          final mq = MediaQuery.of(context);
          Widget app = MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: disableAnimations, viewInsets: viewInsets, padding: padding),
            child: navigator!,
          );
          if (direction != null) app = Directionality(textDirection: direction, child: app);
          return app;
        },
      ),
    ),
  );
  await tester.pump();
}

/// The current theme, read from inside the tree.
AppTheme themeOf(WidgetTester tester, Finder f) => AppTheme.of(tester.element(f));
