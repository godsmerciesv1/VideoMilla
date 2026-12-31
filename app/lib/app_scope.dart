import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/job_queue.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/providers/animate_provider.dart';
import 'package:videomilla/core/providers/assist_provider.dart';
import 'package:videomilla/core/providers/auth_provider.dart';
import 'package:videomilla/core/providers/character_provider.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/locale_provider.dart';
import 'package:videomilla/core/providers/narration_provider.dart';
import 'package:videomilla/core/providers/projects_provider.dart';
import 'package:videomilla/core/providers/purchase_provider.dart';
import 'package:videomilla/core/providers/reference_provider.dart';
import 'package:videomilla/core/providers/referral_provider.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/providers/report_provider.dart';
import 'package:videomilla/core/providers/samples_provider.dart';
import 'package:videomilla/core/providers/scene_provider.dart';
import 'package:videomilla/core/providers/series_provider.dart';
import 'package:videomilla/core/providers/shot_board_provider.dart';
import 'package:videomilla/core/providers/sound_provider.dart';
import 'package:videomilla/core/providers/theme_provider.dart';
import 'package:videomilla/core/providers/voice_provider.dart';
import 'package:videomilla/core/providers/wallet_provider.dart';
import 'package:videomilla/media_resolver.dart';
import 'package:videomilla/platform/platform_registry.dart';
import 'package:videomilla/sound_preview.dart';


/// What the app supplies from outside the core: things that need the Flutter engine or the network library.
class AppScopeDeps {
  const AppScopeDeps({
    required this.services,
    required this.siteBase,
    required this.styles,
    required this.fetchText,
    required this.prepareReference,
    this.systemLanguageTag = 'en',
    this.characterTemplatesJson,
    this.media,
    this.pickers = const NoPickers(),
    this.outbound = const NoOutbound(),
    this.soundPreview,
  });

  final PlatformServices services;
  final String siteBase;

  /// Reads the bundled styles file (the colour grade of each style).
  final StyleLoader styles;

  /// Fetches the website's sample manifest.
  final TextFetcher fetchText;

  /// Shrinks a picked picture to 512 px and drops its metadata (`prepareReference`).
  final ReferencePreparer prepareReference;

  /// The phone's language tag, for the first launch.
  final String systemLanguageTag;

  /// Reads the bundled character templates file. Null means the templates are left empty.
  final Future<String> Function()? characterTemplatesJson;

  /// Shows stored pictures and clips. Null means pictures only, from the store.
  final MediaResolver? media;
  final InputPickers pickers;
  final Outbound outbound;

  /// Plays a library track before it is chosen. Null leaves the preview silent.
  final SoundPreview? soundPreview;
}

/// Every provider and service the screens use, built once (blueprint F166). Screens and widgets reach it with
/// `AppScope.of(context)`. The providers know only the contracts, so this is the one place they are put together.
class AppProviders {
  AppProviders._(this.deps) : services = deps.services;

  /// Builds every provider and connects them. Nothing is loaded until [start].
  factory AppProviders.create(AppScopeDeps deps) {
    final a = AppProviders._(deps);
    final s = a.services;

    a.media = deps.media ?? StoreMediaResolver(s.store);
    a.theme = ThemeProvider(s.store);
    a.locale = LocaleProvider(s.store, systemLanguageTag: deps.systemLanguageTag);
    a.flags = FlagsProvider(s.remoteConfig);
    a.current = CurrentProjectProvider(s.store);
    a.projects = ProjectsProvider(s.store, s.files);
    a.scenes = SceneProvider(s.store, s.structure, a.current);
    a.references = ReferenceProvider(s.store, s.image, deps.prepareReference);

    // The job queue sends each kind of job to the provider that knows how to run it. The providers need the
    // queue to start jobs, and the queue needs them to run jobs, so the runner reaches them through [a].
    a.queue = JobQueue(
      store: s.store,
      runner: (GenerationJob job) async {
        switch (job.kind) {
          case JobKind.portrait:
            await a.characters.runJob(job);
          case JobKind.picture:
            await a.shotBoard.runJob(job);
          case JobKind.structure:
          case JobKind.assist:
          case JobKind.clip:
          case JobKind.tts:
          case JobKind.reference:
            throw StateError('no queue runner for ${job.kind.name}');
        }
      },
    );
    a.characters = CharacterProvider(s.store, s.image, a.queue, a.current);
    a.shotBoard = ShotBoardProvider(s.store, s.image, a.queue, a.current, a.flags);
    a.animate = AnimateProvider(s.store, s.clips, s.voice, a.current);

    a.wallet = WalletProvider(s.credits);
    a.auth = AuthProvider(s.auth);
    a.purchase = PurchaseProvider(
      purchase: s.purchase,
      webCheckout: s.webCheckout,
      wallet: a.wallet,
      flags: a.flags,
      store: s.store,
      requireSignIn: a.auth.requireSignIn,
    );
    a.referral = ReferralProvider(s.referral);
    a.sound = SoundProvider(s.sound);
    a.voice = VoiceProvider(s.voice, a.current, a.flags);
    a.render = RenderProvider(s.store, s.render, s.renderHost, s.files, a.current, deps.styles);
    a.narration = NarrationProvider(s.store, s.voice, a.current);
    a.report = ReportProvider(s.report);
    a.assist = AssistProvider(s.assist, a.current);
    a.series = SeriesProvider(s.store, s.assist, s.render, s.renderHost, s.files, deps.styles);
    a.samples = SamplesProvider(deps.fetchText, deps.siteBase, a.current);

    a._connect();
    return a;
  }

  final AppScopeDeps deps;
  final PlatformServices services;

  late final MediaResolver media;
  late final NarrationProvider narration;
  InputPickers get pickers => deps.pickers;
  Outbound get outbound => deps.outbound;

  late final ThemeProvider theme;
  late final LocaleProvider locale;
  late final FlagsProvider flags;
  late final CurrentProjectProvider current;
  late final ProjectsProvider projects;
  late final SceneProvider scenes;
  late final ReferenceProvider references;
  late final JobQueue queue;
  late final CharacterProvider characters;
  late final ShotBoardProvider shotBoard;
  late final AnimateProvider animate;
  late final WalletProvider wallet;
  late final AuthProvider auth;
  late final PurchaseProvider purchase;
  late final ReferralProvider referral;
  late final SoundProvider sound;
  late final VoiceProvider voice;
  late final RenderProvider render;
  late final ReportProvider report;
  late final AssistProvider assist;
  late final SeriesProvider series;
  late final SamplesProvider samples;

  bool _lastSignedIn = false;
  bool _started = false;

  /// A device signed out elsewhere asks for sign-in again; signing in or out changes the wallet this device sees.
  void _connect() {
    wallet.view.addListener(() {
      final e = wallet.view.value.error;
      if (e != null && e.kind == ErrorKind.session) auth.noteError(e);
    });
    auth.view.addListener(() {
      final now = auth.view.value.signedIn;
      if (now == _lastSignedIn) return;
      _lastSignedIn = now;
      unawaited(wallet.refresh());
      if (now) unawaited(referral.load());
    });
  }

  /// Opens the store and loads everything the first screen needs. A part that fails does not stop the others: each
  /// provider keeps its own error for its screen to show.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      await services.store.open();
    } on Object {
      // The store falls back to memory and shows its warning banner.
    }
    await Future.wait(<Future<void>>[
      _safe(theme.load),
      _safe(locale.load),
      _safe(flags.load),
      _safe(projects.load),
      _safe(auth.load),
      _safe(series.load),
      _safe(samples.load),
      _safe(_loadTemplates),
    ]);
    _lastSignedIn = auth.signedIn;
    await Future.wait(<Future<void>>[
      _safe(wallet.refresh),
      _safe(purchase.load),
      if (auth.signedIn) _safe(referral.load),
    ]);
    await _safe(purchase.restore);
    await _safe(queue.resumePending);
  }

  Future<void> _loadTemplates() async {
    final read = deps.characterTemplatesJson;
    if (read == null) return;
    characters.setTemplates(parseTemplates(await read()));
  }

  Future<void> _safe(Future<void> Function() step) async {
    try {
      await step();
    } on Object {
      // Isolated on purpose: see [start].
    }
  }

  Future<void> dispose() async {
    await queue.dispose();
    await characters.dispose();
    await shotBoard.dispose();
    await purchase.dispose();
    await render.dispose();
    animate.dispose();
    theme.dispose();
    locale.dispose();
    flags.dispose();
    projects.dispose();
    scenes.dispose();
    references.dispose();
    wallet.dispose();
    auth.dispose();
    referral.dispose();
    sound.dispose();
    voice.dispose();
    narration.dispose();
    report.dispose();
    assist.dispose();
    series.dispose();
    samples.dispose();
    current.dispose();
  }
}

/// Puts [AppProviders] where every widget can reach it.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.app, required super.child});

  final AppProviders app;

  static AppProviders of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope is missing above this widget');
    return scope!.app;
  }

  /// Builds the providers from the platform services. Call [AppProviders.start] once afterwards.
  static AppProviders create(AppScopeDeps deps) => AppProviders.create(deps);

  @override
  bool updateShouldNotify(AppScope oldWidget) => !identical(app, oldWidget.app);
}
