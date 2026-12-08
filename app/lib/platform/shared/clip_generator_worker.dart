import 'dart:convert';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/services/clip_service.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Maps the Worker's clip state to the app's. Kept and rejected are decisions the user makes on the device,
/// so the server never sends them.
ClipState clipStateFromWire(String state) {
  switch (state) {
    case 'queued':
      return ClipState.queued;
    case 'running':
      return ClipState.running;
    case 'ready':
      return ClipState.ready;
    case 'failed_retriable':
      return ClipState.failedRetriable;
    default:
      return ClipState.failedTerminal; // failed, failed_terminal, capped
  }
}

/// Implements [ClipGenerator] over the clip routes (blueprint F116). A finished clip is saved through the
/// project store, so the contract never needs a file path (decision D-060).
class ClipGeneratorWorker implements ClipGenerator {
  ClipGeneratorWorker(this._client, this._store);

  final WorkerClient _client;
  final ProjectStore _store;

  @override
  Future<List<ClipJob>> submit(
    List<ClipRequest> requests, {
    required String projectId,
    required AspectOption aspect,
    required String language,
    required int n,
    required int k,
    bool confirmHigh = false,
    bool confirmAll = false,
  }) async {
    final json = await _client.postJson(
      '/clip/submit',
      <String, dynamic>{
        'project_id': projectId,
        'n': n,
        'aspect': aspect.ratio,
        'language': language,
        'confirm_high': confirmHigh,
        'confirm_all': confirmAll,
        'clips': <Map<String, dynamic>>[
          for (final r in requests)
            <String, dynamic>{
              'key': r.key,
              'shot_id': r.shotId,
              'visual': r.prompt,
              'first_frame': base64Encode(r.firstFrame),
              // A talking clip is billed and timed by its audio, so no length is sent with it.
              if (r.lineAudio != null) 'audio': base64Encode(r.lineAudio!) else 'seconds': r.seconds,
            },
        ],
      },
      timeout: WorkerTimeouts.clipSubmit,
      // The clips' own keys make a repeated submit safe (the Worker reports the existing jobs and charges nothing),
      // so the first clip's key lets the client retry a dropped connection.
      key: requests.isEmpty ? null : requests.first.key,
    );
    return <ClipJob>[
      for (final j in readMapList(json['jobs']))
        ClipJob(key: readString(j['key']), shotId: readString(j['shot_id']), credits: readInt(j['credits'])),
    ];
  }

  @override
  Future<List<ClipStatus>> status(List<String> keys) async {
    if (keys.isEmpty) return const <ClipStatus>[];
    final out = <ClipStatus>[];
    // The Worker answers for at most 15 keys at a time.
    for (var i = 0; i < keys.length; i += 15) {
      final batch = keys.sublist(i, i + 15 > keys.length ? keys.length : i + 15);
      final json = await _client.getJson('/clip/status', query: <String, String>{'keys': batch.join(',')});
      for (final c in readMapList(json['clips'])) {
        final state = clipStateFromWire(readString(c['state']));
        final failed = state == ClipState.failedRetriable || state == ClipState.failedTerminal;
        out.add(
          ClipStatus(
            key: readString(c['key']),
            state: state,
            error: failed ? AppError.clipFailed(detail: readStringOrNull(c['error'])) : null,
          ),
        );
      }
    }
    return out;
  }

  @override
  Future<String> download(String key, {required String projectId}) async {
    final bytes = await _client.downloadBytes('/clip/file', query: <String, String>{'key': key});
    return _store.putMedia(projectId, 'clip_$key.mp4', bytes);
  }

  @override
  Future<void> ack(String key) async {
    await _client.postJson('/ack', <String, dynamic>{'key': key}, retries: 2);
  }
}
