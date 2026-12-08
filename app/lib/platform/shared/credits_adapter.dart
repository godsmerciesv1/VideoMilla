import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/wallet_state.dart';
import 'package:videomilla/core/services/credits_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Implements [CreditsService] (blueprint F117): `GET /v1/balance`, `GET /v1/config`, `GET /v1/me/export`.
class CreditsAdapter implements CreditsService {
  CreditsAdapter(this._client);

  final WorkerClient _client;

  @override
  Future<WalletState> balance() async => WalletState.fromJson(await _client.getJson('/balance'));

  @override
  Future<AppConfig> config() async => AppConfig.fromJson(await _client.getJson('/config'));

  @override
  Future<Map<String, dynamic>> exportData() => _client.getJson('/me/export');
}
