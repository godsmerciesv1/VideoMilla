import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/core/services/auth_service.dart';
import 'package:videomilla/core/services/clip_service.dart';
import 'package:videomilla/core/services/credits_service.dart';
import 'package:videomilla/core/services/identity_service.dart';
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/purchase_service.dart';
import 'package:videomilla/core/services/referral_service.dart';
import 'package:videomilla/core/services/remote_config_service.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/core/services/report_service.dart';
import 'package:videomilla/core/services/sound_service.dart';
import 'package:videomilla/core/services/structure_service.dart';
import 'package:videomilla/core/services/voice_service.dart';
import 'package:videomilla/core/services/web_checkout_service.dart';
import 'package:videomilla/platform/registry_android.dart' if (dart.library.js_interop) 'package:videomilla/platform/registry_web.dart' as impl;
import 'package:videomilla/platform/shared/worker_client.dart';

/// What the registry needs from the outside: the build-time addresses and the app version.
class PlatformDeps {
  const PlatformDeps({
    required this.apiBase,
    required this.siteBase,
    required this.version,
    this.googleClientId = '',
    this.renderNotificationTexts,
  });

  final String apiBase;
  final String siteBase;
  final String version;

  /// The Google OAuth client id for sign-in (the web app needs it; empty until the Google Cloud project exists).
  final String googleClientId;

  /// The words of the Android render notification in the current language (the app wires its localized strings
  /// here). English when unset. Ignored on the web.
  final ({String preparing, String rendering}) Function()? renderNotificationTexts;
}

/// Every service the app uses, built for one platform (blueprint F144). Screens and providers see only the
/// contracts. Anti-steering is structural: exactly one of [purchase] and [webCheckout] is set. The Play app has
/// no web checkout object at all, so no code path in it can open one.
class PlatformServices {
  const PlatformServices({
    required this.platform,
    required this.client,
    required this.identity,
    required this.store,
    required this.structure,
    required this.image,
    required this.voice,
    required this.clips,
    required this.render,
    required this.renderHost,
    required this.files,
    required this.credits,
    required this.report,
    required this.remoteConfig,
    required this.assist,
    required this.auth,
    required this.referral,
    required this.sound,
    required this.isStorageDegraded,
    this.purchase,
    this.webCheckout,
  });

  /// `android` or `web`.
  final String platform;
  final WorkerClient client;
  final IdentityService identity;
  final ProjectStore store;
  final StructureService structure;
  final ImageService image;
  final VoiceService voice;
  final ClipGenerator clips;
  final RenderService render;
  final RenderHost renderHost;
  final FileService files;
  final CreditsService credits;
  final ReportService report;
  final RemoteConfigService remoteConfig;
  final AssistService assist;
  final AuthService auth;
  final ReferralService referral;
  final SoundService sound;

  /// Google Play Billing (Android only).
  final PurchaseService? purchase;

  /// Polar checkout (web only).
  final WebCheckoutService? webCheckout;

  /// True when the store fell back to memory, so the app shows its warning banner.
  final bool Function() isStorageDegraded;
}

/// Builds the service set for the platform the app was compiled for. The conditional import above means no
/// web-only import reaches the Android build and the reverse.
PlatformServices createPlatformServices(PlatformDeps deps) => impl.build(deps);
