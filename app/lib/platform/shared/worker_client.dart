import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/services/identity_service.dart';

/// Per-route time limits (blueprint Section 17).
abstract final class WorkerTimeouts {
  static const Duration structure = Duration(seconds: 60);
  static const Duration picture = Duration(seconds: 90);
  static const Duration voice = Duration(seconds: 60);
  static const Duration clipSubmit = Duration(seconds: 30);
  static const Duration standard = Duration(seconds: 30);
  static const Duration download = Duration(minutes: 2);
}

/// Waits between automatic retries: 2 s, then 8 s.
Duration retryBackoff(int attempt) => attempt <= 1 ? const Duration(seconds: 2) : const Duration(seconds: 8);

/// The `detail` of the error raised for a 426: the server wants a newer app.
const String updateRequiredDetail = 'update_required';

/// True when [e] means "this app version is too old".
bool isUpdateRequired(AppError e) => e.detail == updateRequiredDetail;

/// Reads the `{error: code}` of a failed response, or an empty string.
String readErrorCode(List<int> body) {
  try {
    final decoded = jsonDecode(utf8.decode(body));
    if (decoded is Map<String, dynamic> && decoded['error'] is String) return decoded['error'] as String;
  } on FormatException {
    // Not JSON: fall through to the status code.
  }
  return '';
}

/// Maps a failed response to an [AppError] (decision D-120). The server's error code is kept in `detail`,
/// so a caller that needs to tell two causes apart (for example `output_flagged` from `moderation_blocked`)
/// can. The code, not only the status, decides: a 422 is not always moderation and a 5xx is not always offline.
AppError mapWorkerError(int status, String code) {
  final detail = code.isEmpty ? status.toString() : code;
  switch (code) {
    case 'moderation_blocked':
    case 'output_flagged':
      return AppError.moderation(detail: code);
    case 'purchase_required':
    case 'insufficient_credits':
    case 'debt':
      return AppError.insufficientCredits(detail: code);
    case 'invalid_code':
      return AppError.badCode(detail: code);
    case 'invalid_output':
      return AppError.invalidOutput(detail: code);
    case 'busy':
    case 'rate_limited':
    case 'daily_limit':
    case 'check_unavailable':
      return AppError.busy(detail: code);
  }
  if (status == 426) return const AppError(ErrorKind.offline, messageKey: 'errorUpdateRequired', detail: updateRequiredDetail);
  if (status == 402) return AppError.insufficientCredits(detail: detail);
  if (status == 422) return AppError.moderation(detail: detail);
  if (status == 429 || status == 503) return AppError.busy(detail: detail);
  if (status == 502) return AppError.invalidOutput(detail: detail);
  if (status >= 500) return AppError.offline(detail: detail);
  return AppError.invalidOutput(retriable: false, detail: detail);
}

/// The single door to the backend (blueprint F113). It adds the device credential and the app version,
/// applies the per-route time limits and the retry rules, and turns every failure into an [AppError].
///
/// 401 rules: a device that never signed in is silently registered again once; a device that was signed in
/// raises `sessionEnded` and never gets a new wallet behind the person's back. A 409 `in_progress` waits and
/// asks again. Offline, timeout and 5xx errors are retried twice with backoff only when the call is safe to
/// repeat (a GET, or a paid call carrying an idempotency key). Request and response bodies are never logged.
class WorkerClient {
  WorkerClient({
    required String baseUrl,
    required this.identity,
    required this.version,
    http.Client? client,
    Future<void> Function(Duration)? sleep,
    this.maxRetries = 2,
    this.inProgressWaits = 6,
  })  : baseUrl = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
        _client = client ?? http.Client(),
        _sleep = sleep ?? Future<void>.delayed;

  final String baseUrl;
  final IdentityService identity;
  final String version;
  final int maxRetries;
  final int inProgressWaits;
  final http.Client _client;
  final Future<void> Function(Duration) _sleep;

  Uri _uri(String path, Map<String, String>? query) {
    if (baseUrl.isEmpty) throw const AppError.offline(detail: 'api_base_missing');
    final uri = Uri.parse('$baseUrl/v1$path');
    return query == null || query.isEmpty ? uri : uri.replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
    Duration timeout = WorkerTimeouts.standard,
    int? retries,
  }) async {
    final res = await _send(() => http.Request('GET', _uri(path, query)), timeout: timeout, retries: retries ?? maxRetries);
    return _decode(res);
  }

  /// A paid call carries [key]; with a key the call is safe to repeat, so it is retried.
  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = WorkerTimeouts.standard,
    String? key,
    int? retries,
  }) async {
    final res = await _send(
      () {
        final r = http.Request('POST', _uri(path, null));
        r.headers['Content-Type'] = 'application/json';
        if (key != null) r.headers['X-Idempotency-Key'] = key;
        r.body = jsonEncode(body);
        return r;
      },
      timeout: timeout,
      retries: retries ?? (key != null ? maxRetries : 0),
    );
    return _decode(res);
  }

  Future<Map<String, dynamic>> deleteJson(String path, {Duration timeout = WorkerTimeouts.standard}) async {
    final res = await _send(() => http.Request('DELETE', _uri(path, null)), timeout: timeout, retries: 0);
    return _decode(res);
  }

  /// A multipart call: text [fields] and binary [files] (field name and bytes).
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required Map<String, String> fields,
    required List<MapEntry<String, Uint8List>> files,
    String? key,
    Duration timeout = WorkerTimeouts.picture,
  }) async {
    final res = await _send(
      () {
        final r = http.MultipartRequest('POST', _uri(path, null));
        if (key != null) r.headers['X-Idempotency-Key'] = key;
        r.fields.addAll(fields);
        for (final f in files) {
          r.files.add(http.MultipartFile.fromBytes(f.key, f.value, filename: '${f.key}.jpg'));
        }
        return r;
      },
      timeout: timeout,
      retries: key != null ? maxRetries : 0,
    );
    return _decode(res);
  }

  /// Downloads a file, resuming with a Range request when the connection drops (blueprint F116, F102).
  /// A lost connection never starts over from byte zero while the server supports ranges.
  Future<Uint8List> downloadBytes(
    String path, {
    Map<String, String>? query,
    Duration timeout = WorkerTimeouts.download,
    void Function(int received, int? total)? onProgress,
  }) async {
    final received = BytesBuilder(copy: false);
    int? total;
    var attempt = 0;
    while (true) {
      try {
        final device = await identity.ensureDevice();
        final req = http.Request('GET', _uri(path, query));
        req.headers['Authorization'] = 'Device ${device.id}.${device.secret}';
        req.headers['X-App-Version'] = version;
        if (received.length > 0) req.headers['Range'] = 'bytes=${received.length}-';
        final streamed = await _client.send(req).timeout(timeout);
        if (streamed.statusCode == 401) {
          await streamed.stream.drain<void>();
          throw const AppError.sessionEnded(detail: 'unauthorized');
        }
        if (streamed.statusCode != 200 && streamed.statusCode != 206) {
          final body = await streamed.stream.toBytes().timeout(timeout);
          throw mapWorkerError(streamed.statusCode, readErrorCode(body));
        }
        if (streamed.statusCode == 200) {
          received.clear(); // the server ignored the range: start again from the beginning
          total = streamed.contentLength;
        } else {
          total = _totalFromContentRange(streamed.headers['content-range']) ?? total;
        }
        await for (final chunk in streamed.stream.timeout(timeout)) {
          received.add(chunk);
          onProgress?.call(received.length, total);
        }
        if (total != null && received.length != total) throw const AppError.invalidOutput(detail: 'incomplete_download');
        return received.takeBytes();
      } on TimeoutException {
        if (attempt >= maxRetries) throw const AppError.offline(detail: 'timeout');
        attempt++;
        await _sleep(retryBackoff(attempt));
      } on http.ClientException {
        if (attempt >= maxRetries) throw const AppError.offline(detail: 'connection');
        attempt++;
        await _sleep(retryBackoff(attempt));
      }
    }
  }

  static int? _totalFromContentRange(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    return slash < 0 ? null : int.tryParse(header.substring(slash + 1));
  }

  Future<http.Response> _send(
    http.BaseRequest Function() build, {
    required Duration timeout,
    required int retries,
  }) async {
    var attempt = 0;
    var inProgress = 0;
    var reregistered = false;
    while (true) {
      try {
        final device = await identity.ensureDevice();
        final req = build();
        req.headers['Authorization'] = 'Device ${device.id}.${device.secret}';
        req.headers['X-App-Version'] = version;
        final res = await _client.send(req).then(http.Response.fromStream).timeout(timeout);
        if (res.statusCode >= 200 && res.statusCode < 300) return res;

        final code = readErrorCode(res.bodyBytes);
        if (res.statusCode == 401) {
          if (await identity.isSignedIn() || reregistered) throw const AppError.sessionEnded(detail: 'unauthorized');
          reregistered = true;
          await identity.clear();
          continue;
        }
        if (res.statusCode == 409 && code == 'in_progress' && inProgress < inProgressWaits) {
          inProgress++;
          await _sleep(const Duration(seconds: 2));
          continue;
        }
        final error = mapWorkerError(res.statusCode, code);
        if (error.kind == ErrorKind.offline && error.retriable && !isUpdateRequired(error) && attempt < retries) {
          attempt++;
          await _sleep(retryBackoff(attempt));
          continue;
        }
        throw error;
      } on TimeoutException {
        if (attempt >= retries) throw const AppError.offline(detail: 'timeout');
        attempt++;
        await _sleep(retryBackoff(attempt));
      } on http.ClientException {
        if (attempt >= retries) throw const AppError.offline(detail: 'connection');
        attempt++;
        await _sleep(retryBackoff(attempt));
      }
    }
  }

  Map<String, dynamic> _decode(http.Response res) {
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Fall through to the error below.
    }
    throw const AppError.invalidOutput(detail: 'bad_json');
  }

  void close() => _client.close();
}
