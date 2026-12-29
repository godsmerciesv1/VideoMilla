import 'dart:async';
import 'dart:typed_data';

import 'package:videomilla/core/models/account_state.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/referral_state.dart';
import 'package:videomilla/core/models/render_spec.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/models/voice_option.dart';
import 'package:videomilla/core/models/wallet_state.dart';
import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/core/services/auth_service.dart';
import 'package:videomilla/core/services/credits_service.dart';
import 'package:videomilla/core/services/purchase_service.dart';
import 'package:videomilla/core/services/referral_service.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/core/services/report_service.dart';
import 'package:videomilla/core/services/sound_service.dart';
import 'package:videomilla/core/services/voice_service.dart';
import 'package:videomilla/core/services/web_checkout_service.dart';

import 'provider_support.dart';

class FakeCredits implements CreditsService {
  int balanceNow = 0;
  int calls = 0;
  Object? failWith;
  Completer<void>? gate;

  @override
  Future<WalletState> balance() async {
    calls++;
    await gate?.future;
    final f = failWith;
    if (f != null) throw f;
    return WalletState(balance: balanceNow, everPurchased: true);
  }

  @override
  Future<AppConfig> config() async => const AppConfig();

  @override
  Future<Map<String, dynamic>> exportData() async => <String, dynamic>{};
}

class FakeReport implements ReportService {
  final List<(String, String)> sent = <(String, String)>[];
  Object? failWith;
  Completer<void>? gate;

  @override
  Future<void> submit(String kind, String ref) async {
    await gate?.future;
    final f = failWith;
    if (f != null) throw f;
    sent.add((kind, ref));
  }
}

class FakeAssist implements AssistService {
  final List<Uint8List> pictures = <Uint8List>[];

  @override
  Future<AssistResult<String>> scriptFromPicture({required Uint8List image, required String language, required String projectId, required String key, int? targetLengthS}) async {
    _check(key);
    pictures.add(image);
    return AssistResult<String>(value: 'A script about the picture.', charged: charged, freeRemaining: freeRemaining);
  }

  Object? failWith;
  int freeRemaining = 2;
  int charged = 0;
  final List<String> keys = <String>[];
  String summary = 'New summary.';

  void _check(String key) {
    keys.add(key);
    final f = failWith;
    if (f != null) throw f;
  }

  @override
  Future<AssistResult<List<IdeaSuggestion>>> ideas(Brief brief, {required String language, required String projectId, required String key}) async {
    _check(key);
    return AssistResult<List<IdeaSuggestion>>(
      value: <IdeaSuggestion>[for (var i = 0; i < 5; i++) IdeaSuggestion(title: 'T$i', line: 'L$i')],
      charged: charged,
      freeRemaining: freeRemaining,
    );
  }

  @override
  Future<AssistResult<String>> improveScript({
    required String script,
    required ScriptImprovement mode,
    required String language,
    required String projectId,
    required String key,
    int? targetLengthS,
    String? tone,
  }) async {
    _check(key);
    return AssistResult<String>(value: 'Better: $script', charged: charged, freeRemaining: freeRemaining);
  }

  @override
  Future<AssistResult<CharacterProfile>> buildCharacter(String sentence, {required String language, required StyleId styleId, required String projectId, required String key}) async {
    _check(key);
    return AssistResult<CharacterProfile>(
      value: const CharacterProfile(id: 'c', name: 'Built', ageBand: AgeBand.adult),
      charged: charged,
      freeRemaining: freeRemaining,
    );
  }

  @override
  Future<AssistResult<String>> updateSummary({required String previousSummary, required String episodeScript, required String language, required String key}) async {
    _check(key);
    return AssistResult<String>(value: summary);
  }
}

class FakeReferral implements ReferralService {
  ReferralState state = const ReferralState(code: 'ABCD2345');
  final List<String> applied = <String>[];
  Object? failWith;
  int summaryCalls = 0;

  @override
  Future<ReferralState> summary() async {
    summaryCalls++;
    return state;
  }

  @override
  Future<void> apply(String code) async {
    final f = failWith;
    if (f != null) throw f;
    applied.add(code);
  }

  @override
  Future<String> shareText() async => 'Try VideoMilla. Code ABCD2345';
}

class FakeAuth implements AuthService {
  final List<String> tokens = <String>[];

  bool attested = false;

  @override
  Future<void> attestAdult() async {
    _check();
    attested = true;
  }

  AccountState current = const AccountState.anonymous();
  final List<String> emails = <String>[];
  final List<String> codes = <String>[];
  Object? failWith;
  bool signedOut = false;
  bool deleted = false;
  List<SignedInDevice> deviceList = <SignedInDevice>[];
  final List<String> removed = <String>[];

  AccountState get _in => const AccountState(signedIn: true, email: 'a@b.co', method: AuthMethod.email, deviceCount: 1);

  void _check() {
    final f = failWith;
    if (f != null) throw f;
  }

  @override
  Future<void> requestEmail({required String email, required String language, String? referralCode}) async {
    _check();
    emails.add(email);
  }

  @override
  Future<AccountState> verifyCode({required String email, required String code}) async {
    _check();
    codes.add(code);
    return current = _in;
  }

  @override
  Future<AccountState> verifyToken(String token) async {
    _check();
    tokens.add(token);
    return current = _in;
  }

  @override
  Future<AccountState> signInWithGoogle() async {
    _check();
    return current = _in.copyWith(method: AuthMethod.google);
  }

  @override
  Future<void> signOut() async {
    _check();
    signedOut = true;
    current = const AccountState.anonymous();
  }

  @override
  Future<void> deleteAccount() async {
    _check();
    deleted = true;
    current = const AccountState.anonymous();
  }

  @override
  Future<AccountState> account() async => current;

  @override
  Future<List<SignedInDevice>> devices() async => deviceList;

  @override
  Future<void> removeDevice(String id) async {
    removed.add(id);
    deviceList = <SignedInDevice>[for (final d in deviceList) if (d.id != id) d];
  }
}

class FakeSound implements SoundService {
  final List<SoundTrack> tracks = <SoundTrack>[
    const SoundTrack(id: 'rain', title: 'Rain', file: 'rain.mp3', kind: 'ambient', seconds: 60),
    const SoundTrack(id: 'loop', title: 'Loop', file: 'loop.mp3', seconds: 40),
  ];
  final Set<String> cachedIds = <String>{'loop'};
  Object? failWith;
  String? userFile = 'user/song.mp3';

  @override
  Future<List<SoundTrack>> library() async => tracks;

  @override
  Future<String> fetchTrack(String id, {void Function(double progress)? onProgress}) async {
    final f = failWith;
    if (f != null) throw f;
    onProgress?.call(0.5);
    onProgress?.call(1);
    cachedIds.add(id);
    return 'sounds/$id.mp3';
  }

  @override
  Future<String?> cachedPath(String id) async => cachedIds.contains(id) ? 'sounds/$id.mp3' : null;

  @override
  Future<String?> pickUserFile() async => userFile;
}

class FakePurchase implements PurchaseService {
  final StreamController<PurchaseUpdate> controller = StreamController<PurchaseUpdate>.broadcast();
  final List<String> bought = <String>[];
  int restores = 0;
  Object? failWith;

  @override
  Future<List<PurchaseProduct>> products() async => const <PurchaseProduct>[
        PurchaseProduct(productId: 'p750', credits: 750, priceLabel: '\$19.99'),
        PurchaseProduct(productId: 'p25', credits: 25, priceLabel: '\$0.99'),
      ];

  @override
  Future<void> purchase(String productId) async {
    final f = failWith;
    if (f != null) throw f;
    bought.add(productId);
  }

  @override
  Future<void> restore() async => restores++;

  @override
  Stream<PurchaseUpdate> get updates => controller.stream;
}

class FakeWebCheckout implements WebCheckoutService {
  final List<String> created = <String>[];
  CheckoutResult result = const CheckoutResult(status: CheckoutStatus.failed);

  @override
  Future<Uri> createCheckout(String productId) async {
    created.add(productId);
    return Uri.parse('https://pay.test/c/1');
  }

  @override
  Future<CheckoutResult> confirm(String checkoutId) async => result;
}

class FakeRender implements RenderService {
  RenderSupport support = RenderSupport.supported;
  Object? failWith;
  RenderSpec? lastSpec;
  String? lastProjectId;
  int cancels = 0;
  Completer<void>? gate;

  @override
  Future<RenderSupport> probe() async => support;

  @override
  Future<RenderResult> render(RenderSpec spec, {required String projectId, void Function(RenderProgress progress)? onProgress, int resumeFrom = 0}) async {
    lastSpec = spec;
    lastProjectId = projectId;
    onProgress?.call(const RenderProgress(fraction: 0.5, segmentsDone: 1));
    await gate?.future;
    final f = failWith;
    if (f != null) throw f;
    return RenderResult(path: '$projectId/final.mp4', durationMs: spec.totalMs);
  }

  @override
  Future<void> cancel() async => cancels++;
}

class FakeHost implements RenderHost {
  int sentAway = 0;

  @override
  Future<void> moveToBackground() async => sentAway++;

  int kept = 0;
  int released = 0;
  final StreamController<void> timeoutController = StreamController<void>.broadcast();

  @override
  Future<void> keepAlive() async => kept++;

  @override
  Future<void> release() async => released++;

  @override
  Stream<void> get timeouts => timeoutController.stream;
}

List<VoiceOption> sampleVoices() => const <VoiceOption>[
      VoiceOption(id: 'dev1', kind: VoiceKind.device, language: 'en', toneLabel: 'warm'),
      VoiceOption(id: 'std1', kind: VoiceKind.cloud, language: 'en', toneLabel: 'bright'),
      VoiceOption(id: 'stu1', kind: VoiceKind.cloud, language: 'en', toneLabel: 'deep', studio: true, creditPer9s: 1),
    ];

/// A voice service that lists voices and records how a preview was asked for.
class FakeVoiceList extends FakeVoice {
  FakeVoiceList(super.store);
  bool? lastPreview;
  bool? lastStudio;

  @override
  Future<List<VoiceOption>> voices(String language) async => sampleVoices();

  @override
  Future<VoiceFile> synthesize({
    required String text,
    required String voiceId,
    required String language,
    required bool studio,
    required String key,
    bool preview = false,
    int? chargeSeconds,
    String? projectId,
  }) {
    lastPreview = preview;
    lastStudio = studio;
    return super.synthesize(text: text, voiceId: voiceId, language: language, studio: studio, key: key, preview: preview, chargeSeconds: chargeSeconds, projectId: projectId);
  }
}
