import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/json_helpers.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/scene.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/services/structure_service.dart';
import 'package:videomilla/platform/shared/wire.dart';
import 'package:videomilla/platform/shared/worker_client.dart';

/// Implements [StructureService] over `POST /v1/structure` (blueprint F114).
class StructureAdapter implements StructureService {
  StructureAdapter(this._client);

  final WorkerClient _client;

  @override
  Future<StructureResult> structure({
    required String script,
    required String language,
    required StyleId styleId,
    required int targetLengthS,
    required String projectId,
    required String key,
    Brief brief = const Brief(),
    Series? series,
  }) async {
    final json = await _client.postJson(
      '/structure',
      <String, dynamic>{
        'script': script,
        'language': language,
        'style': styleId.wire,
        'target_length_s': targetLengthS,
        'project_id': projectId,
        if (!brief.isEmpty) 'brief': briefToWire(brief),
        if (series != null) 'series': seriesToWire(series),
      },
      key: key,
      timeout: WorkerTimeouts.structure,
    );
    return parseStructure(json);
  }
}

/// Turns the Worker's structure answer into the app's characters, scenes and shots. Shot order runs across
/// scenes. The Worker's camera note is not kept: the shot model has no field for it.
StructureResult parseStructure(Map<String, dynamic> json) {
  final characters = <CharacterProfile>[
    for (final c in readMapList(json['characters'])) characterFromWire(c),
  ];
  final scenes = <Scene>[];
  final shots = <Shot>[];
  final sceneList = readMapList(json['scenes']);
  var order = 0;
  for (var i = 0; i < sceneList.length; i++) {
    final scene = sceneList[i];
    final sceneId = readString(scene['id'], 'scene${i + 1}');
    final shotIds = <String>[];
    for (final s in readMapList(scene['shots'])) {
      final id = readString(s['id'], 'shot${order + 1}');
      shotIds.add(id);
      final english = readString(s['narration_en']);
      shots.add(
        Shot(
          id: id,
          sceneId: sceneId,
          order: order,
          durationMs: (readDouble(s['duration_s'], 5) * 1000).round(),
          visual: readString(s['visual']),
          narration: readString(s['narration']),
          narrationEn: english.isEmpty ? null : english,
          lines: <SpeakerLine>[
            for (final l in readMapList(s['lines']))
              SpeakerLine(characterId: readString(l['character_id']), text: readString(l['text'])),
          ],
          motion: motionKindFromWire(s['motion']),
          characterIds: readStringList(s['character_ids']),
        ),
      );
      order++;
    }
    scenes.add(Scene(id: sceneId, order: i, heading: readString(scene['heading']), shotIds: shotIds));
  }
  return StructureResult(
    characters: characters,
    scenes: scenes,
    shots: shots,
    title: readString(json['title']),
    needsStyleChange: readBool(json['needs_style_change']),
    allowedStyles: <StyleId>[
      for (final s in readStringList(json['allowed_styles'])) styleIdFromWire(s),
    ],
    charged: readInt(json['charged']),
    freeRemaining: readIntOrNull(json['free_remaining']),
  );
}
