// ignore_for_file: prefer_initializing_formals, use_super_parameters
import 'dart:convert';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/voice_option.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/voice_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// The id of the implicit standard voice, used when the config lists no voices for a language. The Worker then
/// picks its own default voice, so no `voice` is sent.
const String defaultVoiceId = 'default';

/// Cloud voices through `POST /v1/tts` (blueprint F126; the Android version F135 uses it as its fallback).
/// Voices are listed from the config's `voice_routes`, so adding a voice needs no app release. The length of
/// each file is measured by [measureMs] because only the platform can decode audio.
class CloudVoiceService implements VoiceService {
  CloudVoiceService(
    this._client,
    this._store, {
    required AppConfig Function() config,
    required Future<int> Function(Uint8List bytes, String mime) measureMs,
  })  : _config = config,
        _measureMs = measureMs;

  final WorkerClient _client;
  final ProjectStore _store;
  final AppConfig Function() _config;
  final Future<int> Function(Uint8List bytes, String mime) _measureMs;

  /// The route entry for [language]: the exact language, then its base language, then `default`.
  Map<String, dynamic> _entry(String language) {
    final routes = _config().voiceRoutes;
    final base = language.split('_').first;
    for (final key in <String>[language, base, 'default']) {
      final e = routes[key];
      if (e is Map<String, dynamic>) return e;
    }
    return const <String, dynamic>{};
  }

  @override
  Future<List<VoiceOption>> voices(String language) async {
    final entry = _entry(language);
    final provider = readString(entry['provider'], 'google');
    final lists = readMap(entry['voices']);
    final studioCost = _config().creditCosts['studio_voice_per_9s'] ?? 1;
    final standard = readStringList(lists['standard']);
    final studio = readStringList(lists['studio']);
    return <VoiceOption>[
      for (final id in standard.isEmpty ? const <String>[defaultVoiceId] : standard)
        VoiceOption(id: id, kind: VoiceKind.cloud, language: language, provider: provider),
      for (final id in studio)
        VoiceOption(id: id, kind: VoiceKind.cloud, language: language, provider: provider, studio: true, creditPer9s: studioCost),
    ];
  }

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
  }) async {
    final json = await _client.postJson(
      '/tts',
      <String, dynamic>{
        'text': text,
        'language': language,
        'studio': studio,
        if (voiceId.isNotEmpty && voiceId != defaultVoiceId) 'voice': voiceId,
        if (preview) 'preview': true,
        'charge_seconds': ?chargeSeconds,
        'project_id': ?projectId,
      },
      key: key,
      timeout: WorkerTimeouts.voice,
    );
    final encoded = readString(json['audio']);
    if (encoded.isEmpty) throw const AppError.invalidOutput(detail: 'no_audio');
    final Uint8List bytes;
    try {
      bytes = base64Decode(encoded);
    } on FormatException {
      throw const AppError.invalidOutput(detail: 'bad_audio');
    }
    final mime = readString(json['mime'], 'audio/mpeg');
    final ms = await _measureMs(bytes, mime);
    if (ms <= 0) throw const AppError.invalidOutput(detail: 'unreadable_audio');
    final ext = mime.contains('wav') ? 'wav' : 'mp3';
    final safe = key.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');
    final ref = await _store.putMedia(projectId ?? '_voice', 'voice_$safe.$ext', bytes);
    return VoiceFile(path: ref, durationMs: ms);
  }
}
