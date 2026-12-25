import 'dart:convert';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/platform/shared/wire.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Implements [ImageService] over `POST /v1/image` and `POST /v1/reference/check` (blueprint F115).
/// A picture goes up as multipart: a `meta` JSON field plus up to four reference files, so large pictures
/// are not inflated into text. The Worker writes the final prompt; the app sends only the pieces.
class ImageAdapter implements ImageService {
  ImageAdapter(this._client);

  final WorkerClient _client;

  @override
  Future<Uint8List> generate(ImageRequest request) async {
    final refs = request.references.length > 4 ? request.references.sublist(0, 4) : request.references;
    final meta = <String, dynamic>{
      'style': request.styleId.wire,
      'visual': request.prompt,
      'kind': request.kind == JobKind.portrait ? 'portrait' : 'keyframe',
      'aspect': aspectFromSize(request.width, request.height),
      'project_id': request.projectId,
      'characters': <Map<String, dynamic>>[for (final c in request.characters) characterToWire(c)],
      if (request.selfMode) 'self_mode': true,
    };
    final json = await _client.postMultipart(
      '/image',
      fields: <String, String>{'meta': jsonEncode(meta)},
      files: <MapEntry<String, Uint8List>>[
        for (var i = 0; i < refs.length; i++) MapEntry<String, Uint8List>('ref$i', refs[i]),
      ],
      key: request.key,
      timeout: WorkerTimeouts.picture,
    );
    final image = readString(json['image']);
    if (image.isEmpty) throw const AppError.invalidOutput(detail: 'no_image');
    try {
      return base64Decode(image);
    } on FormatException {
      throw const AppError.invalidOutput(detail: 'bad_image');
    }
  }

  @override
  Future<ReferenceVerdict> checkReference(Uint8List jpeg, {bool selfMode = false}) async {
    final json = await _client.postJson(
      '/reference/check',
      <String, dynamic>{'image': base64Encode(jpeg), 'mode': selfMode ? 'self' : 'reference'},
      timeout: WorkerTimeouts.standard,
      retries: 1,
    );
    return ReferenceVerdict(face: readBool(json['face']), ok: readBool(json['ok']), faceCount: readIntOrNull(json['face_count']), reason: json['reason'] as String?);
  }
}
