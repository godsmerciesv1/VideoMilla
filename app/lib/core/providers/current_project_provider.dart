import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:videomilla/core/errors/app_error.dart';
import 'package:videomilla/core/models/project.dart';
import 'package:videomilla/core/services/project_store.dart';

@immutable
class CurrentProjectView {
  const CurrentProjectView({this.project, this.dirty = false, this.saving = false, this.error, this.savedAt});

  final Project? project;

  /// There are edits that are not saved yet.
  final bool dirty;
  final bool saving;

  /// The last save failed; the edits stay in memory and the next save tries again.
  final AppError? error;
  final DateTime? savedAt;

  CurrentProjectView copyWith({Project? project, bool? dirty, bool? saving, AppError? error, bool clearError = false, DateTime? savedAt}) =>
      CurrentProjectView(
        project: project ?? this.project,
        dirty: dirty ?? this.dirty,
        saving: saving ?? this.saving,
        error: clearError ? null : (error ?? this.error),
        savedAt: savedAt ?? this.savedAt,
      );
}

/// What changing the style of a project with pictures means (blueprint Section 8: offer a project copy).
enum StyleChange { applied, needsCopy }

/// The open project (blueprint F151): edits, automatic saving, and the rule that the shape (aspect ratio) locks
/// after the first picture.
class CurrentProjectProvider {
  CurrentProjectProvider(this._store, {this.debounce = const Duration(milliseconds: 400), String Function()? newId, DateTime Function()? now})
      : _newId = newId ?? (() => const Uuid().v4()),
        _now = now ?? DateTime.now;

  final ProjectStore _store;
  final Duration debounce;
  final String Function() _newId;
  final DateTime Function() _now;

  final ValueNotifier<CurrentProjectView> view = ValueNotifier<CurrentProjectView>(const CurrentProjectView());
  Timer? _timer;

  Project? get project => view.value.project;

  /// Opens a saved project. Returns false when it does not exist.
  Future<bool> open(String id) async {
    await flush();
    try {
      final p = await _store.getProject(id);
      if (p == null) return false;
      view.value = CurrentProjectView(project: p);
      return true;
    } on AppError catch (e) {
      view.value = CurrentProjectView(error: e);
      return false;
    }
  }

  /// Makes a new project, saves it and opens it.
  Future<Project> createNew({String language = 'en', StyleId style = StyleId.storybook, AspectOption aspect = AspectOption.portrait, int targetLengthS = 30}) async {
    await flush();
    final now = _now();
    final p = Project(id: _newId(), title: '', createdAt: now, updatedAt: now, contentLanguage: language, styleId: style, aspect: aspect, targetLengthS: targetLengthS);
    await _store.saveProject(p);
    view.value = CurrentProjectView(project: p, savedAt: now);
    return p;
  }

  /// Applies an edit and schedules a save. Returns false, changing nothing, when the edit tries to change the
  /// aspect ratio of a project that is locked.
  bool update(Project Function(Project current) edit) {
    final current = project;
    if (current == null) return false;
    final next = edit(current);
    if (current.aspectLocked && next.aspect != current.aspect) return false;
    if (next == current) return true;
    view.value = view.value.copyWith(project: _stamp(next), dirty: true);
    _schedule();
    return true;
  }

  Project _stamp(Project p) => p.copyWith(updatedAt: _now());

  /// The first picture exists: the shape can no longer change. Saved at once.
  Future<void> lockAspect() async {
    final p = project;
    if (p == null || p.aspectLocked) return;
    view.value = view.value.copyWith(project: _stamp(p.copyWith(aspectLocked: true)), dirty: true);
    await flush();
  }

  /// Changes the style unless pictures exist, in which case a copy is offered instead.
  Future<StyleChange> changeStyle(StyleId style) async {
    final p = project;
    if (p == null || p.styleId == style) return StyleChange.applied;
    final shots = await _store.loadShots(p.id);
    if (shots.any((s) => s.hasImage)) return StyleChange.needsCopy;
    update((cur) => cur.copyWith(styleId: style));
    return StyleChange.applied;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(flush()));
  }

  /// Saves now if there is anything to save. Returns whether the project is saved afterwards.
  Future<bool> flush() async {
    _timer?.cancel();
    _timer = null;
    final p = project;
    if (p == null || !view.value.dirty) return true;
    view.value = view.value.copyWith(saving: true, clearError: true);
    try {
      await _store.saveProject(p);
      final stillCurrent = identical(project, p);
      view.value = view.value.copyWith(saving: false, dirty: !stillCurrent, savedAt: _now());
      return true;
    } on AppError catch (e) {
      view.value = view.value.copyWith(saving: false, error: e);
      return false;
    }
  }

  Future<void> close() async {
    await flush();
    view.value = const CurrentProjectView();
  }

  void dispose() {
    _timer?.cancel();
    view.dispose();
  }
}
