import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/referral_state.dart';
import 'package:videomilla/core/services/referral_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Implements [ReferralService] (blueprint F301): `GET /v1/referral`, `POST /v1/referral/apply`.
class ReferralAdapter implements ReferralService {
  ReferralAdapter(this._client, {required this.siteBase});

  final WorkerClient _client;

  /// The website's home address. The share text links only there, never to a purchase page.
  final String siteBase;

  @override
  Future<ReferralState> summary() async => ReferralState.fromJson(await _client.getJson('/referral'));

  @override
  Future<void> apply(String code) async {
    await _client.postJson('/referral/apply', <String, dynamic>{'code': code.trim()}, retries: 0);
  }

  /// Neutral text with the person's code. English here; the share sheet may wrap it in a localized sentence.
  @override
  Future<String> shareText() async {
    final code = (await summary()).code;
    if (code == null || code.isEmpty) throw const AppError.sessionEnded(detail: 'not_signed_in');
    return 'Turn a sentence into a video with VideoMilla. Use my code $code when you sign up. $siteBase';
  }
}
