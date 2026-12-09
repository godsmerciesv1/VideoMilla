// ignore_for_file: prefer_initializing_formals, use_super_parameters
import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/platform/shared/cloud_voice_service.dart';
import 'package:videomilla/platform/shared/worker_client.dart';
import 'package:web/web.dart' as web;

/// Reads how long an audio file is by decoding it with Web Audio. Returns 0 when the browser cannot decode it.
Future<int> decodeDurationMs(Uint8List bytes, String mime) async {
  final context = web.AudioContext();
  try {
    final copy = Uint8List.fromList(bytes); // decodeAudioData takes ownership of the buffer
    final buffer = await context.decodeAudioData(copy.buffer.toJS).toDart;
    return (buffer.duration * 1000).round();
  } on Object {
    return 0;
  } finally {
    unawaited(context.close().toDart);
  }
}

/// Voices on the web are cloud voices only, because a browser's own speech output cannot be captured into a
/// video file (blueprint Section 5.5, F126).
class WebVoiceService extends CloudVoiceService {
  WebVoiceService(WorkerClient client, ProjectStore store, {required AppConfig Function() config})
      : super(client, store, config: config, measureMs: decodeDurationMs);
}
