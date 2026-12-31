import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/app_shell.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/theme/app_theme.dart';
import 'package:videomilla/l10n/app_localizations.dart';
import 'package:videomilla/last_place.dart';
import 'package:videomilla/media_resolver.dart';
import 'package:videomilla/platform/platform_registry.dart';
import 'package:videomilla/platform/shared/app_assets.dart';
import 'package:videomilla/platform/shared/image_prep.dart';
import 'package:videomilla/platform/shared/outbound_adapter.dart';
import 'package:videomilla/platform/shell.dart';
import 'package:videomilla/router.dart';
import 'package:videomilla/screens/welcome_screen.dart';
import 'package:videomilla/sound_preview.dart';
import 'package:videomilla/utils/global_error_handler.dart';
import 'package:videomilla/widgets/loading_indicator.dart';

/// The only place services are constructed (blueprint F221).
void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    GlobalErrorHandler.install();
    if (!kIsWeb) unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    runApp(const AppRoot());
  }, (error, stack) {
    debugPrint('Uncaught error: $error');
    GlobalErrorHandler.onReport?.call(error, stack);
  });
}

class _Booted {
  const _Booted(this.app, this.router, this.shell);

  final AppProviders app;
  final AppRouter router;
  final ShellPlatform shell;
}

/// Reads only what is on the device before the first screen; everything that needs the network loads behind it.
Future<_Booted> _boot() async {
  var version = '0.0.0';
  try {
    version = (await PackageInfo.fromPlatform()).version;
  } on Object {
    // The server then treats this build as the oldest, and asks for an update only if it has to.
  }
  AppProviders? app;
  final services = createPlatformServices(PlatformDeps(
    apiBase: AppConstants.apiBase,
    siteBase: AppConstants.siteBase,
    version: version,
    googleClientId: AppConstants.googleServerClientId,
    renderNotificationTexts: () {
      final l = lookupAppLocalizations(shownLocale(app?.locale.effectiveUi ?? 'en'));
      return (preparing: l.renderNotificationPreparing, rendering: l.renderNotificationRendering);
    },
  ));
  try {
    await services.store.open();
  } on Object {
    // The store falls back to memory and the shell shows the warning.
  }
  final shell = createShellPlatform(services.store);
  final ready = AppScope.create(AppScopeDeps(
    services: services,
    siteBase: AppConstants.siteBase,
    styles: loadStyle,
    fetchText: fetchText,
    prepareReference: (raw) => compute(prepareReference, raw),
    systemLanguageTag: WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag(),
    characterTemplatesJson: loadTemplatesJson,
    media: StoreMediaResolver(services.store, playable: shell.playable, onEvict: shell.forget),
    pickers: shell.pickers,
    outbound: const PluginOutbound(),
    soundPreview: SoundPreview(shell.playable),
  ));
  app = ready;
  await ready.theme.load();
  await ready.locale.load();

  String? seen;
  try {
    seen = await services.store.readMeta(welcomeSeenKey);
  } on Object {
    seen = null;
  }
  final initial = AppLocation.parse(Uri.parse(WidgetsBinding.instance.platformDispatcher.defaultRouteName));
  LastPlace last;
  try {
    last = LastPlace.decode(await services.store.readMeta(LastPlace.metaKey));
  } on Object {
    last = const LastPlace();
  }
  final projectId = last.projectId;
  final projectOpen = projectId != null && await ready.current.open(projectId);
  final router = AppRouter(
    openProjectId: () => ready.current.project?.id,
    initial: initial,
    restore: last.restoreFor(initial, projectOpen: projectOpen),
    showWelcome: seen != '1',
    onCheckoutReturn: (id) => unawaited(ready.purchase.confirmReturn(id)),
  );
  // Remembered after every change of screen.
  router.addListener(() => unawaited(_remember(services, LastPlace.encode(router.stack, ready.current.project?.id))));
  unawaited(ready.start().then((_) async {
    final checkout = initial.checkoutId;
    if (checkout != null) await ready.purchase.confirmReturn(checkout);
  }));
  return _Booted(ready, router, shell);
}

Future<void> _remember(PlatformServices services, String place) async {
  try {
    await services.store.writeMeta(LastPlace.metaKey, place);
  } on Object {
    // Losing the place only means starting at Home next time.
  }
}

class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  Future<_Booted> _booting = _boot();

  @override
  void initState() {
    super.initState();
    GlobalErrorHandler.onRetry = () {
      if (mounted) setState(() => _booting = _boot());
    };
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Booted>(
      future: _booting,
      builder: (context, snapshot) {
        final booted = snapshot.data;
        if (booted != null && snapshot.connectionState == ConnectionState.done) {
          return AppShell(app: booted.app, router: booted.router, reload: booted.shell.reload);
        }
        if (snapshot.hasError) {
          return ErrorWidget.builder(FlutterErrorDetails(exception: snapshot.error!, stack: snapshot.stackTrace));
        }
        final theme = buildTheme(WidgetsBinding.instance.platformDispatcher.platformBrightness);
        return Directionality(
          textDirection: TextDirection.ltr,
          child: AppThemeScope(
            theme: theme,
            child: ColoredBox(color: theme.colors.bgPrimary, child: const Center(child: AppSpinner(semanticLabel: 'Loading'))),
          ),
        );
      },
    );
  }
}
