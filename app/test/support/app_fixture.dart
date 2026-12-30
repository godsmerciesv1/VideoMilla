import 'package:videomilla/app_scope.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/style_preset.dart';
import 'package:videomilla/platform/platform_registry.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

import 'fakes.dart';
import 'p3b_fakes.dart';
import 'provider_support.dart';

/// The whole app over stand-in services, for tests of the router and the app frame.
AppProviders buildTestApp(BackendProjectStore store, {bool Function()? degraded, FakeHost? host}) {
  final voice = FakeVoice(store);
  return AppScope.create(AppScopeDeps(
    services: PlatformServices(
      platform: 'android',
      client: WorkerClient(baseUrl: 'https://api.test', identity: FakeIdentity(), version: '1.0.0'),
      identity: FakeIdentity(),
      store: store,
      structure: FakeStructure(),
      image: FakeImages(),
      voice: voice,
      clips: FakeClips(store),
      render: FakeRender(),
      renderHost: host ?? FakeHost(),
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
      isStorageDegraded: degraded ?? () => false,
    ),
    siteBase: 'https://site.test',
    styles: (id) async => StylePreset(id: id, name: 'x', styleText: 'x'),
    fetchText: (u) async => '[]',
    prepareReference: (b) async => b,
  ));
}
