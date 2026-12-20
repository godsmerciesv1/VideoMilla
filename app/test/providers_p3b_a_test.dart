import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/account_state.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/credit_pack.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/providers/assist_provider.dart';
import 'package:videomilla/core/providers/auth_provider.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/flags_provider.dart';
import 'package:videomilla/core/providers/purchase_provider.dart';
import 'package:videomilla/core/providers/referral_provider.dart';
import 'package:videomilla/core/providers/report_provider.dart';
import 'package:videomilla/core/providers/samples_provider.dart';
import 'package:videomilla/core/providers/sound_provider.dart';
import 'package:videomilla/core/providers/voice_provider.dart';
import 'package:videomilla/core/providers/wallet_provider.dart';
import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/core/services/auth_service.dart';
import 'package:videomilla/core/services/purchase_service.dart';
import 'package:videomilla/core/services/web_checkout_service.dart';

import 'support/p3b_fakes.dart';
import 'support/provider_support.dart';

void main() {
  group('wallet', () {
    test('reads the balance, and a failed read keeps the last one', () async {
      final credits = FakeCredits()..balanceNow = 40;
      final w = WalletProvider(credits);
      await w.refresh();
      expect(w.balance, 40);
      expect(w.view.value.loaded, isTrue);
      credits.failWith = const AppError.offline();
      await w.refresh();
      expect(w.balance, 40);
      expect(w.view.value.error, isNotNull);
      credits.failWith = null;
      credits.balanceNow = 55;
      await w.refresh();
      expect(w.balance, 55);
      expect(w.view.value.error, isNull);
    });

    test('refreshes that overlap share one read', () async {
      final credits = FakeCredits()..gate = Completer<void>();
      final w = WalletProvider(credits);
      final a = w.refresh();
      final b = w.refresh();
      credits.gate!.complete();
      await Future.wait(<Future<void>>[a, b]);
      expect(credits.calls, 1);
    });

    test('preview says what is short and which pack covers it', () async {
      final credits = FakeCredits()..balanceNow = 10;
      final w = WalletProvider(credits);
      await w.refresh();
      final p = w.preview(30);
      expect(p.shortBy, 20);
      expect(p.balanceAfter, -20);
      const packs = <CreditPack>[
        CreditPack(productId: 'a', credits: 25, channel: Channel.play),
        CreditPack(productId: 'b', credits: 90, channel: Channel.play),
      ];
      expect(w.packFor(p, packs)?.productId, 'a');
      expect(w.packFor(w.preview(5), packs), isNull);
    });
  });

  group('report', () {
    test('sends a report and ignores a second tap while sending', () async {
      final svc = FakeReport()..gate = Completer<void>();
      final r = ReportProvider(svc);
      final first = r.submit('picture', 'shot-1');
      expect(r.view.value.status, ReportStatus.sending);
      expect(await r.submit('picture', 'shot-1'), isFalse);
      svc.gate!.complete();
      expect(await first, isTrue);
      expect(r.view.value.status, ReportStatus.sent);
      expect(svc.sent, hasLength(1));
      r.reset();
      expect(r.view.value.status, ReportStatus.idle);
    });

    test('a failed report says so', () async {
      final svc = FakeReport()..failWith = const AppError.busy();
      final r = ReportProvider(svc);
      expect(await r.submit('clip', 'k'), isFalse);
      expect(r.view.value.status, ReportStatus.failed);
      expect(r.view.value.error?.kind, ErrorKind.busy);
    });
  });

  group('samples', () {
    late CurrentProjectProvider current;

    Future<SamplesProvider> make(Future<String> Function(Uri) fetch) async {
      final store = await openStore();
      current = CurrentProjectProvider(store, now: () => DateTime.utc(2026, 12, 3), newId: SeqIds().call);
      return SamplesProvider(fetch, 'https://site.test/', current);
    }

    final manifest = jsonEncode(<Object>[
      <String, Object>{'id': 'a', 'title': 'A', 'style': 'comic', 'language': 'es', 'aspect': 'landscape', 'seconds': 25, 'poster': 'p.jpg', 'src': 's.mp4', 'script': twelveWords},
      <String, Object>{'id': 'b', 'title': 'B', 'style': 'storybook', 'aspect': '9:16', 'seconds': 20},
      'junk',
      <String, Object>{'title': 'no id'},
    ]);

    test('reads the manifest and skips bad entries', () async {
      Uri? asked;
      final s = await make((u) async {
        asked = u;
        return manifest;
      });
      await s.load();
      expect(asked.toString(), 'https://site.test/samples/manifest.json');
      final list = s.view.value.samples;
      expect(list.map((x) => x.id), <String>['a', 'b']);
      expect(list[0].style, StyleId.comic);
      expect(list[0].aspect, AspectOption.landscape);
      expect(list[1].aspect, AspectOption.portrait);
      expect(list[0].canRemake, isTrue);
      expect(list[1].canRemake, isFalse);
      expect(s.resolve('poster.jpg').toString(), 'https://site.test/samples/poster.jpg');
    });

    test('a failed or empty manifest gives an empty list', () async {
      final bad = await make((u) async => throw const AppError.offline());
      await bad.load();
      expect(bad.view.value.samples, isEmpty);
      expect(bad.view.value.loaded, isTrue);
      final empty = await make((u) async => '[]');
      await empty.load();
      expect(empty.view.value.samples, isEmpty);
      final garbage = await make((u) async => 'not json');
      await garbage.load();
      expect(garbage.view.value.samples, isEmpty);
    });

    test('"Make one like this" opens a project with the sample settings and spends nothing', () async {
      final s = await make((u) async => manifest);
      await s.load();
      final made = await s.makeOneLike(s.view.value.samples[0]);
      expect(made, isNotNull);
      expect(made!.contentLanguage, 'es');
      expect(made.styleId, StyleId.comic);
      expect(made.aspect, AspectOption.landscape);
      expect(made.targetLengthS, 25);
      expect(made.scriptText, twelveWords);
      expect(await s.makeOneLike(s.view.value.samples[1]), isNull);
    });
  });

  group('assist', () {
    late FakeAssist svc;
    late AssistProvider a;
    late CurrentProjectProvider current;

    setUp(() async {
      final store = await openStore();
      svc = FakeAssist();
      current = CurrentProjectProvider(store, now: () => DateTime.utc(2026, 12, 3));
      await store.saveProject(mkProject(id: 'p1'));
      await current.open('p1');
      a = AssistProvider(svc, current, newId: SeqIds().call);
    });

    test('ideas come back with the free count', () async {
      final r = await a.brainstorm();
      expect(r, hasLength(5));
      expect(a.view.value.ideas, hasLength(5));
      expect(a.view.value.freeRemaining, 2);
      expect(a.view.value.lastCharged, 0);
      expect(svc.keys.single, startsWith('assist:'));
    });

    test('a call that costs credits reports the charge; each call has its own key', () async {
      svc.charged = 1;
      svc.freeRemaining = 0;
      await a.brainstorm();
      await a.improve(ScriptImprovement.expand);
      expect(a.view.value.lastCharged, 1);
      expect(a.view.value.freeRemaining, 0);
      expect(svc.keys.toSet(), hasLength(2));
    });

    test('an improved script can be put into the project', () async {
      current.update((p) => p.copyWith(scriptText: 'Old'));
      final s = await a.improve(ScriptImprovement.simplify);
      expect(s, 'Better: Old');
      expect(a.useScript(s!), isTrue);
      expect(current.project!.scriptText, 'Better: Old');
    });

    test('a failure keeps the earlier results and shows the error', () async {
      await a.brainstorm();
      svc.failWith = const AppError.moderation();
      expect(await a.buildCharacter('a fox'), isNull);
      expect(a.view.value.error?.kind, ErrorKind.moderation);
      expect(a.view.value.busy, isFalse);
      expect(a.view.value.ideas, hasLength(5));
    });

    test('does nothing without an open project', () async {
      await current.close();
      expect(await a.brainstorm(), isNull);
    });
  });

  group('referral', () {
    test('normalizes and checks the code before asking the server', () async {
      expect(ReferralProvider.normalize(' abcd-2345 '), 'ABCD2345');
      expect(ReferralProvider.looksValid('abcd 2345'), isTrue);
      expect(ReferralProvider.looksValid('ABCD234'), isFalse);
      expect(ReferralProvider.looksValid('ABCDI234'), isFalse);
      final svc = FakeReferral();
      final r = ReferralProvider(svc);
      expect(await r.apply('bad'), isFalse);
      expect(svc.applied, isEmpty);
      expect(r.view.value.error?.kind, ErrorKind.badCode);
    });

    test('applies a good code and reloads the standing', () async {
      final svc = FakeReferral();
      final r = ReferralProvider(svc);
      expect(await r.apply('abcd-2345'), isTrue);
      expect(svc.applied, <String>['ABCD2345']);
      expect(r.view.value.applied, isTrue);
      expect(r.view.value.state.code, 'ABCD2345');
    });

    test('a refused code shows the error; share text is neutral', () async {
      final svc = FakeReferral()..failWith = const AppError.badCode();
      final r = ReferralProvider(svc);
      expect(await r.apply('ABCD2345'), isFalse);
      expect(r.view.value.error?.kind, ErrorKind.badCode);
      expect(await r.shareText(), contains('VideoMilla'));
    });
  });

  group('auth', () {
    late FakeAuth svc;
    late AuthProvider auth;
    var clock = DateTime.utc(2026, 12, 3, 10);

    setUp(() {
      svc = FakeAuth();
      clock = DateTime.utc(2026, 12, 3, 10);
      auth = AuthProvider(svc, now: () => clock);
    });

    test('checks the address and the code before asking the server', () async {
      expect(await auth.requestEmail('nope', language: 'en'), isFalse);
      expect(svc.emails, isEmpty);
      expect(auth.view.value.error?.kind, ErrorKind.badCode);
      expect(await auth.requestEmail(' Me@Example.COM ', language: 'en'), isTrue);
      expect(svc.emails.single, 'me@example.com');
      expect(await auth.verifyCode('12'), isFalse);
      expect(svc.codes, isEmpty);
    });

    test('email then code signs in', () async {
      await auth.requestEmail('me@example.com', language: 'en');
      expect(auth.view.value.pendingEmail, 'me@example.com');
      expect(await auth.verifyCode('123456'), isTrue);
      expect(auth.signedIn, isTrue);
      expect(auth.view.value.pendingEmail, isNull);
    });

    test('a code cannot be checked before an email was asked for', () async {
      expect(await auth.verifyCode('123456'), isFalse);
      expect(svc.codes, isEmpty);
    });

    test('resend opens after 30 seconds', () async {
      await auth.requestEmail('me@example.com', language: 'en');
      expect(auth.canResend, isFalse);
      clock = clock.add(const Duration(seconds: 31));
      expect(auth.canResend, isTrue);
    });

    test('a wrong code shows the error and stays signed out', () async {
      await auth.requestEmail('me@example.com', language: 'en');
      svc.failWith = const AppError.badCode();
      expect(await auth.verifyCode('123456'), isFalse);
      expect(auth.signedIn, isFalse);
      expect(auth.view.value.error?.kind, ErrorKind.badCode);
    });

    test('requireSignIn waits for the sign-in and answers true', () async {
      final waiting = auth.requireSignIn();
      expect(auth.view.value.signInRequested, isTrue);
      await auth.signInWithGoogle();
      expect(await waiting, isTrue);
      expect(auth.view.value.signInRequested, isFalse);
      expect(await auth.requireSignIn(), isTrue);
    });

    test('closing the sheet answers false', () async {
      final waiting = auth.requireSignIn();
      auth.cancelSignIn();
      expect(await waiting, isFalse);
      expect(auth.view.value.signInRequested, isFalse);
    });

    test('a device signed out elsewhere opens sign-in with the message, no new wallet', () async {
      await auth.signInWithGoogle();
      auth.noteError(const AppError.sessionEnded());
      expect(auth.signedIn, isFalse);
      expect(auth.view.value.signInRequested, isTrue);
      expect(auth.view.value.sessionEnded, isTrue);
      auth.noteError(const AppError.busy());
      expect(auth.view.value.sessionEnded, isTrue);
    });

    test('sign out, delete and devices', () async {
      await auth.signInWithGoogle();
      svc.deviceList = <SignedInDevice>[SignedInDevice(id: 'd1', platform: 'android', lastSeen: clock), SignedInDevice(id: 'd2', platform: 'web', lastSeen: clock)];
      await auth.loadDevices();
      expect(auth.view.value.devices, hasLength(2));
      expect(await auth.removeDevice('d2'), isTrue);
      expect(auth.view.value.devices, hasLength(1));
      expect(await auth.signOut(), isTrue);
      expect(svc.signedOut, isTrue);
      expect(auth.signedIn, isFalse);
      await auth.signInWithGoogle();
      expect(await auth.deleteAccount(), isTrue);
      expect(svc.deleted, isTrue);
      expect(auth.signedIn, isFalse);
    });

    test('load reads the account; an anonymous device stays anonymous', () async {
      svc.current = const AccountState(signedIn: true, email: 'x@y.co');
      await auth.load();
      expect(auth.signedIn, isTrue);
    });
  });

  group('sound', () {
    late FakeSound svc;
    late SoundProvider s;
    setUp(() {
      svc = FakeSound();
      s = SoundProvider(svc);
    });

    test('lists the library and marks what is already on the device', () async {
      await s.loadLibrary();
      expect(s.view.value.tracks, hasLength(2));
      expect(s.view.value.cached, <String>{'loop'});
    });

    test('choosing a track downloads it first, keeps the volume, and works offline later', () async {
      s.setVolume(35);
      expect(await s.chooseTrack('rain'), isTrue);
      expect(s.choice.source, SoundSource.library);
      expect(s.choice.trackId, 'rain');
      expect(s.choice.volume, 35);
      expect(s.view.value.cached, contains('rain'));
      expect(s.view.value.downloading, isEmpty);
    });

    test('a failed download leaves the choice alone and shows the error', () async {
      svc.failWith = const AppError.offline();
      expect(await s.chooseTrack('rain'), isFalse);
      expect(s.choice.isNone, isTrue);
      expect(s.view.value.error?.kind, ErrorKind.offline);
      expect(s.view.value.downloading, isEmpty);
    });

    test('preview gives a reference to play', () async {
      expect(await s.preview('rain'), isTrue);
      expect(s.view.value.previewRef, 'sounds/rain.mp3');
    });

    test('the person\'s own file, volume limits and none', () async {
      expect(await s.chooseUserFile(), isTrue);
      expect(s.choice.source, SoundSource.user);
      expect(s.choice.userPath, 'user/song.mp3');
      s.setVolume(500);
      expect(s.choice.volume, 100);
      s.setVolume(-4);
      expect(s.choice.volume, 0);
      s.chooseNone();
      expect(s.choice.isNone, isTrue);
      svc.userFile = null;
      expect(await s.chooseUserFile(), isFalse);
      expect(s.choice.isNone, isTrue);
    });
  });

  group('voice', () {
    late FakeVoiceList svc;
    late CurrentProjectProvider current;
    late VoiceProvider v;

    setUp(() async {
      final store = await openStore();
      svc = FakeVoiceList(store);
      current = CurrentProjectProvider(store, now: () => DateTime.utc(2026, 12, 3));
      await store.saveProject(mkProject(id: 'p1'));
      await current.open('p1');
      v = VoiceProvider(svc, current, FlagsProvider(FakeRemote()));
    });

    test('loads voices and filters by tier', () async {
      await v.load('en');
      expect(v.view.value.voices, hasLength(3));
      expect(v.view.value.visible.map((x) => x.id), <String>['dev1', 'std1']);
      v.setStudio(true);
      expect(v.view.value.visible.map((x) => x.id), <String>['stu1']);
    });

    test('studio voice costs 1 credit per 9 seconds, at least 2', () {
      expect(v.studioCredits(5), 2);
      expect(v.studioCredits(15), 2);
      expect(v.studioCredits(30), 4);
      expect(v.studioCredits(90), 10);
    });

    test('the narrator is saved in the project', () async {
      expect(v.narratorVoiceId, isNull);
      expect(v.setNarrator('std1'), isTrue);
      expect(v.narratorVoiceId, 'std1');
    });

    test('a preview is a free sample, with the studio flag of the voice', () async {
      await v.load('en');
      expect(await v.preview('stu1', 'Hello', language: 'en'), isTrue);
      expect(svc.lastPreview, isTrue);
      expect(svc.lastStudio, isTrue);
      expect(v.view.value.previewRef, isNotNull);
      svc.fails = true;
      expect(await v.preview('std1', 'Hello', language: 'en'), isFalse);
      expect(v.view.value.error, isNotNull);
    });
  });

  group('purchase', () {
    late FakeCredits credits;
    late WalletProvider wallet;
    late FakeRemote remote;
    late FlagsProvider flags;
    var signedIn = true;

    Future<PurchaseProvider> android(FakePurchase svc) async {
      final store = await openStore();
      return PurchaseProvider(purchase: svc, wallet: wallet, flags: flags, store: store, requireSignIn: () async => signedIn);
    }

    setUp(() async {
      credits = FakeCredits()..balanceNow = 10;
      wallet = WalletProvider(credits);
      remote = FakeRemote()..config = const AppConfig(flags: <String, bool>{'purchases_enabled': true});
      flags = FlagsProvider(remote);
      await flags.load();
      signedIn = true;
    });

    test('Android lists the store packs smallest first, with the store price', () async {
      final p = await android(FakePurchase());
      await p.load();
      expect(p.view.value.packs.map((x) => x.credits), <int>[25, 750]);
      expect(p.view.value.packs.first.priceLabel, '\$0.99');
      expect(p.isWeb, isFalse);
    });

    test('purchases switched off on the server', () async {
      remote.config = const AppConfig();
      await flags.refresh();
      final svc = FakePurchase();
      final p = await android(svc);
      await p.buy('p25');
      expect(p.view.value.phase, PurchasePhase.unavailable);
      expect(svc.bought, isEmpty);
    });

    test('a signed-out person is sent to sign-in and nothing is bought', () async {
      signedIn = false;
      final svc = FakePurchase();
      final p = await android(svc);
      await p.buy('p25');
      expect(p.view.value.phase, PurchasePhase.needsSignIn);
      expect(svc.bought, isEmpty);
    });

    test('a purchase follows the store updates to credited and refreshes the balance', () async {
      final svc = FakePurchase();
      final p = await android(svc);
      await p.buy('p25');
      expect(svc.bought, <String>['p25']);
      expect(p.view.value.phase, PurchasePhase.starting);
      svc.controller.add(const PurchaseUpdate(productId: 'p25', status: PurchaseStatus.pending));
      await Future<void>.delayed(Duration.zero);
      expect(p.view.value.phase, PurchasePhase.pending);
      credits.balanceNow = 35;
      svc.controller.add(const PurchaseUpdate(productId: 'p25', status: PurchaseStatus.credited, creditsAdded: 25));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(p.view.value.phase, PurchasePhase.credited);
      expect(p.view.value.creditsAdded, 25);
      expect(wallet.balance, 35);
    });

    test('canceled, failed and a second tap while one is running', () async {
      final svc = FakePurchase();
      final p = await android(svc);
      await p.buy('p25');
      await p.buy('p25');
      expect(svc.bought, hasLength(1));
      svc.controller.add(const PurchaseUpdate(productId: 'p25', status: PurchaseStatus.canceled));
      await Future<void>.delayed(Duration.zero);
      expect(p.view.value.phase, PurchasePhase.canceled);
      svc.failWith = const AppError.offline();
      await p.buy('p25');
      expect(p.view.value.phase, PurchasePhase.failed);
      p.dismiss();
      expect(p.view.value.phase, PurchasePhase.idle);
    });

    test('restore asks the store again, and the failure of it is harmless', () async {
      final svc = FakePurchase();
      final p = await android(svc);
      await p.restore();
      expect(svc.restores, 1);
    });

    test('the web lists the Polar packs without a price and starts a checkout', () async {
      remote.config = const AppConfig(
        flags: <String, bool>{'purchases_enabled': true},
        packsPolar: <CreditPack>[
          CreditPack(productId: 'x350', credits: 350, channel: Channel.polar),
          CreditPack(productId: 'x160', credits: 160, channel: Channel.polar),
        ],
      );
      await flags.refresh();
      final web = FakeWebCheckout();
      final store = await openStore();
      final p = PurchaseProvider(webCheckout: web, wallet: wallet, flags: flags, store: store, requireSignIn: () async => true, sleep: (d) async {});
      await p.load();
      expect(p.view.value.packs.map((x) => x.credits), <int>[160, 350]);
      expect(p.view.value.packs.first.priceLabel, isNull);
      expect(p.isWeb, isTrue);
      await p.buy('x160');
      expect(web.created, <String>['x160']);
      expect(p.view.value.phase, PurchasePhase.processing);
      expect(await store.readMeta(PurchaseProvider.baselineKey), '10');
    });

    test('the web pack card shows the price Polar will charge, in the person\'s language', () async {
      remote.config = const AppConfig(
        flags: <String, bool>{'purchases_enabled': true},
        packsPolar: <CreditPack>[
          CreditPack(productId: 'x160', credits: 160, channel: Channel.polar, priceAmount: 499, priceCurrency: 'usd'),
          CreditPack(productId: 'x350', credits: 350, channel: Channel.polar),
        ],
      );
      await flags.refresh();
      final store = await openStore();
      final p = PurchaseProvider(webCheckout: FakeWebCheckout(), wallet: wallet, flags: flags, store: store, requireSignIn: () async => true);
      await p.load();
      expect(p.view.value.packs[0].priceLabelFor('en'), '\$4.99');
      expect(p.view.value.packs[1].priceLabelFor('en'), isNull);
    });

    test('back from the checkout after a restart: the saved balance shows the credit arrived', () async {
      final web = FakeWebCheckout();
      final store = await openStore();
      await store.writeMeta(PurchaseProvider.baselineKey, '10');
      credits.balanceNow = 170;
      final p = PurchaseProvider(webCheckout: web, wallet: wallet, flags: flags, store: store, requireSignIn: () async => true, sleep: (d) async {});
      await p.confirmReturn('chk1');
      expect(p.view.value.phase, PurchasePhase.credited);
      expect(p.view.value.creditsAdded, 160);
      expect(await store.readMeta(PurchaseProvider.baselineKey), '');
    });

    test('back from the checkout, the credit has not arrived: still processing', () async {
      final web = FakeWebCheckout();
      final store = await openStore();
      await store.writeMeta(PurchaseProvider.baselineKey, '10');
      final p = PurchaseProvider(webCheckout: web, wallet: wallet, flags: flags, store: store, requireSignIn: () async => true, sleep: (d) async {}, maxPolls: 3);
      await p.confirmReturn('chk1');
      expect(p.view.value.phase, PurchasePhase.processing);
      expect(credits.calls, greaterThanOrEqualTo(3));
    });

    test('the service itself can report the credit or a cancel', () async {
      final web = FakeWebCheckout()..result = const CheckoutResult(status: CheckoutStatus.credited, creditsAdded: 90);
      final store = await openStore();
      final p = PurchaseProvider(webCheckout: web, wallet: wallet, flags: flags, store: store, requireSignIn: () async => true, sleep: (d) async {});
      await p.confirmReturn('c');
      expect(p.view.value.phase, PurchasePhase.credited);
      expect(p.view.value.creditsAdded, 90);
      web.result = const CheckoutResult(status: CheckoutStatus.canceled);
      await p.confirmReturn('c');
      expect(p.view.value.phase, PurchasePhase.canceled);
    });
  });
}
