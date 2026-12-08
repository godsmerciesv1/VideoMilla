import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/services/identity_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Registers a new anonymous device with `POST /v1/session` (no credential is sent) and returns the
/// credential the server issued. The identity classes (F124, F134) call this from `ensureDevice` when they
/// have nothing stored, because the identity contract promises that `ensureDevice` registers a device.
/// [platform] is `android` or `web`.
Future<Device> registerAnonymousDevice({
  required String baseUrl,
  required String platform,
  required String version,
  http.Client? client,
  Duration timeout = WorkerTimeouts.standard,
}) async {
  if (baseUrl.isEmpty) throw const AppError.offline(detail: 'api_base_missing');
  final root = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
  final c = client ?? http.Client();
  try {
    final res = await c
        .post(
          Uri.parse('$root/v1/session'),
          headers: <String, String>{'Content-Type': 'application/json', 'X-App-Version': version},
          body: jsonEncode(<String, dynamic>{'platform': platform}),
        )
        .timeout(timeout);
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw mapWorkerError(res.statusCode, readErrorCode(res.bodyBytes));
    }
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is Map<String, dynamic>) {
      final id = decoded['deviceId'];
      final secret = decoded['secret'];
      if (id is String && id.isNotEmpty && secret is String && secret.isNotEmpty) return Device(id: id, secret: secret);
    }
    throw const AppError.invalidOutput(detail: 'bad_session');
  } on TimeoutException {
    throw const AppError.offline(detail: 'timeout');
  } on http.ClientException {
    throw const AppError.offline(detail: 'connection');
  } on FormatException {
    throw const AppError.invalidOutput(detail: 'bad_session');
  } finally {
    if (client == null) c.close();
  }
}
