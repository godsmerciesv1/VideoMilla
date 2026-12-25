// ignore_for_file: prefer_initializing_formals
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/account_state.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/services/auth_service.dart';
import 'package:videomilla/core/services/identity_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Implements [AuthService] over the account routes (blueprint F300). Email and Google sign-in reach the same
/// account and wallet; the device's anonymous wallet is merged by the Worker. The signed-in flag on this device
/// follows the server's answer, so a 401 later can tell "signed out elsewhere" from "never signed in".
class AuthAdapter implements AuthService {
  AuthAdapter(this._client, this._identity, {GoogleIdTokenSource? google}) : _google = google;

  final WorkerClient _client;
  final IdentityService _identity;
  final GoogleIdTokenSource? _google;

  @override
  Future<void> requestEmail({required String email, required String language, String? referralCode}) async {
    await _client.postJson(
      '/auth/email/request',
      <String, dynamic>{
        'email': email.trim(),
        'language': language,
        if (referralCode != null && referralCode.trim().isNotEmpty) 'referral_code': referralCode.trim(),
      },
      retries: 0,
    );
  }

  @override
  Future<AccountState> verifyCode({required String email, required String code}) async =>
      _signedIn(await _client.postJson('/auth/email/verify', <String, dynamic>{'email': email.trim(), 'code': code.trim()}, retries: 0));

  @override
  Future<AccountState> verifyToken(String token) async =>
      _signedIn(await _client.postJson('/auth/email/verify', <String, dynamic>{'token': token}, retries: 0));

  @override
  Future<AccountState> signInWithGoogle() async {
    final source = _google;
    if (source == null) throw const AppError.invalidOutput(retriable: false, detail: 'google_unavailable');
    final idToken = await source.idToken();
    if (idToken == null || idToken.isEmpty) throw const AppError.badCode(detail: 'cancelled');
    return _signedIn(await _client.postJson('/auth/google', <String, dynamic>{'id_token': idToken}, retries: 0));
  }

  Future<AccountState> _signedIn(Map<String, dynamic> json) async {
    await _identity.markSignedIn(true);
    return AccountState.fromJson(json);
  }

  @override
  Future<void> signOut() async {
    await _client.postJson('/auth/signout', <String, dynamic>{}, retries: 0);
    await _identity.markSignedIn(false);
  }

  @override
  Future<void> deleteAccount() async {
    await _client.deleteJson('/me');
    await _identity.clear();
  }

  @override
  Future<AccountState> account() async {
    final json = await _client.getJson('/me');
    final state = readBool(json['signed_in']) ? AccountState.fromJson(json) : const AccountState.anonymous();
    await _identity.markSignedIn(state.signedIn);
    return state;
  }

  @override
  Future<List<SignedInDevice>> devices() async {
    final json = await _client.getJson('/me/devices');
    return <SignedInDevice>[
      for (final d in readMapList(json['devices']))
        SignedInDevice(
          id: readString(d['id']),
          platform: readString(d['platform']),
          // The Worker sends Unix seconds.
          lastSeen: DateTime.fromMillisecondsSinceEpoch(readInt(d['last_seen']) * 1000, isUtc: true),
          isCurrent: readBool(d['current']),
        ),
    ];
  }

  @override
  Future<void> attestAdult() async {
    await _client.postJson('/me/attest-adult', <String, dynamic>{'confirm': true}, retries: 0);
  }

  @override
  Future<void> removeDevice(String id) async {
    await _client.postJson('/me/devices/remove', <String, dynamic>{'device_id': id}, retries: 0);
  }
}
