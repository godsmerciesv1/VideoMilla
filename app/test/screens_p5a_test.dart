import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/models/style_preset.dart';
import 'package:videomilla/core/providers/narration_provider.dart';
import 'package:videomilla/platform/platform_registry.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/shared/worker_client.dart';
import 'package:videomilla/screens/about_legal_screen.dart';
import 'package:videomilla/screens/account_screen.dart';
import 'package:videomilla/screens/animate_screen.dart';
import 'package:videomilla/screens/app_nav.dart';
import 'package:videomilla/screens/character_screen.dart';
import 'package:videomilla/screens/home_screen.dart';
import 'package:videomilla/screens/login_screen.dart';
import 'package:videomilla/screens/preview_screen.dart';
import 'package:videomilla/screens/render_screen.dart';
import 'package:videomilla/screens/scene_review_screen.dart';
import 'package:videomilla/screens/script_screen.dart';
import 'package:videomilla/screens/series_screen.dart';
import 'package:videomilla/screens/settings_screen.dart';
import 'package:videomilla/screens/shot_board_screen.dart';
import 'package:videomilla/screens/shot_detail_screen.dart';
import 'package:videomilla/screens/storage_screen.dart';
import 'package:videomilla/screens/store_screen.dart';
import 'package:videomilla/screens/style_screen.dart';
import 'package:videomilla/screens/wallet_screen.dart';
import 'package:videomilla/screens/welcome_screen.dart';
import 'package:videomilla/widgets/app_card.dart';
import 'package:videomilla/widgets/app_row.dart';

import 'support/fakes.dart';
import 'support/p3b_fakes.dart';
import 'support/provider_support.dart';
import 'support/widget_harness.dart';

class _Nav implements AppNav {
  final List<AppRoute> visited = <AppRoute>[];
  @override
  void go(AppRoute route, {String? id}) => visited.add(route);
  @override
  void back() {}
}

late FakeVoice _voice;

AppProviders _app(BackendProjectStore store) {
  _voice = FakeVoice(store);
  return AppScope.create(AppScopeDeps(
    services: PlatformServices(
      platform: 'android',
      client: WorkerClient(baseUrl: 'https://api.test', identity: FakeIdentity(), version: '1.0.0'),
      identity: FakeIdentity(),
      store: store,
      structure: FakeStructure(),
      image: FakeImages(),
      voice: _voice,
      clips: FakeClips(store),
      render: FakeRender(),
      renderHost: FakeHost(),
      files: FakeFilesOnStore(store),
      credits: FakeCredits(),
      report: FakeReport(),
      remoteConfig: FakeRemote()..config = const AppConfig(flags: <String, bool>{'purchases_enabled': true}),
      assist: FakeAssist(),
      auth: FakeAuth(),
      referral: FakeReferral(),
      sound: FakeSound(),
      purchase: FakePurchase(),
      webCheckout: null,
      isStorageDegraded: () => false,
    ),
    siteBase: 'https://site.test',
    styles: (id) async => StylePreset(id: id, name: 'x', styleText: 'x'),
    fetchText: (u) async => '[]',
    prepareReference: (b) async => b,
  ));
}

Future<AppProviders> _seeded() async {
  final store = await openStore();
  await store.saveProject(mkProject(id: 'p1').copyWith(scriptText: 'one two three four five six seven eight nine ten', sceneIds: <String>['sc1']));
  await store.saveShots('p1', <Shot>[
    mkShot('s1', visual: 'a red hill', narration: 'Once.'),
    mkShot('s2', order: 1, visual: 'a blue lake', narration: 'Twice.'),
  ]);
  final app = _app(store);
  await app.current.open('p1');
  return app;
}

Future<_Nav> _show(WidgetTester tester, AppProviders app, Widget screen, {Size size = const Size(390, 844), double textScale = 1}) async {
  final nav = _Nav();
  await pumpApp(tester, AppScope(app: app, child: AppNavScope(nav: nav, child: screen)), size: size, textScale: textScale);
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return nav;
}

// Awaiting the app's shutdown inside a widget test never returns, so it is started and then pumped.
Future<void> _close(WidgetTester tester, AppProviders app) async {
  await tester.pumpWidget(const SizedBox.shrink());
  unawaited(app.dispose());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  final screens = <String, Widget Function()>{
    'home': () => const HomeScreen(),
    'script': () => const ScriptScreen(),
    'scenes': () => const SceneReviewScreen(),
    'style': () => const StyleScreen(),
    'cast': () => const CharacterScreen(),
    'shots': () => const ShotBoardScreen(),
    'shot detail': () => const ShotDetailScreen(shotId: 's1'),
    'animate': () => const AnimateScreen(),
    'render': () => const RenderScreen(),
    'preview': () => const PreviewScreen(),
    'store': () => const StoreScreen(),
    'wallet': () => const WalletScreen(),
    'settings': () => const SettingsScreen(),
    'about': () => const AboutLegalScreen(),
    'storage': () => const StorageScreen(),
    'series': () => const SeriesScreen(seriesId: 'none'),
    'welcome': () => const WelcomeScreen(),
    'account': () => const AccountScreen(),
    'login': () => const LoginScreen(token: 't', email: 'a@b.co'),
  };

  for (final entry in screens.entries) {
    for (final size in <Size>[const Size(360, 640), const Size(1200, 800)]) {
      testWidgets('${entry.key} opens without errors at ${size.width.toInt()} wide', (tester) async {
        final app = await _seeded();
        await _show(tester, app, entry.value(), size: size);
        expect(tester.takeException(), isNull);
        await _close(tester, app);
      }, timeout: const Timeout(Duration(seconds: 30)));
    }
  }

  testWidgets('home lists the project and New video opens the script screen', (tester) async {
    final app = await _seeded();
    final nav = await _show(tester, app, const HomeScreen());
    expect(find.text('one two three four five six'), findsOneWidget);
    await tester.tap(find.text('New video'));
    await tester.pumpAndSettle();
    expect(nav.visited, <AppRoute>[AppRoute.script]);
    await _close(tester, app);
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('Back on Home leaves the app running while voices or a video are being made', (tester) async {
    final app = await _seeded();
    await _show(tester, app, const HomeScreen());
    final host = app.deps.services.renderHost as FakeHost;
    app.narration.view.value = const NarrationStatus(busy: true);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(host.sentAway, 1);
    expect(find.byType(HomeScreen), findsOneWidget);
    await _close(tester, app);
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('the email link says who is signing in and waits for a tap', (tester) async {
    final app = await _seeded();
    final nav = await _show(tester, app, const LoginScreen(token: 'tok', email: 'a@b.co'));
    expect(find.text('Signing in as a@b.co'), findsOneWidget);
    final auth = app.deps.services.auth as FakeAuth;
    expect(auth.tokens, isEmpty);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(auth.tokens, <String>['tok']);
    expect(nav.visited, <AppRoute>[AppRoute.home]);
    await _close(tester, app);
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('the welcome cards are remembered', (tester) async {
    final app = await _seeded();
    await _show(tester, app, const WelcomeScreen());
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(await app.deps.services.store.readMeta(welcomeSeenKey), '1');
    await _close(tester, app);
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('long text in a card or row wraps on a narrow phone with large text', (tester) async {
    final long = 'a very long line of words ' * 8;
    await pumpApp(
      tester,
      SingleChildScrollView(child: Column(children: <Widget>[AppCard(label: long, value: long), AppRow(label: 'Short', value: long, onTap: () {})])),
      size: const Size(320, 640),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(seconds: 30)));

  group('picture and captions', () {
    test('a picture is not sent when the person stops at the warning', () async {
      final app = await _seeded();
      final assist = app.deps.services.assist as FakeAssist;
      expect(await app.assist.draftFromPicture(Uint8List(3), prepare: (b) async => b, confirmRights: () async => false), isNull);
      expect(assist.pictures, isEmpty);
      await app.dispose();
    });

    test('the script written from a picture becomes the project script', () async {
      final app = await _seeded();
      await app.assist.draftFromPicture(Uint8List(3), prepare: (b) async => b, confirmRights: () async => true);
      expect(app.current.project!.scriptText, 'A script about the picture.');
      await app.dispose();
    });

    test('with captions off the video has none', () async {
      final app = await _seeded();
      final store = app.deps.services.store;
      await store.saveShots('p1', <Shot>[for (final s in await store.loadShots('p1')) s.copyWith(imagePath: 'p1/${s.id}.jpg', approved: true)]);
      app.current.update((p) => p.copyWith(captionsOn: false));
      await app.narration.makeVideo(app.render);
      expect((app.deps.services.render as FakeRender).lastSpec!.captions, isEmpty);
      await app.dispose();
    });
  });

  group('narration', () {
    test('every shot gets a voice before rendering, and only once', () async {
      final app = await _seeded();
      expect(await app.narration.prepare(), isTrue);
      expect(_voice.texts, <String>['Once.', 'Twice.']);
      final shots = await app.deps.services.store.loadShots('p1');
      expect(shots.every((s) => s.narrationAudioPath != null && s.narrationAudioMs == 2400), isTrue);
      expect(await app.narration.prepare(), isTrue);
      expect(_voice.texts, hasLength(2));
      await app.dispose();
    });

    test('changing the narrator makes the voices again', () async {
      final app = await _seeded();
      await app.narration.prepare();
      await app.characters.setNarratorVoice('another');
      await app.narration.prepare();
      expect(_voice.texts, hasLength(4));
      await app.dispose();
    });

    test('a failed voice stops before the render', () async {
      final app = await _seeded();
      _voice.fails = true;
      await app.narration.makeVideo(app.render);
      expect(app.narration.view.value.error, isNotNull);
      expect(app.render.view.value.resultPath, isNull);
      await app.dispose();
    });

    test('the video made after preparing has the narration in it', () async {
      final app = await _seeded();
      final store = app.deps.services.store;
      await store.saveShots('p1', <Shot>[for (final s in await store.loadShots('p1')) s.copyWith(imagePath: 'p1/${s.id}.jpg', approved: true)]);
      await app.narration.makeVideo(app.render);
      final render = app.deps.services.render as FakeRender;
      expect(render.lastSpec!.audioEvents, hasLength(2));
      await app.dispose();
    });
  });
}
