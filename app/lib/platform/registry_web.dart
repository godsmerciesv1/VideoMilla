import 'package:videomilla/platform/platform_registry.dart';
import 'package:videomilla/platform/shared/assist_adapter.dart';
import 'package:videomilla/platform/shared/auth_adapter.dart';
import 'package:videomilla/platform/shared/clip_generator_worker.dart';
import 'package:videomilla/platform/shared/credits_adapter.dart';
import 'package:videomilla/platform/shared/image_adapter.dart';
import 'package:videomilla/platform/shared/referral_adapter.dart';
import 'package:videomilla/platform/shared/remote_config_adapter.dart';
import 'package:videomilla/platform/shared/report_adapter.dart';
import 'package:videomilla/platform/shared/sound_adapter.dart';
import 'package:videomilla/platform/shared/structure_adapter.dart';
import 'package:videomilla/platform/shared/web_checkout_adapter.dart';
import 'package:videomilla/platform/shared/worker_client.dart';
import 'package:videomilla/platform/web/google_sign_in_web.dart';
import 'package:videomilla/platform/web/indexed_db_backend.dart';
import 'package:videomilla/platform/web/web_file_service.dart';
import 'package:videomilla/platform/web/web_identity.dart';
import 'package:videomilla/platform/web/web_renderer.dart';
import 'package:videomilla/platform/web/web_store_adapter.dart';
import 'package:videomilla/platform/web/web_voice_service.dart';

/// The web service set (blueprint F146). `PurchaseService` (Google Play Billing) is not built here.
PlatformServices build(PlatformDeps deps) {
  final backend = IndexedDbBackend();
  final identity = WebIdentity(baseUrl: deps.apiBase, version: deps.version, backend: backend);
  final client = WorkerClient(baseUrl: deps.apiBase, identity: identity, version: deps.version);
  final store = WebProjectStore(backend: backend);
  final remote = RemoteConfigAdapter(client, store);
  final renderer = WebRenderer(store, backend);

  return PlatformServices(
    platform: 'web',
    client: client,
    identity: identity,
    store: store,
    structure: StructureAdapter(client),
    image: ImageAdapter(client),
    voice: WebVoiceService(client, store, config: () => remote.current),
    clips: ClipGeneratorWorker(client, store),
    render: renderer,
    renderHost: renderer,
    files: WebFileService(store),
    credits: CreditsAdapter(client),
    report: ReportAdapter(client),
    remoteConfig: remote,
    assist: AssistAdapter(client),
    auth: AuthAdapter(
      client,
      identity,
      google: deps.googleClientId.isEmpty ? null : GoogleSignInWeb(clientId: deps.googleClientId),
    ),
    referral: ReferralAdapter(client, siteBase: deps.siteBase),
    sound: SoundAdapter(store, siteBase: deps.siteBase),
    webCheckout: WebCheckoutAdapter(client),
    isStorageDegraded: () => store.degraded,
  );
}
