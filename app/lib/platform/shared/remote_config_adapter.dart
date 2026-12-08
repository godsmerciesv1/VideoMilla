import 'dart:convert';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/remote_config_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// The store key for the last good config.
const String remoteConfigMetaKey = 'remote_config';

/// Implements [RemoteConfigService] over `GET /v1/config` (blueprint F120). The last good answer is kept in
/// the store, so a start with no connection still has prices and flags. Before anything was ever fetched the
/// built-in defaults apply (sign-in and Cartoon Me off).
class RemoteConfigAdapter implements RemoteConfigService {
  RemoteConfigAdapter(this._client, this._store);

  final WorkerClient _client;
  final ProjectStore _store;
  AppConfig _current = AppConfig.defaults;

  @override
  AppConfig get current => _current;

  @override
  Future<AppConfig> fetch() async {
    try {
      final json = await _client.getJson('/config');
      _current = AppConfig.fromJson(json);
      try {
        await _store.writeMeta(remoteConfigMetaKey, jsonEncode(json));
      } on AppError {
        // A failed cache write must not lose a good answer.
      }
      return _current;
    } on AppError catch (e) {
      if (e.kind != ErrorKind.offline || isUpdateRequired(e)) rethrow;
      final cached = await _readCache();
      if (cached == null) return _current;
      _current = cached;
      return _current;
    }
  }

  Future<AppConfig?> _readCache() async {
    try {
      final text = await _store.readMeta(remoteConfigMetaKey);
      if (text == null) return null;
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? AppConfig.fromJson(decoded) : null;
    } on FormatException {
      return null;
    } on AppError {
      return null;
    }
  }
}
