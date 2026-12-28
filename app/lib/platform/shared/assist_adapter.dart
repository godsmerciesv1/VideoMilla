import 'dart:convert';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/services/assist_service.dart';
import 'package:videomilla/platform/shared/wire.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// The Worker's name for each script improvement.
String improvementWire(ScriptImprovement mode) {
  switch (mode) {
    case ScriptImprovement.expand:
      return 'expand';
    case ScriptImprovement.fitLength:
      return 'fit_length';
    case ScriptImprovement.changeTone:
      return 'change_tone';
    case ScriptImprovement.simplify:
      return 'simplify';
  }
}

/// Implements [AssistService] over `POST /v1/assist` (blueprint F118). One route, four kinds.
class AssistAdapter implements AssistService {
  AssistAdapter(this._client);

  final WorkerClient _client;

  Future<Map<String, dynamic>> _call(Map<String, dynamic> body, String key) =>
      _client.postJson('/assist', body, key: key, timeout: WorkerTimeouts.structure);

  @override
  Future<AssistResult<List<IdeaSuggestion>>> ideas(
    Brief brief, {
    required String language,
    required String projectId,
    required String key,
  }) async {
    final json = await _call(
      <String, dynamic>{'kind': 'ideas', 'language': language, 'project_id': projectId, 'brief': briefToWire(brief)},
      key,
    );
    return AssistResult<List<IdeaSuggestion>>(
      value: <IdeaSuggestion>[
        for (final i in readMapList(json['result'])) IdeaSuggestion(title: readString(i['title']), line: readString(i['line'])),
      ],
      charged: readInt(json['charged']),
      freeRemaining: readIntOrNull(json['free_remaining']),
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
    final json = await _call(
      <String, dynamic>{
        'kind': 'script',
        'mode': improvementWire(mode),
        'script': script,
        'language': language,
        'project_id': projectId,
        'target_length_s': ?targetLengthS,
        if (tone != null && tone.trim().isNotEmpty) 'tone': tone.trim(),
      },
      key,
    );
    return _text(json);
  }

  @override
  Future<AssistResult<String>> scriptFromPicture({
    required Uint8List image,
    required String language,
    required String projectId,
    required String key,
    int? targetLengthS,
  }) async {
    final json = await _call(
      <String, dynamic>{
        'kind': 'picture',
        'image': base64Encode(image),
        'language': language,
        'project_id': projectId,
        'target_length_s': ?targetLengthS,
      },
      key,
    );
    return _text(json);
  }

  @override
  Future<AssistResult<CharacterProfile>> buildCharacter(
    String sentence, {
    required String language,
    required StyleId styleId,
    required String projectId,
    required String key,
  }) async {
    final json = await _call(
      <String, dynamic>{
        'kind': 'character',
        'sentence': sentence,
        'language': language,
        'style': styleId.wire,
        'project_id': projectId,
      },
      key,
    );
    return AssistResult<CharacterProfile>(
      value: characterFromWire(readMap(json['result']), fallbackId: key),
      charged: readInt(json['charged']),
      freeRemaining: readIntOrNull(json['free_remaining']),
    );
  }

  @override
  Future<AssistResult<String>> updateSummary({
    required String previousSummary,
    required String episodeScript,
    required String language,
    required String key,
  }) async {
    final json = await _call(
      <String, dynamic>{
        'kind': 'summary',
        'previous_summary': previousSummary,
        'episode_script': episodeScript,
        'language': language,
      },
      key,
    );
    return _text(json);
  }

  AssistResult<String> _text(Map<String, dynamic> json) {
    final text = readString(json['result']);
    if (text.isEmpty) throw const AppError.invalidOutput(detail: 'empty_result');
    return AssistResult<String>(value: text, charged: readInt(json['charged']), freeRemaining: readIntOrNull(json['free_remaining']));
  }
}
