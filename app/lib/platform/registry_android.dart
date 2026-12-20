import 'package:path_provider/path_provider.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/audio_length.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/platform/android/android_file_service.dart';
import 'package:videomilla/platform/android/android_identity.dart';
import 'package:videomilla/platform/android/android_store_adapter.dart';
import 'package:videomilla/platform/android/android_voice_service.dart';
import 'package:videomilla/platform/android/billing_adapter.dart';
import 'package:videomilla/platform/android/foreground_service.dart';
import 'package:videomilla/platform/android/google_sign_in_android.dart';
import 'package:videomilla/platform/android/native_renderer.dart';
import 'package:videomilla/platform/android/play_store.dart';
import 'package:videomilla/platform/android/render_bridge.dart';
import 'package:videomilla/platform/platform_registry.dart';
import 'package:videomilla/platform/shared/assist_adapter.dart';
import 'package:videomilla/platform/shared/auth_adapter.dart';
import 'package:videomilla/platform/shared/clip_generator_worker.dart';
import 'package:videomilla/platform/shared/cloud_voice_service.dart';
import 'package:videomilla/platform/shared/credits_adapter.dart';
import 'package:videomilla/platform/shared/image_adapter.dart';
import 'package:videomilla/platform/shared/referral_adapter.dart';
import 'package:videomilla/platform/shared/remote_config_adapter.dart';
import 'package:videomilla/platform/shared/report_adapter.dart';
import 'package:videomilla/platform/shared/sound_adapter.dart';
import 'package:videomilla/platform/shared/structure_adapter.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// The Android service set (blueprint F145). `WebCheckoutService` is not built here: the Play app has no code path
/// that can open a web checkout.
PlatformServices build(PlatformDeps deps) {
  final identity = AndroidIdentity(baseUrl: deps.apiBase, version: deps.version);
  final client = WorkerClient(baseUrl: deps.apiBase, identity: identity, version: deps.version);
  final store = AndroidProjectStore();
  final bridge = MethodChannelRenderBridge();
  final remote = RemoteConfigAdapter(client, store);
  final sound = SoundAdapter(store, siteBase: deps.siteBase);
  final host = ForegroundServiceHost(
    bridge,
    texts: () {
      final t = deps.renderNotificationTexts?.call();
      return t == null ? const RenderTexts() : RenderTexts(preparing: t.preparing, rendering: t.rendering);
    },
  );

  final cloudVoice = CloudVoiceService(
    client,
    store,
    config: () => remote.current,
    measureMs: (bytes, mime) async {
      final ms = audioDurationMs(bytes, mime);
      if (ms == null || ms <= 0) throw const AppError.invalidOutput(detail: 'unreadable_audio');
      return ms;
    },
  );

  final renderer = NativeRenderer(
    bridge: bridge,
    host: host,
    mediaPath: store.mediaPath,
    cacheDir: getTemporaryDirectory,
    soundRefFor: (RenderSpec spec) async {
      final s = spec.sound;
      if (s == null || s.source != SoundSource.library || s.trackId == null) return null;
      return sound.cachedPath(s.trackId!);
    },
  );

  return PlatformServices(
    platform: 'android',
    client: client,
    identity: identity,
    store: store,
    structure: StructureAdapter(client),
    image: ImageAdapter(client),
    voice: AndroidVoiceService(tts: FlutterDeviceTts(), cloud: cloudVoice, store: store, tempDir: getTemporaryDirectory),
    clips: ClipGeneratorWorker(client, store),
    render: renderer,
    renderHost: host,
    files: AndroidFileService(store: store, media: store, bridge: bridge, cacheDir: getTemporaryDirectory),
    credits: CreditsAdapter(client),
    report: ReportAdapter(client),
    remoteConfig: remote,
    assist: AssistAdapter(client),
    auth: AuthAdapter(client, identity, google: GoogleSignInAndroid()),
    referral: ReferralAdapter(client, siteBase: deps.siteBase),
    sound: sound,
    purchase: BillingAdapter(client, InAppPlayStore(), packs: () => remote.current.packsPlay),
    isStorageDegraded: () => store.degraded,
  );
}
