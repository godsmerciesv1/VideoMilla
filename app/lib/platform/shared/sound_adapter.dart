import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/sound_choice.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/sound_service.dart';

/// A user's own audio file, picked on the device. It is read here and never uploaded.
class PickedAudio {
  const PickedAudio({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// Opens the system file picker for an audio file. The only place the picker plugin is used.
Future<PickedAudio?> pickAudioFile() async {
  final result = await FilePicker.platform.pickFiles(type: FileType.audio, withData: true);
  final file = result?.files.single;
  final bytes = file?.bytes;
  if (file == null || bytes == null) return null;
  return PickedAudio(name: file.name, bytes: bytes);
}

/// The largest user audio file accepted (a background loop does not need more).
const int maxUserAudioBytes = 25 * 1024 * 1024;

const String _soundsProject = '_sounds';
const String _manifestMetaKey = 'sound_manifest';

/// Implements [SoundService] (blueprint F302). The track list and the tracks come from the website, so the
/// Play app stays small. A track is downloaded the first time it is used and then kept; the list is cached for
/// offline use.
class SoundAdapter implements SoundService {
  SoundAdapter(
    this._store, {
    required this.siteBase,
    http.Client? client,
    Future<PickedAudio?> Function()? pickFile,
    Duration timeout = const Duration(seconds: 30),
  })  : _client = client ?? http.Client(),
        _pickFile = pickFile ?? pickAudioFile,
        _timeout = timeout;

  final ProjectStore _store;
  final String siteBase;
  final http.Client _client;
  final Future<PickedAudio?> Function() _pickFile;
  final Duration _timeout;

  String get _root => siteBase.endsWith('/') ? siteBase.substring(0, siteBase.length - 1) : siteBase;

  @override
  Future<List<SoundTrack>> library() async {
    try {
      final res = await _client.get(Uri.parse('$_root/sounds/manifest.json')).timeout(_timeout);
      if (res.statusCode == 200) {
        final text = utf8.decode(res.bodyBytes);
        final tracks = _parse(text);
        if (tracks.isNotEmpty) {
          try {
            await _store.writeMeta(_manifestMetaKey, text);
          } on AppError {
            // A failed cache write must not hide a good list.
          }
          return tracks;
        }
      }
    } on TimeoutException {
      // Fall back to the cached list.
    } on http.ClientException {
      // Fall back to the cached list.
    } on FormatException {
      // Fall back to the cached list.
    }
    return _cached();
  }

  Future<List<SoundTrack>> _cached() async {
    try {
      final text = await _store.readMeta(_manifestMetaKey);
      return text == null ? const <SoundTrack>[] : _parse(text);
    } on FormatException {
      return const <SoundTrack>[];
    } on AppError {
      return const <SoundTrack>[];
    }
  }

  /// The manifest is a list of tracks, or an object with a `tracks` list.
  List<SoundTrack> _parse(String text) {
    final decoded = jsonDecode(text);
    final list = decoded is List<dynamic> ? decoded : (decoded is Map<String, dynamic> ? decoded['tracks'] : null);
    if (list is! List<dynamic>) return const <SoundTrack>[];
    return <SoundTrack>[
      for (final e in list)
        if (e is Map<String, dynamic>) SoundTrack.fromJson(e),
    ];
  }

  @override
  Future<String> fetchTrack(String id, {void Function(double progress)? onProgress}) async {
    final cached = await cachedPath(id);
    if (cached != null) {
      onProgress?.call(1);
      return cached;
    }
    final tracks = await library();
    final track = tracks.where((t) => t.id == id).firstOrNull;
    if (track == null) throw const AppError.invalidOutput(retriable: false, detail: 'unknown_track');

    final bytes = await _download(Uri.parse('$_root/sounds/${track.file}'), onProgress);
    final ref = await _store.putMedia(_soundsProject, track.file, bytes);
    await _store.writeMeta('sound_ref:$id', ref);
    onProgress?.call(1);
    return ref;
  }

  Future<Uint8List> _download(Uri url, void Function(double progress)? onProgress) async {
    try {
      final streamed = await _client.send(http.Request('GET', url)).timeout(_timeout);
      if (streamed.statusCode != 200) {
        await streamed.stream.drain<void>();
        throw AppError.offline(detail: 'sound_${streamed.statusCode}');
      }
      final total = streamed.contentLength;
      final out = BytesBuilder(copy: false);
      await for (final chunk in streamed.stream.timeout(_timeout)) {
        out.add(chunk);
        if (total != null && total > 0) onProgress?.call(out.length / total);
      }
      return out.takeBytes();
    } on TimeoutException {
      throw const AppError.offline(detail: 'timeout');
    } on http.ClientException {
      throw const AppError.offline(detail: 'connection');
    }
  }

  @override
  Future<String?> cachedPath(String id) async {
    final ref = await _store.readMeta('sound_ref:$id');
    if (ref == null) return null;
    return await _store.readMedia(ref) == null ? null : ref;
  }

  @override
  Future<String?> pickUserFile() async {
    final picked = await _pickFile();
    if (picked == null) return null;
    if (picked.bytes.isEmpty) throw const AppError.invalidOutput(retriable: false, detail: 'empty_audio');
    if (picked.bytes.length > maxUserAudioBytes) throw const AppError.invalidOutput(retriable: false, detail: 'too_large');
    final safe = picked.name.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
    return _store.putMedia(_soundsProject, 'user_$safe', picked.bytes);
  }
}
