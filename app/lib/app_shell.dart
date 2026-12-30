import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/providers/theme_provider.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/router.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/widgets/auth_sheet.dart';
import 'package:videomilla/widgets/primary_button.dart';

/// A language code such as `pt_BR` or `zh_Hant` as a [Locale].
Locale localeFor(String code) {
  final parts = code.split(RegExp('[_-]'));
  if (parts.length == 1) return Locale(parts.first);
  return parts[1].length == 4 ? Locale.fromSubtags(languageCode: parts.first, scriptCode: parts[1]) : Locale(parts.first, parts[1]);
}

/// The locale to show: the chosen language if its strings are in the app, else English.
Locale shownLocale(String code) {
  final wanted = localeFor(code);
  return AppLocalizations.supportedLocales.contains(wanted) ? wanted : const Locale('en');
}

/// The frame around every screen (blueprint F222): theme, language and direction, the router, the sign-in sheet
/// when something asks for it, the storage warning, and the "please update" page. No MaterialApp and no
/// CupertinoApp.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.app, required this.router, this.reload});

  final AppProviders app;
  final AppRouter router;

  /// Reloads a web app that is too old. Null on Android, where the store updates it.
  final VoidCallback? reload;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late final PlatformRouteInformationProvider _addresses =
      PlatformRouteInformationProvider(initialRouteInformation: RouteInformation(uri: widget.router.currentConfiguration.toUri()));
  final RootBackButtonDispatcher _back = RootBackButtonDispatcher();
  bool _sheetOpen = false;
  RenderStage _stage = RenderStage.idle;
  bool _compiling = false;

  AppProviders get app => widget.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    app.auth.view.addListener(_askToSignIn);
    app.render.view.addListener(_rendered);
    app.series.view.addListener(_compiled);
    _askToSignIn();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    app.auth.view.removeListener(_askToSignIn);
    app.render.view.removeListener(_rendered);
    app.series.view.removeListener(_compiled);
    _addresses.dispose();
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() => setState(() {});

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (locales != null && locales.isNotEmpty) app.locale.setSystemLanguage(locales.first.toLanguageTag());
  }

  // Something needs a signed-in person (a purchase, or a device signed out elsewhere): open the sheet once.
  void _askToSignIn() {
    if (_sheetOpen || !app.auth.view.value.signInRequested) return;
    _sheetOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final context = widget.router.navigatorKey.currentState?.overlay?.context;
      if (context != null && context.mounted && app.auth.view.value.signInRequested) {
        await showAuthSheet(context, auth: app.auth, flags: app.flags, language: app.locale.view.value.contentLanguage);
      }
      _sheetOpen = false;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // A video made again under the same name must not play from the old address.
  void _rendered() {
    final v = app.render.view.value;
    if (v.stage == RenderStage.done && _stage != RenderStage.done) app.media.evict(v.resultPath);
    _stage = v.stage;
  }

  void _compiled() {
    final v = app.series.view.value;
    if (_compiling && !v.busy) app.media.evict(v.compiledPath);
    _compiling = v.busy;
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      app: app,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[app.theme.mode, app.locale.view]),
        builder: (context, _) {
          final brightness = switch (app.theme.mode.value) {
            AppThemeMode.light => Brightness.light,
            AppThemeMode.dark => Brightness.dark,
            AppThemeMode.system => WidgetsBinding.instance.platformDispatcher.platformBrightness,
          };
          final theme = buildTheme(brightness);
          final icons = brightness == Brightness.dark ? Brightness.light : Brightness.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: theme.colors.bgPrimary,
              statusBarIconBrightness: icons,
              statusBarBrightness: brightness,
              systemNavigationBarColor: theme.colors.bgPrimary,
              systemNavigationBarIconBrightness: icons,
            ),
            child: AppThemeScope(
              theme: theme,
              child: AppNavScope(
                nav: widget.router,
                child: WidgetsApp.router(
                  title: 'VideoMilla',
                  color: theme.colors.accent,
                  textStyle: theme.text.body,
                  debugShowCheckedModeBanner: false,
                  locale: shownLocale(app.locale.effectiveUi),
                  supportedLocales: AppLocalizations.supportedLocales,
                  localizationsDelegates: const <LocalizationsDelegate<Object?>>[AppLocalizations.delegate, GlobalWidgetsLocalizations.delegate],
                  routerDelegate: widget.router,
                  routeInformationParser: const AppRouteParser(),
                  routeInformationProvider: _addresses,
                  backButtonDispatcher: _back,
                  builder: (context, child) => _Frame(app: app, router: widget.router, reload: widget.reload, child: child!),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Frame extends StatelessWidget {
  const _Frame({required this.app, required this.router, required this.child, this.reload});

  final AppProviders app;
  final AppRouter router;
  final Widget child;
  final VoidCallback? reload;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      // The router is listened to so that a store which fails part way shows its warning on the next screen.
      listenable: Listenable.merge(<Listenable>[app.flags.updateRequired, app.projects.view, router]),
      builder: (context, _) {
        final t = AppTheme.of(context);
        final l = AppLocalizations.of(context);
        if (app.flags.updateRequired.value) {
          final again = reload;
          return ColoredBox(
            color: t.colors.bgPrimary,
            child: SafeArea(
              child: Center(
                child: Padding(
                  padding: EdgeInsetsDirectional.all(t.space.s24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(l.errorUpdateRequired, style: t.text.title2, textAlign: TextAlign.center),
                      if (again != null) ...<Widget>[SizedBox(height: t.space.s24), PrimaryButton(label: l.actionReload, onPressed: again)],
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        if (!app.services.isStorageDegraded()) return child;
        return ColoredBox(
          color: t.colors.bgTertiary,
          child: Column(
            children: <Widget>[
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsetsDirectional.all(t.space.s8),
                  child: Semantics(liveRegion: true, child: Text(l.errorPersistence, style: t.text.footnote, textAlign: TextAlign.center)),
                ),
              ),
              Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
            ],
          ),
        );
      },
    );
  }
}
