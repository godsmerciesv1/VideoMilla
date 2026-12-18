import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/character_profile.dart';
import 'package:videomilla/core/models/clip.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/models/shot.dart';
import 'package:videomilla/core/services/project_store.dart';
import 'package:videomilla/core/services/render_service.dart';

enum ProjectSort { updated, created, title }

@immutable
class ProjectsView {
  const ProjectsView({
    this.projects = const <Project>[],
    this.sizes = const <String, int>{},
    this.sort = ProjectSort.updated,
    this.loading = false,
    this.error,
  });

  final List<Project> projects;

  /// Bytes each project takes on the device (pictures, audio, clips).
  final Map<String, int> sizes;
  final ProjectSort sort;
  final bool loading;
  final AppError? error;

  ProjectsView copyWith({List<Project>? projects, Map<String, int>? sizes, ProjectSort? sort, bool? loading, AppError? error, bool clearError = false}) =>
      ProjectsView(
        projects: projects ?? this.projects,
        sizes: sizes ?? this.sizes,
        sort: sort ?? this.sort,
        loading: loading ?? this.loading,
        error: clearError ? null : (error ?? this.error),
      );
}

/// The project list: sort, create, delete, duplicate and the space each project uses (blueprint F150).
class ProjectsProvider {
  ProjectsProvider(this._store, this._files, {String Function()? newId, DateTime Function()? now})
      : _newId = newId ?? (() => const Uuid().v4()),
        _now = now ?? DateTime.now;

  final ProjectStore _store;
  final FileService _files;
  final String Function() _newId;
  final DateTime Function() _now;

  final ValueNotifier<ProjectsView> view = ValueNotifier<ProjectsView>(const ProjectsView());

  static List<Project> sorted(List<Project> list, ProjectSort sort) {
    final copy = List<Project>.of(list);
    switch (sort) {
      case ProjectSort.updated:
        copy.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case ProjectSort.created:
        copy.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case ProjectSort.title:
        copy.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    return copy;
  }

  Future<void> load() async {
    view.value = view.value.copyWith(loading: true, clearError: true);
    try {
      final list = await _store.listProjects();
      final sizes = <String, int>{};
      await Future.wait(<Future<void>>[
        for (final p in list)
          () async {
            try {
              sizes[p.id] = await _files.projectBytes(p.id);
            } on Object {
              sizes[p.id] = 0; // a size we cannot read is shown as empty, it does not block the list
            }
          }(),
      ]);
      view.value = view.value.copyWith(projects: sorted(list, view.value.sort), sizes: sizes, loading: false);
    } on AppError catch (e) {
      view.value = view.value.copyWith(loading: false, error: e);
    }
  }

  void setSort(ProjectSort sort) {
    view.value = view.value.copyWith(sort: sort, projects: sorted(view.value.projects, sort));
  }

  /// A new empty project, saved at once so it is in the list.
  Future<Project> create({String title = '', String language = 'en', StyleId style = StyleId.storybook, AspectOption aspect = AspectOption.portrait, int targetLengthS = 30}) async {
    final now = _now();
    final project = Project(
      id: _newId(),
      title: title,
      createdAt: now,
      updatedAt: now,
      contentLanguage: language,
      styleId: style,
      aspect: aspect,
      targetLengthS: targetLengthS,
    );
    await _store.saveProject(project);
    await load();
    return project;
  }

  /// Deletes the project's data, its pictures, audio and clips, and the render pieces. Returns whether it worked.
  Future<bool> delete(String projectId) async {
    try {
      await _files.deleteProject(projectId);
      await load();
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
      return false;
    }
  }

  /// A copy of a project. With [keepPictures] false the copy has no pictures or clips and its shape (aspect ratio)
  /// can be changed (blueprint D-1: the shape locks after the first picture, so a copy is how it is changed).
  /// Animated clips are copied when pictures are kept, so what was paid for is not lost.
  Future<Project?> duplicate(String projectId, {bool keepPictures = true}) async {
    try {
      final source = await _store.getProject(projectId);
      if (source == null) return null;
      final newId = _newId();
      final now = _now();

      Future<String?> copyRef(String? ref) async {
        if (ref == null) return null;
        final prefix = '$projectId/';
        if (!ref.startsWith(prefix)) return ref; // shared media (for example a sound) is not owned by the project
        final bytes = await _store.readMedia(ref);
        if (bytes == null) return null;
        return _store.putMedia(newId, ref.substring(prefix.length), bytes);
      }

      final scenes = await _store.loadScenes(projectId);
      final shots = <Shot>[];
      for (final s in await _store.loadShots(projectId)) {
        final lines = <SpeakerLine>[
          for (final l in s.lines) SpeakerLine(characterId: l.characterId, text: l.text, audioPath: await copyRef(l.audioPath), audioMs: l.audioMs),
        ];
        final audio = await copyRef(s.narrationAudioPath);
        shots.add(keepPictures
            ? s.copyWith(lines: lines, narrationAudioPath: audio, imagePath: await copyRef(s.imagePath))
            : s.copyWith(
                lines: lines,
                narrationAudioPath: audio,
                clearImage: true,
                clearClip: true,
                state: ShotState.pending,
                approved: false,
              ));
      }
      final characters = <CharacterProfile>[];
      for (final c in await _store.loadCharacters(projectId)) {
        characters.add(c.copyWith(
          portraitPaths: <String>[for (final p in c.portraitPaths) p.isEmpty ? '' : (await copyRef(p) ?? '')],
          referencePaths: <String>[for (final p in c.referencePaths) await copyRef(p) ?? ''].where((p) => p.isNotEmpty).toList(),
        ));
      }

      final copy = Project(
        id: newId,
        title: source.title.isEmpty ? '' : '${source.title} (copy)',
        createdAt: now,
        updatedAt: now,
        contentLanguage: source.contentLanguage,
        aspect: source.aspect,
        aspectLocked: keepPictures ? source.aspectLocked : false,
        styleId: source.styleId,
        captionStyle: source.captionStyle,
        targetLengthS: source.targetLengthS,
        brief: source.brief,
        scriptText: source.scriptText,
        sceneIds: source.sceneIds,
        characterIds: source.characterIds,
        narratorVoiceId: source.narratorVoiceId,
      );
      await _store.saveProject(copy);
      await _store.saveScenes(newId, scenes);
      await _store.saveCharacters(newId, characters);
      await _store.saveShots(newId, shots);
      if (keepPictures) {
        for (final c in await _store.loadClips(projectId)) {
          if (c.state != ClipState.kept && c.state != ClipState.ready) continue;
          await _store.saveClip(
            newId,
            Clip(
              id: _newId(),
              shotId: c.shotId,
              key: '${c.key}:copy:$newId',
              seconds: c.seconds,
              createdAt: now,
              provider: c.provider,
              talking: c.talking,
              state: c.state,
              videoPath: await copyRef(c.videoPath),
            ),
          );
        }
      }
      await load();
      return copy;
    } on AppError catch (e) {
      view.value = view.value.copyWith(error: e);
      return null;
    }
  }

  void dispose() => view.dispose();
}
