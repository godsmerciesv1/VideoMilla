import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/series_compile.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/models/style_preset.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/render_provider.dart';
import 'package:videomilla/core/providers/series_provider.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/platform/platform_registry.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

import 'support/fakes.dart';
import 'support/p3b_fakes.dart';
import 'support/provider_support.dart';

class _LowSpace extends FakeFilesOnStore {
  _LowSpace(super.store);

  @override
  Future<int> freeBytes() async => 1000;
}

Future<StylePreset> _style(StyleId id) async => StylePreset(id: id, name: 'x', styleText: 'x');

void main() {
  group('render provider', () {
    late BackendProjectStore store;
    late CurrentProjectProvider current;
    late FakeRender render;
    late FakeHost host;
    late RenderProvider r;

    Future<void> setUpRender({bool lowSpace = false, bool withShots = true}) async {
      store = await openStore();
      current = CurrentProjectProvider(store, now: () => DateTime.utc(2026, 12, 3));
      await store.saveProject(mkProject(id: 'p1'));
      if (withShots) {
        await store.saveShots('p1', <Shot>[
          mkShot('s1', imagePath: 'p1/a.jpg', approved: true),
          mkShot('s2', order: 1, imagePath: 'p1/b.jpg', approved: true),
          mkShot('s3', order: 2),
        ]);
      }
      await current.open('p1');
      render = FakeRender();
      host = FakeHost();
      r = RenderProvider(store, render, host, lowSpace ? _LowSpace(store) : FakeFilesOnStore(store), current, _style);
    }

    test('renders the pictures it has, keeps the device awake and lets go', () async {
      await setUpRender();
      await r.start();
      final v = r.view.value;
      expect(v.stage, RenderStage.done);
      expect(v.resultPath, 'p1/final.mp4');
      expect(v.fraction, 1);
      expect(render.lastSpec!.segments, hasLength(2));
      expect(render.lastProjectId, 'p1');
      expect(host.kept, 1);
      expect(host.released, 1);
    });

    test('the sound choice goes into the plan', () async {
      await setUpRender();
      await r.start(sound: const SoundChoice(source: SoundSource.library, trackId: 'rain'));
      expect(render.lastSpec!.sound, isNotNull);
      expect(render.lastSpec!.sound!.trackId, 'rain');
    });

    test('a device that cannot render is told so and offered the export', () async {
      await setUpRender();
      render.support = RenderSupport.noWebCodecs;
      await r.start();
      expect(r.view.value.stage, RenderStage.unsupported);
      expect(r.view.value.support, RenderSupport.noWebCodecs);
      expect(r.view.value.canExportFallback, isTrue);
      expect(render.lastSpec, isNull);
      expect(host.kept, 0);
      expect(await r.exportFallback(), isTrue);
      expect(r.view.value.fallbackPath, 'p1/export.zip');
    });

    test('too little free space stops it before it starts', () async {
      await setUpRender(lowSpace: true);
      await r.start();
      expect(r.view.value.stage, RenderStage.failed);
      expect(r.view.value.error?.kind, ErrorKind.storage);
      expect(host.kept, 0);
    });

    test('nothing to render is an error, not an empty video', () async {
      await setUpRender(withShots: false);
      await r.start();
      expect(r.view.value.stage, RenderStage.failed);
      expect(r.view.value.error?.kind, ErrorKind.render);
    });

    test('a failed render offers the export and still lets the device go', () async {
      await setUpRender();
      render.failWith = const AppError.renderFailed(detail: 'boom');
      await r.start();
      expect(r.view.value.stage, RenderStage.failed);
      expect(r.view.value.canExportFallback, isTrue);
      expect(host.released, 1);
      render.failWith = null;
      await r.resume();
      expect(r.view.value.stage, RenderStage.done);
    });

    test('an unexpected exception becomes a render error', () async {
      await setUpRender();
      render.failWith = StateError('plugin crashed');
      await r.start();
      expect(r.view.value.error?.kind, ErrorKind.render);
    });

    test('a second start while one runs does nothing; cancel ends it', () async {
      await setUpRender();
      render.gate = Completer<void>();
      final first = r.start();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(r.view.value.stage, RenderStage.rendering);
      expect(r.view.value.fraction, 0.5);
      await r.start();
      expect(host.kept, 1);
      await r.cancel();
      expect(render.cancels, 1);
      render.failWith = const AppError.renderFailed();
      render.gate!.complete();
      await first;
      expect(r.view.value.stage, RenderStage.canceled);
      expect(host.released, 1);
    });

    test('the system ending background work shows a resume prompt', () async {
      await setUpRender();
      render.gate = Completer<void>();
      final run = r.start();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      host.timeoutController.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(r.view.value.timedOut, isTrue);
      render.gate!.complete();
      await run;
      expect(r.view.value.stage, RenderStage.done);
      expect(r.view.value.timedOut, isFalse);
    });

    test('save and share use the finished video', () async {
      await setUpRender();
      expect(await r.save(), isNull);
      await r.start();
      expect(await r.save(), 'x.mp4');
      expect(await r.share(), isTrue);
    });
  });

  group('joining plans', () {
    RenderSpec plan(int n, {int w = 720}) => RenderSpec(
          width: w,
          height: 1280,
          segments: <RenderSegment>[
            RenderSegment(shotId: 'a$n', kind: SegmentKind.still, path: 'i$n', startMs: 0, durationMs: 3000),
            RenderSegment(shotId: 'b$n', kind: SegmentKind.still, path: 'j$n', startMs: 3000, durationMs: 2000),
          ],
          audioEvents: <AudioEvent>[AudioEvent(path: 'v$n', offsetMs: 500, durationMs: 1000)],
          captions: <Caption>[Caption(startMs: 500, endMs: 1500, text: 'Hi $n')],
          totalMs: 5000,
        );

    test('each episode starts where the one before ended', () {
      final j = joinRenderPlans(<RenderSpec>[plan(1), plan(2), plan(3)]);
      expect(j.totalMs, 15000);
      expect(j.segments.map((s) => s.startMs), <int>[0, 3000, 5000, 8000, 10000, 13000]);
      expect(j.audioEvents.map((a) => a.offsetMs), <int>[500, 5500, 10500]);
      expect(j.captions.map((c) => c.startMs), <int>[500, 5500, 10500]);
      expect(j.captions.last.endMs, 11500);
      expect(j.segments.last.path, 'j3');
    });

    test('one sound can be laid under the whole joined video; none means none', () {
      const rain = SoundChoice(source: SoundSource.library, trackId: 'rain', volume: 30);
      expect(joinRenderPlans(<RenderSpec>[plan(1), plan(2)], sound: rain).sound?.trackId, 'rain');
      expect(joinRenderPlans(<RenderSpec>[plan(1)]).sound, isNull);
      expect(joinRenderPlans(<RenderSpec>[plan(1)], sound: const SoundChoice()).sound, isNull);
    });

    test('nothing to join, or a different size, is refused', () {
      expect(() => joinRenderPlans(<RenderSpec>[]), throwsArgumentError);
      expect(() => joinRenderPlans(<RenderSpec>[plan(1), plan(2, w: 1280)]), throwsArgumentError);
    });
  });

  group('series', () {
    late BackendProjectStore store;
    late FakeAssist assist;
    late FakeRender render;
    late FakeHost host;
    late SeriesProvider sp;
    late FakeFilesOnStore files;

    Future<void> setUpSeries() async {
      store = await openStore();
      assist = FakeAssist();
      render = FakeRender();
      host = FakeHost();
      files = FakeFilesOnStore(store);
      sp = SeriesProvider(store, assist, render, host, files, _style, newId: SeqIds().call, now: () => DateTime.utc(2026, 12, 4));
      final ref = await store.putMedia('p1', 'portrait_m_0.jpg', Uint8List.fromList(<int>[9, 9]));
      await store.saveProject(mkProject(id: 'p1', style: StyleId.comic, title: 'Fox'));
      await store.saveCharacters('p1', <CharacterProfile>[
        mkChar('m', name: 'Mara', approved: true, portraits: <String>[ref]),
        mkChar('x', name: 'Extra'),
      ]);
      await store.saveShots('p1', <Shot>[mkShot('s1', imagePath: 'p1/a.jpg'), mkShot('s2', order: 1, imagePath: 'p1/last.jpg')]);
    }

    test('a series is made from a project with its approved characters', () async {
      await setUpSeries();
      final s = await sp.createFromProject('p1');
      expect(s, isNotNull);
      expect(s!.title, 'Fox');
      expect(s.styleId, StyleId.comic);
      expect(s.characters.map((c) => c.id), <String>['m']);
      expect(s.episodeIds, <String>['p1']);
      final p = await store.getProject('p1');
      expect(p!.seriesId, s.id);
      expect(p.episodeNumber, 1);
      expect(await sp.createFromProject('p1'), isNull);
      expect(sp.view.value.series, hasLength(1));
    });

    test('a new episode inherits the bible and copies the cast at no cost', () async {
      await setUpSeries();
      final s = (await sp.createFromProject('p1'))!;
      final e = await sp.addEpisode(s.id);
      expect(e, isNotNull);
      expect(e!.seriesId, s.id);
      expect(e.episodeNumber, 2);
      expect(e.styleId, StyleId.comic);
      expect(e.title, 'Fox 2');
      final chars = await store.loadCharacters(e.id);
      expect(chars.single.id, 'm');
      expect(chars.single.approved, isTrue);
      final copied = chars.single.portraitPaths.single;
      expect(copied, isNot(startsWith('p1/')));
      expect(await store.readMedia(copied), isNotNull);
      expect((await store.getSeries(s.id))!.episodeIds, <String>['p1', e.id]);
      expect(await sp.previousLastFrame(s.id), 'p1/last.jpg');
      expect(await sp.addEpisode('nope'), isNull);
    });

    test('the summary is edited by hand or by the AI, at most 150 words', () async {
      await setUpSeries();
      final s = (await sp.createFromProject('p1'))!;
      expect(await sp.editSummary(s.id, 'Mara found the lantern.'), isTrue);
      expect((await store.getSeries(s.id))!.summary, 'Mara found the lantern.');
      expect(await sp.editSummary(s.id, List<String>.filled(151, 'w').join(' ')), isFalse);
      expect(sp.view.value.error, isNotNull);
      assist.summary = 'Updated by the AI.';
      expect(await sp.updateSummaryFrom(s.id, 'script'), isTrue);
      expect((await store.getSeries(s.id))!.summary, 'Updated by the AI.');
      assist.failWith = const AppError.busy();
      expect(await sp.updateSummaryFrom(s.id, 'script'), isFalse);
      expect((await store.getSeries(s.id))!.summary, 'Updated by the AI.');
    });

    test('locations are saved and a series can be deleted', () async {
      await setUpSeries();
      final s = (await sp.createFromProject('p1'))!;
      expect(await sp.setLocations(s.id, const <SeriesLocation>[SeriesLocation(name: 'Hill')]), isTrue);
      expect((await store.getSeries(s.id))!.locations.single.name, 'Hill');
      await sp.delete(s.id);
      expect(await store.getSeries(s.id), isNull);
      expect(sp.view.value.series, isEmpty);
    });

    test('compile joins the episodes into one render, for free', () async {
      await setUpSeries();
      final s = (await sp.createFromProject('p1'))!;
      final e = (await sp.addEpisode(s.id))!;
      await store.saveShots(e.id, <Shot>[mkShot('t1', imagePath: '${e.id}/a.jpg')]);
      final out = await sp.compile(s.id);
      expect(out, 'series_${s.id}/final.mp4');
      expect(render.lastProjectId, 'series_${s.id}');
      expect(render.lastSpec!.segments, hasLength(3));
      expect(render.lastSpec!.segments.last.startMs, 10000);
      expect(host.kept, 1);
      expect(host.released, 1);
      expect(sp.view.value.busy, isFalse);
      expect(sp.view.value.compiledPath, out);
    });

    test('compile takes one background sound for the whole video', () async {
      await setUpSeries();
      final s = (await sp.createFromProject('p1'))!;
      await sp.compile(s.id, sound: const SoundChoice(source: SoundSource.library, trackId: 'rain'));
      expect(render.lastSpec!.sound?.trackId, 'rain');
      await sp.compile(s.id);
      expect(render.lastSpec!.sound, isNull);
    });

    test('deleting a series also deletes its compiled video folder, and leaves the episodes', () async {
      await setUpSeries();
      final s = (await sp.createFromProject('p1'))!;
      final ref = await store.putMedia(SeriesProvider.compileFolder(s.id), 'final.mp4', Uint8List.fromList(<int>[1, 2, 3]));
      expect(await store.readMedia(ref), isNotNull);
      await sp.delete(s.id);
      expect(await store.readMedia(ref), isNull);
      expect(await store.getProject('p1'), isNotNull);
    });

    test('compile with nothing finished, or a render failure, says so', () async {
      await setUpSeries();
      await store.deleteShot('p1', 's2');
      await store.saveShots('p1', <Shot>[mkShot('s1')]);
      final s = (await sp.createFromProject('p1'))!;
      expect(await sp.compile(s.id), isNull);
      expect(sp.view.value.error?.kind, ErrorKind.render);
      await store.saveShots('p1', <Shot>[mkShot('s1', imagePath: 'p1/a.jpg')]);
      render.failWith = const AppError.renderFailed();
      expect(await sp.compile(s.id), isNull);
      expect(host.released, 1);
      expect(sp.view.value.busy, isFalse);
    });
  });

  group('app scope', () {
    PlatformServices services(BackendProjectStore store, {bool web = false, FakeCredits? credits}) => PlatformServices(
          platform: web ? 'web' : 'android',
          client: WorkerClient(baseUrl: 'https://api.test', identity: FakeIdentity(), version: '1.0.0'),
          identity: FakeIdentity(),
          store: store,
          structure: FakeStructure(),
          image: FakeImages(),
          voice: FakeVoice(store),
          clips: FakeClips(store),
          render: FakeRender(),
          renderHost: FakeHost(),
          files: FakeFilesOnStore(store),
          credits: credits ?? FakeCredits(),
          report: FakeReport(),
          remoteConfig: FakeRemote()..config = const AppConfig(flags: <String, bool>{'purchases_enabled': true}),
          assist: FakeAssist(),
          auth: FakeAuth(),
          referral: FakeReferral(),
          sound: FakeSound(),
          purchase: web ? null : FakePurchase(),
          webCheckout: web ? FakeWebCheckout() : null,
          isStorageDegraded: () => false,
        );

    AppScopeDeps deps(PlatformServices s, {Future<String> Function()? templates}) => AppScopeDeps(
          services: s,
          siteBase: 'https://site.test',
          styles: _style,
          fetchText: (u) async => '[]',
          prepareReference: (b) async => b,
          characterTemplatesJson: templates,
        );

    test('builds every provider and loads the first screen\'s data', () async {
      final store = await openStore();
      final credits = FakeCredits()..balanceNow = 77;
      final app = AppScope.create(deps(services(store, credits: credits)));
      await app.start();
      expect(app.wallet.balance, 77);
      expect(app.flags.purchasesEnabled, isTrue);
      expect(app.purchase.isWeb, isFalse);
      expect(app.purchase.view.value.packs, isNotEmpty);
      expect(app.samples.view.value.loaded, isTrue);
      await app.start(); // a second start does nothing
      await app.dispose();
    });

    test('the web build has the web checkout and no store billing', () async {
      final store = await openStore();
      final app = AppScope.create(deps(services(store, web: true)));
      await app.start();
      expect(app.purchase.isWeb, isTrue);
      await app.dispose();
    });

    test('a bad part does not stop the rest from loading', () async {
      final store = await openStore();
      final credits = FakeCredits()..failWith = const AppError.offline();
      final app = AppScope.create(deps(services(store, credits: credits), templates: () async => throw StateError('no file')));
      await app.start();
      expect(app.wallet.view.value.error, isNotNull);
      expect(app.flags.purchasesEnabled, isTrue);
      await app.dispose();
    });

    test('signing in refreshes the wallet', () async {
      final store = await openStore();
      final credits = FakeCredits()..balanceNow = 5;
      final app = AppScope.create(deps(services(store, credits: credits)));
      await app.start();
      final before = credits.calls;
      credits.balanceNow = 90;
      await app.auth.signInWithGoogle();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(credits.calls, greaterThan(before));
      expect(app.wallet.balance, 90);
      await app.dispose();
    });

    test('a signed-out device in the wallet read opens sign-in', () async {
      final store = await openStore();
      final credits = FakeCredits();
      final app = AppScope.create(deps(services(store, credits: credits)));
      await app.start();
      credits.failWith = const AppError.sessionEnded();
      await app.wallet.refresh();
      expect(app.auth.view.value.signInRequested, isTrue);
      expect(app.auth.view.value.sessionEnded, isTrue);
      await app.dispose();
    });
  });
}
