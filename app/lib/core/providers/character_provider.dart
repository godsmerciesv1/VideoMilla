import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/config/app_constants.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/logic/job_queue.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/generation_job.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/providers/async_lock.dart';
import 'package:videomilla/core/providers/current_project_provider.dart';
import 'package:videomilla/core/providers/job_attempts.dart';
import 'package:videomilla/core/services/image_service.dart';
import 'package:videomilla/core/services/project_store.dart';

/// A starting point for a character (blueprint Section 5.4). The Child template is cartoon-only.
@immutable
class CharacterTemplate {
  const CharacterTemplate({
    required this.id,
    required this.name,
    this.ageBand = AgeBand.adult,
    this.build = '',
    this.hair = '',
    this.outfit = '',
    this.signature = '',
    this.expressions = const <String>[],
    this.cartoonOnly = false,
  });

  final String id;
  final String name;
  final AgeBand ageBand;
  final String build;
  final String hair;
  final String outfit;
  final String signature;
  final List<String> expressions;
  final bool cartoonOnly;
}

/// Reads `character_templates.json`: `{"templates":[{"id","name","ageBand","build","hair","outfit","signature",
/// "expressions":[],"cartoonOnly"}]}`. A template without an id or a name is skipped.
List<CharacterTemplate> parseTemplates(String json) {
  final root = jsonDecode(json);
  final list = root is Map<String, dynamic> ? root['templates'] : root;
  if (list is! List<dynamic>) return const <CharacterTemplate>[];
  final out = <CharacterTemplate>[];
  for (final t in list) {
    if (t is! Map<String, dynamic>) continue;
    final id = t['id'];
    final name = t['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) continue;
    String s(Object? v) => v is String ? v : '';
    out.add(CharacterTemplate(
      id: id,
      name: name,
      ageBand: AgeBand.values.firstWhere((a) => a.name == t['ageBand'], orElse: () => AgeBand.adult),
      build: s(t['build']),
      hair: s(t['hair']),
      outfit: s(t['outfit']),
      signature: s(t['signature']),
      expressions: t['expressions'] is List<dynamic> ? <String>[for (final e in t['expressions'] as List<dynamic>) if (e is String) e] : const <String>[],
      cartoonOnly: t['cartoonOnly'] == true,
    ));
  }
  return out;
}

/// The four portraits of a sheet (blueprint Section 5.4): the words the Worker turns into the final prompt.
const List<String> portraitPrompts = <String>[
  'front view portrait, neutral expression, plain background',
  'three-quarter view portrait, gentle smile, plain background',
  'side profile portrait, thoughtful expression, plain background',
  'half-body portrait, surprised expression, plain background',
];

/// Where a character's four portraits stand.
@immutable
class SheetState {
  const SheetState({this.pending = const <int>{}, this.failed = const <int, AppError>{}});

  /// Portrait numbers (0 to 3) that are waiting or being made.
  final Set<int> pending;

  /// Portraits that failed, with why. A failed portrait is refunded and can be made again on its own.
  final Map<int, AppError> failed;

  bool get busy => pending.isNotEmpty;
}

@immutable
class CharacterView {
  const CharacterView({this.characters = const <CharacterProfile>[], this.templates = const <CharacterTemplate>[], this.sheets = const <String, SheetState>{}, this.error});

  final List<CharacterProfile> characters;
  final List<CharacterTemplate> templates;
  final Map<String, SheetState> sheets;
  final AppError? error;

  CharacterView copyWith({List<CharacterProfile>? characters, List<CharacterTemplate>? templates, Map<String, SheetState>? sheets, AppError? error, bool clearError = false}) =>
      CharacterView(
        characters: characters ?? this.characters,
        templates: templates ?? this.templates,
        sheets: sheets ?? this.sheets,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Characters, templates and four-portrait sheets (blueprint F153).
class CharacterProvider {
  CharacterProvider(this._store, this._images, this._queue, this._current, {String Function()? newId})
      : _attempts = JobAttempts(_store),
        _newId = newId ?? (() => const Uuid().v4()) {
    _sub = _queue.updates.listen(_onJobs);
  }

  final ProjectStore _store;
  final ImageService _images;
  final JobQueue _queue;
  final CurrentProjectProvider _current;
  final JobAttempts _attempts;
  final String Function() _newId;
  StreamSubscription<List<GenerationJob>>? _sub;
  final AsyncLock _lock = AsyncLock();

  final ValueNotifier<CharacterView> view = ValueNotifier<CharacterView>(const CharacterView());

  static const int portraitCount = 4;

  String? get _projectId => _current.project?.id;

  void setTemplates(List<CharacterTemplate> templates) => view.value = view.value.copyWith(templates: templates);

  /// Templates that fit the project's style: the Child template only in the four cartoon styles.
  List<CharacterTemplate> templatesFor(StyleId style) => <CharacterTemplate>[for (final t in view.value.templates) if (!t.cartoonOnly || style.isCartoon) t];

  Future<void> load() async {
    final id = _projectId;
    if (id == null) return;
    view.value = view.value.copyWith(characters: await _store.loadCharacters(id));
    _onJobs(_queue.jobs);
  }

  CharacterProfile? byId(String id) {
    for (final c in view.value.characters) {
      if (c.id == id) return c;
    }
    return null;
  }

  static bool hasSheet(CharacterProfile c) => c.portraitPaths.length == portraitCount && c.portraitPaths.every((p) => p.isNotEmpty);

  /// Every listed character has an approved sheet (pictures cannot be made before this, blueprint T-CHR-07).
  bool castApproved(Iterable<String> ids) {
    for (final id in ids) {
      final c = byId(id);
      if (c == null || !c.approved || !hasSheet(c)) return false;
    }
    return true;
  }

  Future<void> _save(List<CharacterProfile> list) async {
    final id = _projectId;
    if (id == null) return;
    view.value = view.value.copyWith(characters: list);
    await _store.saveCharacters(id, list);
    _current.update((p) => p.copyWith(characterIds: <String>[for (final c in list) c.id]));
  }

  bool _allowed(AgeBand age) {
    final style = _current.project?.styleId;
    return style == null || !age.isMinor || style.isCartoon;
  }

  /// Adds a character from a template (or from nothing). Null when the project has the most characters allowed or
  /// the age does not fit the style (children and teenagers only in the cartoon styles).
  Future<CharacterProfile?> add({String? templateId, String? name, AgeBand? ageBand}) async {
    if (view.value.characters.length >= AppConstants.maxCharacters) return null;
    CharacterTemplate? t;
    for (final x in view.value.templates) {
      if (x.id == templateId) t = x;
    }
    final age = ageBand ?? t?.ageBand ?? AgeBand.adult;
    if (!_allowed(age) || (t != null && t.cartoonOnly && !(_current.project?.styleId.isCartoon ?? true))) return null;
    final raw = _newId();
    final c = CharacterProfile(
      id: 'c${raw.length > 8 ? raw.substring(0, 8) : raw}',
      name: name ?? t?.name ?? '',
      ageBand: age,
      build: t?.build ?? '',
      hair: t?.hair ?? '',
      outfit: t?.outfit ?? '',
      signature: t?.signature ?? '',
      expressions: t?.expressions ?? const <String>[],
      templateId: t?.id,
    );
    await _save(<CharacterProfile>[...view.value.characters, c]);
    return c;
  }

  /// Edits a profile. Changing how the character looks makes the approved sheet out of date, so approval is
  /// withdrawn (the portraits stay until they are made again). Returns false for an age that does not fit the style.
  Future<bool> update(String id, {String? name, AgeBand? ageBand, String? build, String? hair, String? skinTone, String? outfit, String? signature, List<String>? expressions}) async {
    final c = byId(id);
    if (c == null) return false;
    if (ageBand != null && !_allowed(ageBand)) return false;
    if (ageBand != null && ageBand.isMinor && c.templateId == selfTemplateId) return false;
    final looks = (ageBand != null && ageBand != c.ageBand) ||
        (build != null && build != c.build) ||
        (hair != null && hair != c.hair) ||
        (skinTone != null && skinTone != c.skinTone) ||
        (outfit != null && outfit != c.outfit) ||
        (signature != null && signature != c.signature);
    final next = c.copyWith(
      name: name,
      ageBand: ageBand,
      build: build,
      hair: hair,
      skinTone: skinTone,
      outfit: outfit,
      signature: signature,
      expressions: expressions,
      approved: looks ? false : null,
    );
    await _save(<CharacterProfile>[for (final x in view.value.characters) x.id == id ? next : x]);
    return true;
  }

  /// Swaps the template after a sheet exists: the sheet and its approval are reset (blueprint D-5), 4 credits to
  /// make it again. Pictures already made keep their image until they are made again.
  Future<bool> swapTemplate(String id, String templateId) async {
    final c = byId(id);
    CharacterTemplate? t;
    for (final x in view.value.templates) {
      if (x.id == templateId) t = x;
    }
    if (c == null || t == null || !_allowed(t.ageBand) || (t.cartoonOnly && !(_current.project?.styleId.isCartoon ?? true))) return false;
    for (final p in c.portraitPaths) {
      if (p.isNotEmpty) await _deleteRef(p);
    }
    final next = CharacterProfile(
      id: c.id,
      name: c.name.isEmpty ? t.name : c.name,
      ageBand: t.ageBand,
      build: t.build,
      hair: t.hair,
      skinTone: c.skinTone,
      outfit: t.outfit,
      signature: t.signature,
      expressions: t.expressions,
      voiceId: c.voiceId,
      templateId: t.id,
      referencePaths: c.referencePaths,
    );
    await _save(<CharacterProfile>[for (final x in view.value.characters) x.id == id ? next : x]);
    return true;
  }

  Future<void> _deleteRef(String ref) async {
    try {
      await _store.deleteMedia(ref);
    } on Object {
      // left behind; harmless
    }
  }

  Future<void> assignVoice(String id, String voiceId) async {
    final c = byId(id);
    if (c == null) return;
    await _save(<CharacterProfile>[for (final x in view.value.characters) x.id == id ? x.copyWith(voiceId: voiceId) : x]);
  }

  Future<void> setNarratorVoice(String voiceId) async => _current.update((p) => p.copyWith(narratorVoiceId: voiceId));

  Future<void> setReferences(String id, List<String> refs) async {
    final c = byId(id);
    if (c == null) return;
    await _save(<CharacterProfile>[for (final x in view.value.characters) x.id == id ? x.copyWith(referencePaths: refs.take(4).toList()) : x]);
  }

  Future<void> remove(String id) async {
    final c = byId(id);
    if (c == null) return;
    for (final p in <String>[...c.portraitPaths, ...c.referencePaths]) {
      if (p.isNotEmpty) await _deleteRef(p);
    }
    await _save(<CharacterProfile>[for (final x in view.value.characters) if (x.id != id) x]);
  }

  Future<bool> approve(String id) async {
    final c = byId(id);
    if (c == null || !hasSheet(c)) return false;
    await _save(<CharacterProfile>[for (final x in view.value.characters) x.id == id ? x.copyWith(approved: true) : x]);
    return true;
  }

  Future<void> unapprove(String id) async {
    await _save(<CharacterProfile>[for (final x in view.value.characters) x.id == id ? x.copyWith(approved: false) : x]);
  }

  // ---- making portraits ----

  static String portraitShotId(String characterId, int index) => '$characterId-p$index';

  /// Queues all four portraits (4 credits). Returns how many were queued (0 while a sheet is already being made).
  Future<int> generateSheet(String id) async {
    final project = _projectId;
    if (project == null || byId(id) == null || (view.value.sheets[id]?.busy ?? false)) return 0;
    var n = 0;
    for (var i = 0; i < portraitCount; i++) {
      n += await _enqueuePortrait(project, id, i) ? 1 : 0;
    }
    return n;
  }

  /// Makes one portrait again (1 credit).
  Future<bool> regeneratePortrait(String id, int index) async {
    final project = _projectId;
    if (project == null || byId(id) == null || index < 0 || index >= portraitCount) return false;
    return _enqueuePortrait(project, id, index);
  }

  Future<bool> _enqueuePortrait(String project, String id, int index) async {
    final shotId = portraitShotId(id, index);
    final attempt = await _attempts.next('$project:$shotId:portrait');
    await _queue.enqueue(kind: JobKind.portrait, projectId: project, shotId: shotId, attempt: attempt);
    return true;
  }

  /// Does one portrait job. It finds everything it needs in the store, so it also works for a job resumed after the
  /// app was closed.
  Future<void> runJob(GenerationJob job) async {
    final match = RegExp(r'^(.*)-p([0-3])$').firstMatch(job.shotId ?? '');
    if (match == null) return;
    final charId = match.group(1)!;
    final index = int.parse(match.group(2)!);
    final projectId = projectIdOfKey(job.key);
    final project = await _store.getProject(projectId);
    if (project == null) return;
    final profile = (await _store.loadCharacters(projectId)).where((c) => c.id == charId).firstOrNull;
    if (profile == null) return; // the character was deleted while the job waited

    final refs = <Uint8List>[];
    for (final r in profile.referencePaths.take(3)) {
      final b = await _store.readMedia(r);
      if (b != null) refs.add(b);
    }
    if (profile.templateId == selfTemplateId) {
      // The photo is never kept, so a redone Cartoon Me portrait follows the other cartoon portraits.
      for (var i = 0; i < profile.portraitPaths.length && refs.length < 4; i++) {
        final p = profile.portraitPaths[i];
        if (i == index || p.isEmpty) continue;
        final b = await _store.readMedia(p);
        if (b != null) refs.add(b);
      }
    } else if (index > 0 && profile.portraitPaths.isNotEmpty && profile.portraitPaths[0].isNotEmpty) {
      final first = await _store.readMedia(profile.portraitPaths[0]); // later portraits follow the first one
      if (first != null) refs.add(first);
    }
    final bytes = await _images.generate(ImageRequest(
      prompt: portraitPrompts[index],
      styleId: project.styleId,
      width: 448,
      height: 448,
      key: job.key,
      projectId: projectId,
      kind: JobKind.portrait,
      characters: <CharacterProfile>[profile],
      references: refs,
    ));
    final ref = await _store.putMedia(projectId, 'portrait_${charId}_$index.jpg', bytes);
    await _lock.run(() async {
      final fresh = await _store.loadCharacters(projectId);
      final updated = <CharacterProfile>[
        for (final c in fresh)
          if (c.id == charId)
            c.copyWith(portraitPaths: <String>[for (var i = 0; i < portraitCount; i++) i == index ? ref : (i < c.portraitPaths.length ? c.portraitPaths[i] : '')])
          else
            c,
      ];
      await _store.saveCharacters(projectId, updated);
      if (_projectId == projectId) view.value = view.value.copyWith(characters: updated);
    });
  }

  // ---- Cartoon Me ----

  static const String selfTemplateId = 'self';
  int _selfAttempt = 0;

  /// Makes the four Cartoon Me portraits from one prepared photo (blueprint Section 55). The photo is only held in
  /// memory: it is not queued, not stored, and not reachable after this returns. Portraits that succeed are kept;
  /// pass [characterId] to make only the missing ones. Returns the character, or null when nothing was made.
  Future<CharacterProfile?> makeSelfSheet(Uint8List photo, {required String name, String? characterId, void Function(int done)? onProgress}) async {
    final project = _current.project;
    if (project == null || !project.styleId.isCartoon) return null;
    var c = characterId == null ? null : byId(characterId);
    if (c == null) {
      if (view.value.characters.length >= AppConstants.maxCharacters) return null;
      final raw = _newId();
      c = CharacterProfile(id: 'c${raw.length > 8 ? raw.substring(0, 8) : raw}', name: name, ageBand: AgeBand.adult, templateId: selfTemplateId);
    }
    final paths = <String>[for (var i = 0; i < portraitCount; i++) i < c.portraitPaths.length ? c.portraitPaths[i] : ''];
    view.value = view.value.copyWith(clearError: true);
    _selfAttempt++;
    final session = _newId().replaceAll(RegExp('[^A-Za-z0-9]'), '');
    final tag = '${session.length > 8 ? session.substring(0, 8) : session}$_selfAttempt';
    for (var i = 0; i < portraitCount; i++) {
      if (paths[i].isNotEmpty) continue;
      try {
        final bytes = await _images.generate(ImageRequest(
          prompt: portraitPrompts[i],
          styleId: project.styleId,
          width: 448,
          height: 448,
          key: '${project.id}:${c.id}-p$i:self:$tag',
          projectId: project.id,
          kind: JobKind.portrait,
          characters: <CharacterProfile>[c],
          references: <Uint8List>[photo],
          selfMode: true,
        ));
        paths[i] = await _store.putMedia(project.id, 'portrait_${c.id}_$i.jpg', bytes);
        onProgress?.call(paths.where((p) => p.isNotEmpty).length);
      } on AppError catch (e) {
        view.value = view.value.copyWith(error: e);
        break; // a refusal or a limit applies to the rest too
      }
    }
    if (paths.every((p) => p.isEmpty)) return null;
    final made = c.copyWith(portraitPaths: paths, approved: false);
    final list = view.value.characters;
    await _lock.run(() => _save(list.any((x) => x.id == made.id) ? <CharacterProfile>[for (final x in list) x.id == made.id ? made : x] : <CharacterProfile>[...list, made]));
    return made;
  }

  void _onJobs(List<GenerationJob> jobs) {
    final project = _projectId;
    if (project == null) return;
    final pending = <String, Set<int>>{};
    final failed = <String, Map<int, AppError>>{};
    final mine = <GenerationJob>[for (final j in jobs) if (j.kind == JobKind.portrait && j.key.startsWith('$project:') && j.shotId != null) j];
    final latest = <String, int>{}; // newest attempt per portrait: an older failed one must not hide a newer success
    for (final j in mine) {
      final a = attemptOfKey(j.key);
      if (a >= (latest[j.shotId!] ?? -1)) latest[j.shotId!] = a;
    }
    for (final j in mine) {
      if (attemptOfKey(j.key) != latest[j.shotId!]) continue;
      final m = RegExp(r'^(.*)-p([0-3])$').firstMatch(j.shotId ?? '');
      if (m == null) continue;
      final c = m.group(1)!;
      final i = int.parse(m.group(2)!);
      if (j.status == JobStatus.queued || j.status == JobStatus.running) {
        pending.putIfAbsent(c, () => <int>{}).add(i);
      } else if (j.status == JobStatus.failedRetriable || j.status == JobStatus.failedTerminal) {
        final e = _queue.errorFor(j.key);
        if (e != null) failed.putIfAbsent(c, () => <int, AppError>{})[i] = e;
      }
    }
    final ids = <String>{...pending.keys, ...failed.keys};
    final next = <String, SheetState>{for (final id in ids) id: SheetState(pending: pending[id] ?? const <int>{}, failed: failed[id] ?? const <int, AppError>{})};
    view.value = view.value.copyWith(sheets: next);
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    view.dispose();
  }
}
