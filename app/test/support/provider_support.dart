import 'dart:async';
import 'dart:typed_data';

import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/app_config.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/scene.dart';
import 'package:videomilla/core/models/series.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/models/voice_option.dart';
import 'package:videomilla/core/services/clip_service.dart';
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/remote_config_service.dart';
import 'package:videomilla/core/services/render_service.dart';
import 'package:videomilla/core/services/structure_service.dart';
import 'package:videomilla/core/services/voice_service.dart';
import 'package:videomilla/platform/shared/backend_project_store.dart';
import 'package:videomilla/platform/shared/kv_backend.dart';


Future<BackendProjectStore> openStore() async {
  final s = BackendProjectStore(MemoryKvBackend());
  await s.open();
  return s;
}

/// Predictable ids: id0, id1, ...
class SeqIds {
  int n = 0;
  String call() => 'id${n++}';
}

Project mkProject({String id = 'p1', StyleId style = StyleId.storybook, AspectOption aspect = AspectOption.portrait, bool locked = false, String title = '', int minute = 0}) =>
    Project(
      id: id,
      title: title,
      createdAt: DateTime.utc(2026, 12, 1, 10, minute),
      updatedAt: DateTime.utc(2026, 12, 1, 10, minute),
      styleId: style,
      aspect: aspect,
      aspectLocked: locked,
    );

Shot mkShot(String id, {int order = 0, String sceneId = 'sc1', String visual = 'a hill', String narration = 'Words.', List<String> characterIds = const <String>[], String? imagePath, bool approved = false, ShotState state = ShotState.pending, MotionKind motion = MotionKind.zoomIn, List<SpeakerLine> lines = const <SpeakerLine>[]}) =>
    Shot(id: id, sceneId: sceneId, order: order, durationMs: 5000, visual: visual, narration: narration, characterIds: characterIds, imagePath: imagePath, approved: approved, state: state, motion: motion, lines: lines);

CharacterProfile mkChar(String id, {String name = 'Mara', AgeBand age = AgeBand.adult, bool approved = false, List<String> portraits = const <String>[]}) =>
    CharacterProfile(id: id, name: name, ageBand: age, approved: approved, portraitPaths: portraits);

List<String> fourPortraits(String project, String char) => <String>[for (var i = 0; i < 4; i++) '$project/portrait_${char}_$i.jpg'];

class FakeStructure implements StructureService {
  final List<Object> replies = <Object>[]; // a StructureResult or an AppError, used in order
  final List<String> keys = <String>[];
  final List<String> languages = <String>[];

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
    keys.add(key);
    languages.add(language);
    final r = replies.removeAt(0);
    if (r is AppError) throw r;
    return r as StructureResult;
  }
}

class FakeImages implements ImageService {
  final List<ImageRequest> requests = <ImageRequest>[];
  Object? failWith;
  Completer<void>? gate;
  ReferenceVerdict verdict = const ReferenceVerdict(face: false, ok: true);
  bool checkFails = false;

  @override
  Future<Uint8List> generate(ImageRequest request) async {
    requests.add(request);
    await gate?.future;
    final f = failWith;
    if (f != null) throw f;
    return Uint8List.fromList(<int>[1, 2, 3]);
  }

  @override
  Future<ReferenceVerdict> checkReference(Uint8List jpeg, {bool selfMode = false}) async {
    if (checkFails) throw const AppError.offline();
    return verdict;
  }
}

class FakeVoice implements VoiceService {
  final List<String> texts = <String>[];
  bool fails = false;
  FakeVoice(this.store);
  final ProjectStore store;

  @override
  Future<List<VoiceOption>> voices(String language) async => const <VoiceOption>[];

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
    if (fails) throw const AppError.busy();
    texts.add(text);
    final ref = await store.putMedia(projectId ?? 'x', 'voice_${texts.length}.wav', Uint8List.fromList(<int>[1, 2, 3]));
    return VoiceFile(path: ref, durationMs: 2400);
  }
}

class FakeClips implements ClipGenerator {
  List<ClipRequest> submitted = <ClipRequest>[];
  Object? submitError;
  final Map<String, ClipStatus> statuses = <String, ClipStatus>{};
  final List<String> acked = <String>[];
  final List<String> downloaded = <String>[];
  int? lastN;
  int? lastK;
  bool? lastConfirmHigh;
  bool? lastConfirmAll;
  final ProjectStore store;
  FakeClips(this.store);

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
    final e = submitError;
    if (e != null) throw e;
    submitted = requests;
    lastN = n;
    lastK = k;
    lastConfirmHigh = confirmHigh;
    lastConfirmAll = confirmAll;
    return <ClipJob>[for (final r in requests) ClipJob(key: r.key, shotId: r.shotId, credits: 10)];
  }

  @override
  Future<List<ClipStatus>> status(List<String> keys) async => <ClipStatus>[for (final k in keys) statuses[k] ?? ClipStatus(key: k, state: ClipState.running)];

  @override
  Future<String> download(String key, {required String projectId}) async {
    downloaded.add(key);
    return store.putMedia(projectId, 'clip_${key.hashCode.abs()}.mp4', Uint8List.fromList(<int>[9, 9]));
  }

  @override
  Future<void> ack(String key) async => acked.add(key);
}

class FakeRemote implements RemoteConfigService {
  AppConfig config = const AppConfig();
  Object? failWith;

  @override
  AppConfig get current => config;

  @override
  Future<AppConfig> fetch() async {
    final f = failWith;
    if (f != null) throw f;
    return config;
  }
}

class FakeFilesOnStore implements FileService {
  FakeFilesOnStore(this.store);
  final ProjectStore store;
  final Map<String, int> sizes = <String, int>{};

  @override
  Future<int> freeBytes() async => 1 << 30;

  @override
  Future<int> projectBytes(String projectId) async => sizes[projectId] ?? 0;

  @override
  Future<String> saveToGallery(String mediaPath) async => 'x.mp4';

  @override
  Future<void> share(String mediaPath, {String? mimeType}) async {}

  @override
  Future<void> deleteProject(String projectId) => store.deleteProject(projectId);

  @override
  Future<String> exportFallback(Project project, List<Shot> shots) async => '${project.id}/export.zip';
}

StructureResult structureResult({List<CharacterProfile> characters = const <CharacterProfile>[], int shots = 3, String title = 'A Title', bool needsStyleChange = false, List<StyleId> allowed = const <StyleId>[], int? freeRemaining = 2, int charged = 0, List<Shot>? shotList}) {
  final list = shotList ?? <Shot>[for (var i = 0; i < shots; i++) mkShot('s$i', order: i, characterIds: characters.isEmpty ? const <String>[] : <String>[characters.first.id])];
  return StructureResult(
    characters: characters,
    scenes: <Scene>[Scene(id: 'sc1', order: 0, heading: 'One', shotIds: <String>[for (final s in list) s.id])],
    shots: list,
    title: title,
    needsStyleChange: needsStyleChange,
    allowedStyles: allowed,
    freeRemaining: freeRemaining,
    charged: charged,
  );
}

/// A 12-word script (a script needs 10 to 450 words).
const String twelveWords = 'The little fox ran across the quiet hill at dawn one morning';
