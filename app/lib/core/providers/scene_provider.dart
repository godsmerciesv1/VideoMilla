import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/scene.dart';
import 'package:videomilla/core/models/script_input.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/structure_service.dart';

enum AnalyzeOutcome { done, needsStyleChoice, scriptTooShort, scriptTooLong, noProject, failed }

/// The script has children or teenagers but the style is not a cartoon style: the person chooses to switch to a
/// cartoon style (the default) or to keep the style and not show those characters (blueprint Section 5.2).
@immutable
class StyleChoicePrompt {
  const StyleChoicePrompt({required this.allowedStyles, required this.minorCharacterIds});
  final List<StyleId> allowedStyles;
  final List<String> minorCharacterIds;
}

/// What an edit to a shot changes, so the screen can offer the next step (blueprint Section 8).
@immutable
class ShotEdit {
  const ShotEdit({this.narrationChanged = false, this.visualChanged = false, this.hasPicture = false});
  final bool narrationChanged;
  final bool visualChanged;
  final bool hasPicture;

  /// The picture no longer matches the description: offer to make it again (1 credit).
  bool get offerRegenerate => visualChanged && hasPicture;
}

@immutable
class SceneView {
  const SceneView({
    this.scenes = const <Scene>[],
    this.shots = const <Shot>[],
    this.characters = const <CharacterProfile>[],
    this.title = '',
    this.prompt,
    this.freeRemaining,
    this.charged = 0,
    this.analyzing = false,
    this.error,
  });

  final List<Scene> scenes;
  final List<Shot> shots;
  final List<CharacterProfile> characters;
  final String title;
  final StyleChoicePrompt? prompt;

  /// Free analyses and helpers left in this project, when the server has said. Null: not known yet.
  final int? freeRemaining;
  final int charged;
  final bool analyzing;
  final AppError? error;

  List<Shot> shotsOf(String sceneId) => <Shot>[for (final s in shots) if (s.sceneId == sceneId) s];

  SceneView copyWith({
    List<Scene>? scenes,
    List<Shot>? shots,
    List<CharacterProfile>? characters,
    String? title,
    StyleChoicePrompt? prompt,
    bool clearPrompt = false,
    int? freeRemaining,
    int? charged,
    bool? analyzing,
    AppError? error,
    bool clearError = false,
  }) =>
      SceneView(
        scenes: scenes ?? this.scenes,
        shots: shots ?? this.shots,
        characters: characters ?? this.characters,
        title: title ?? this.title,
        prompt: clearPrompt ? null : (prompt ?? this.prompt),
        freeRemaining: freeRemaining ?? this.freeRemaining,
        charged: charged ?? this.charged,
        analyzing: analyzing ?? this.analyzing,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Script analysis and the scene and shot editor (blueprint F152).
class SceneProvider {
  SceneProvider(this._store, this._structure, this._current, {String Function()? newId}) : _newId = newId ?? (() => const Uuid().v4());

  final ProjectStore _store;
  final StructureService _structure;
  final CurrentProjectProvider _current;
  final String Function() _newId;

  static const int minShotMs = 3000;
  static const int maxShotMs = 10000;

  final ValueNotifier<SceneView> view = ValueNotifier<SceneView>(const SceneView());

  String? get _projectId => _current.project?.id;

  /// Word count of a script and whether it is within 10 to 450 words. Text in square brackets is not counted.
  static ({int words, bool tooShort, bool tooLong}) checkScript(String text) {
    final words = ScriptInput(kind: ScriptKind.script, text: text).wordCount;
    return (words: words, tooShort: words < AppConstants.minWords, tooLong: words > AppConstants.maxWords);
  }

  Future<void> load() async {
    final id = _projectId;
    if (id == null) return;
    final scenes = List<Scene>.of(await _store.loadScenes(id))..sort((a, b) => a.order.compareTo(b.order));
    final shots = List<Shot>.of(await _store.loadShots(id))..sort((a, b) => a.order.compareTo(b.order));
    final characters = await _store.loadCharacters(id);
    final free = int.tryParse(await _store.readMeta('free_remaining:$id') ?? '');
    view.value = SceneView(scenes: scenes, shots: shots, characters: characters, freeRemaining: free, title: _current.project?.title ?? '');
  }

  Future<void> reloadCharacters() async {
    final id = _projectId;
    if (id == null) return;
    view.value = view.value.copyWith(characters: await _store.loadCharacters(id));
  }

  // ---- analysis ----

  Future<int> _attempt(String id) async => int.tryParse(await _store.readMeta('analyze_attempt:$id') ?? '') ?? 0;

  Future<void> _bump(String id, int attempt) => _store.writeMeta('analyze_attempt:$id', '${attempt + 1}');

  /// Turns the script into characters, scenes and shots. A failure that can be retried keeps the same request key,
  /// so asking again never charges twice; a finished or refused one moves to a new key.
  Future<AnalyzeOutcome> analyze(String script) async {
    final project = _current.project;
    if (project == null) return AnalyzeOutcome.noProject;
    final check = checkScript(script);
    if (check.tooShort) return AnalyzeOutcome.scriptTooShort;
    if (check.tooLong) return AnalyzeOutcome.scriptTooLong;

    view.value = view.value.copyWith(analyzing: true, clearError: true, clearPrompt: true);
    final attempt = await _attempt(project.id);
    final key = GenerationJob.makeKey(projectId: project.id, shotId: '_', kind: JobKind.structure, attempt: attempt);
    final StructureResult result;
    try {
      result = await _structure.structure(
        script: script,
        language: project.contentLanguage,
        styleId: project.styleId,
        targetLengthS: project.targetLengthS,
        projectId: project.id,
        key: key,
        brief: project.brief,
      );
    } on AppError catch (e) {
      if (!e.retriable) await _bump(project.id, attempt);
      view.value = view.value.copyWith(analyzing: false, error: e);
      return AnalyzeOutcome.failed;
    }
    await _bump(project.id, attempt);

    // A new analysis replaces the shots (their pictures are discarded, blueprint D-3), but a character the person
    // already built and approved is kept: a new character with the same name takes over the existing profile.
    final old = view.value;
    final merged = _mergeCharacters(old.characters, result.characters, result.shots);
    for (final s in old.shots) {
      await _discard(s);
      await _store.deleteShot(project.id, s.id);
    }
    await _store.saveScenes(project.id, result.scenes);
    await _store.saveShots(project.id, merged.shots);
    await _store.saveCharacters(project.id, merged.characters);
    if (result.freeRemaining != null) await _store.writeMeta('free_remaining:${project.id}', '${result.freeRemaining}');

    _current.update((p) => p.copyWith(
          scriptText: script,
          title: p.title.isEmpty && result.title.isNotEmpty ? result.title : p.title,
          sceneIds: <String>[for (final s in result.scenes) s.id],
          characterIds: <String>[for (final c in merged.characters) c.id],
        ));

    final minors = <String>[for (final c in merged.characters) if (c.isMinor) c.id];
    final prompt = result.needsStyleChange ? StyleChoicePrompt(allowedStyles: result.allowedStyles, minorCharacterIds: minors) : null;
    view.value = SceneView(
      scenes: result.scenes,
      shots: merged.shots,
      characters: merged.characters,
      title: _current.project?.title ?? result.title,
      prompt: prompt,
      freeRemaining: result.freeRemaining ?? old.freeRemaining,
      charged: result.charged,
    );
    return prompt == null ? AnalyzeOutcome.done : AnalyzeOutcome.needsStyleChoice;
  }

  ({List<CharacterProfile> characters, List<Shot> shots}) _mergeCharacters(
    List<CharacterProfile> existing,
    List<CharacterProfile> fresh,
    List<Shot> shots,
  ) {
    final byName = <String, CharacterProfile>{for (final c in existing) c.name.trim().toLowerCase(): c};
    final remap = <String, String>{};
    final out = <CharacterProfile>[];
    for (final c in fresh) {
      final match = byName[c.name.trim().toLowerCase()];
      if (match != null) {
        remap[c.id] = match.id;
        out.add(match);
      } else {
        out.add(c);
      }
    }
    if (remap.isEmpty) return (characters: out, shots: shots);
    final fixed = <Shot>[
      for (final s in shots)
        s.copyWith(
          characterIds: <String>[for (final id in s.characterIds) remap[id] ?? id],
          lines: <SpeakerLine>[for (final l in s.lines) SpeakerLine(characterId: remap[l.characterId] ?? l.characterId, text: l.text)],
        ),
    ];
    return (characters: out, shots: fixed);
  }

  Future<void> _discard(Shot s) async {
    for (final ref in <String?>[s.imagePath, s.narrationAudioPath, for (final l in s.lines) l.audioPath]) {
      if (ref == null) continue;
      try {
        await _store.deleteMedia(ref);
      } on Object {
        // A file that cannot be deleted is left; it does not block the new analysis.
      }
    }
  }

  // ---- the style question ----

  /// "Switch to a cartoon style": applies the style and closes the question.
  Future<bool> chooseStyle(StyleId style) async {
    final result = await _current.changeStyle(style);
    if (result != StyleChange.applied) return false;
    view.value = view.value.copyWith(clearPrompt: true);
    return true;
  }

  /// "Keep the style and do not show those characters": they are removed from the shots (they may still be
  /// mentioned), and what they said is spoken by the narrator instead.
  Future<void> hideMinors() async {
    final id = _projectId;
    final prompt = view.value.prompt;
    if (id == null || prompt == null) return;
    final hidden = prompt.minorCharacterIds.toSet();
    final shots = <Shot>[
      for (final s in view.value.shots)
        if (s.characterIds.any(hidden.contains) || s.lines.any((l) => hidden.contains(l.characterId)))
          s.copyWith(
            characterIds: <String>[for (final c in s.characterIds) if (!hidden.contains(c)) c],
            lines: <SpeakerLine>[for (final l in s.lines) if (!hidden.contains(l.characterId)) l],
            narration: <String>[s.narration, for (final l in s.lines) if (hidden.contains(l.characterId)) l.text].where((t) => t.isNotEmpty).join(' '),
            clearNarrationAudio: true,
          )
        else
          s,
    ];
    final characters = <CharacterProfile>[for (final c in view.value.characters) if (!hidden.contains(c.id)) c];
    await _store.saveShots(id, shots);
    await _store.saveCharacters(id, characters);
    _current.update((p) => p.copyWith(characterIds: <String>[for (final c in characters) c.id]));
    view.value = view.value.copyWith(shots: shots, characters: characters, clearPrompt: true);
  }

  // ---- editing ----

  Future<void> _persist() async {
    final id = _projectId;
    if (id == null) return;
    await _store.saveScenes(id, view.value.scenes);
    await _store.saveShots(id, view.value.shots);
    _current.update((p) => p.copyWith(sceneIds: <String>[for (final s in view.value.scenes) s.id]));
  }

  /// Renumbers every shot (scene order, then position in the scene) and refreshes each scene's list.
  void _normalize(List<Scene> scenes, List<Shot> shots) {
    final sorted = List<Scene>.of(scenes)..sort((a, b) => a.order.compareTo(b.order));
    final byScene = <String, List<Shot>>{};
    for (final s in shots) {
      byScene.putIfAbsent(s.sceneId, () => <Shot>[]).add(s);
    }
    final outScenes = <Scene>[];
    final outShots = <Shot>[];
    var n = 0;
    for (var i = 0; i < sorted.length; i++) {
      final list = byScene[sorted[i].id] ?? <Shot>[];
      list.sort((a, b) => a.order.compareTo(b.order));
      outScenes.add(Scene(id: sorted[i].id, order: i, heading: sorted[i].heading, shotIds: <String>[for (final s in list) s.id]));
      for (final s in list) {
        outShots.add(s.copyWith(order: n++));
      }
    }
    view.value = view.value.copyWith(scenes: outScenes, shots: outShots);
  }

  Shot? _shot(String id) {
    for (final s in view.value.shots) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Edits a shot. Changing the narration makes its audio stale (it is made again for free); changing the
  /// description offers a new picture. Returns null when the shot does not exist.
  Future<ShotEdit?> editShot(String id, {String? narration, String? visual, int? durationMs, MotionKind? motion}) async {
    final shot = _shot(id);
    if (shot == null) return null;
    final narrationChanged = narration != null && narration != shot.narration;
    final visualChanged = visual != null && visual.trim().isNotEmpty && visual != shot.visual;
    var next = shot.copyWith(
      narration: narration,
      visual: visualChanged ? visual : null,
      durationMs: durationMs?.clamp(minShotMs, maxShotMs),
      motion: motion,
    );
    if (narrationChanged) {
      if (shot.narrationAudioPath != null) await _discardRef(shot.narrationAudioPath!);
      next = next.copyWith(clearNarrationAudio: true, narrationEn: '');
    }
    view.value = view.value.copyWith(shots: <Shot>[for (final s in view.value.shots) s.id == id ? next : s]);
    await _persist();
    return ShotEdit(narrationChanged: narrationChanged, visualChanged: visualChanged, hasPicture: shot.hasImage);
  }

  Future<void> _discardRef(String ref) async {
    try {
      await _store.deleteMedia(ref);
    } on Object {
      // left behind; harmless
    }
  }

  /// Adds a shot at the end of a scene. Returns null when the project already has the most shots allowed.
  Future<Shot?> addShot({required String sceneId, required String visual, String narration = '', int durationMs = 5000}) async {
    if (view.value.shots.length >= AppConstants.maxShots || !view.value.scenes.any((s) => s.id == sceneId) || visual.trim().isEmpty) return null;
    final raw = _newId();
    final shot = Shot(
      id: 's${raw.length > 8 ? raw.substring(0, 8) : raw}',
      sceneId: sceneId,
      order: 1 << 20, // after everything; renumbered below
      durationMs: durationMs.clamp(minShotMs, maxShotMs),
      visual: visual.trim(),
      narration: narration,
    );
    _normalize(view.value.scenes, <Shot>[...view.value.shots, shot]);
    await _persist();
    return _shot(shot.id);
  }

  /// Deletes a shot. A shot that was already made is not refunded (blueprint D-6).
  Future<bool> deleteShot(String id) async {
    final shot = _shot(id);
    final project = _projectId;
    if (shot == null || project == null) return false;
    await _discard(shot);
    await _store.deleteShot(project, id);
    _normalize(view.value.scenes, <Shot>[for (final s in view.value.shots) if (s.id != id) s]);
    await _persist();
    return true;
  }

  /// Moves a shot to position [toIndex] in the whole list. It joins the scene of the shot before it (or, at the
  /// very start, of the shot after it), so scenes stay in one piece.
  Future<bool> moveShot(String id, int toIndex) async {
    final flat = List<Shot>.of(view.value.shots)..sort((a, b) => a.order.compareTo(b.order));
    final from = flat.indexWhere((s) => s.id == id);
    if (from < 0) return false;
    final moving = flat.removeAt(from);
    final to = toIndex.clamp(0, flat.length);
    final neighbour = to > 0 ? flat[to - 1] : (flat.isNotEmpty ? flat[0] : null);
    final placed = moving.copyWith(sceneId: neighbour?.sceneId ?? moving.sceneId);
    flat.insert(to, placed);
    _normalize(view.value.scenes, <Shot>[for (var i = 0; i < flat.length; i++) flat[i].copyWith(order: i)]);
    await _persist();
    return true;
  }

  Future<Scene> addScene(String heading) async {
    final raw = _newId();
    final scene = Scene(id: 'sc${raw.length > 8 ? raw.substring(0, 8) : raw}', order: view.value.scenes.length, heading: heading);
    view.value = view.value.copyWith(scenes: <Scene>[...view.value.scenes, scene]);
    await _persist();
    return scene;
  }

  Future<void> renameScene(String id, String heading) async {
    view.value = view.value.copyWith(
      scenes: <Scene>[
        for (final s in view.value.scenes) s.id == id ? Scene(id: s.id, order: s.order, heading: heading, shotIds: s.shotIds) : s,
      ],
    );
    await _persist();
  }

  /// Deletes a scene and its shots.
  Future<void> deleteScene(String id) async {
    final project = _projectId;
    if (project == null) return;
    for (final s in view.value.shots.where((s) => s.sceneId == id).toList()) {
      await _discard(s);
      await _store.deleteShot(project, s.id);
    }
    _normalize(
      <Scene>[for (final s in view.value.scenes) if (s.id != id) s],
      <Shot>[for (final s in view.value.shots) if (s.sceneId != id) s],
    );
    await _persist();
  }

  void dispose() => view.dispose();
}
